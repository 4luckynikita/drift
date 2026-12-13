import AppKit
import CoreGraphics
import MotionpaperCore
import QuartzCore

private final class ObserverBag: @unchecked Sendable {
    private let center: NotificationCenter
    private let lock = NSLock()
    private var observers: [NSObjectProtocol] = []
    private var isInvalidated = false

    init(center: NotificationCenter) {
        self.center = center
    }

    func append(_ observer: NSObjectProtocol) {
        lock.lock()
        guard !isInvalidated else {
            lock.unlock()
            center.removeObserver(observer)
            return
        }
        observers.append(observer)
        lock.unlock()
    }

    func invalidate() {
        lock.lock()
        guard !isInvalidated else {
            lock.unlock()
            return
        }
        isInvalidated = true
        let registeredObservers = observers
        observers.removeAll()
        lock.unlock()

        registeredObservers.forEach(center.removeObserver)
    }

    deinit {
        invalidate()
    }
}

@MainActor
final class WallpaperCoordinator {
    var onDisplaysChanged: (([DisplaySnapshot]) -> Void)?
    var onStatusChanged: ((PlaybackStatus) -> Void)?
    var onPlaybackFailure: ((String) -> Void)?

    private var windows: [String: WallpaperWindow] = [:]
    private var sources: [UUID: ActiveRenderSource] = [:]
    private var invalidatedSourceIDs: Set<UUID> = []
    private var failedSourceIDs: Set<UUID> = []
    private var sourceRetryWork: [UUID: DispatchWorkItem] = [:]
    private var currentState = PersistedState()
    private let defaultObservers = ObserverBag(center: .default)
    private let workspaceObservers = ObserverBag(center: NSWorkspace.shared.notificationCenter)
    private var displayRefreshWork: DispatchWorkItem?
    private var applyTask: Task<Void, Never>?
    private var applyGeneration = UUID()
    private var inactivityReasons: Set<InactivityReason> = []
    private var thermalPause = false
    private var lastPlaybackFailure: String?
    private var isRunning = false
    private var wallpaperIsActivated = false

    init() {
        installObservers()
    }

    deinit {
        defaultObservers.invalidate()
        workspaceObservers.invalidate()
    }

    func start(with state: PersistedState, activateWallpaper: Bool) {
        isRunning = true
        wallpaperIsActivated = activateWallpaper
        currentState = state
        refreshDisplays(showWindows: false)
        if activateWallpaper {
            apply(state: state)
        } else {
            onStatusChanged?(.stopped)
        }
    }

    func apply(state: PersistedState) {
        guard isRunning else { return }
        wallpaperIsActivated = true
        currentState = state
        applyTask?.cancel()
        let generation = UUID()
        applyGeneration = generation
        onStatusChanged?(.preparing)

        applyTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if generation == self.applyGeneration {
                    self.applyTask = nil
                }
            }
            var prepared: [UUID: ActiveRenderSource] = [:]
            var failures: [String] = []
            let neededIDs = Set(self.assignmentsForConnectedDisplays(state: state).values.map(\.wallpaperID))
            for id in neededIDs {
                guard !Task.isCancelled else { return }
                guard let item = state.wallpaper(id: id) else { continue }
                do {
                    prepared[id] = try await self.prepareSource(for: item)
                    try Task.checkCancellation()
                } catch is CancellationError {
                    return
                } catch {
                    let message = "\(item.title): \(error.localizedDescription)"
                    failures.append(message)
                    DiagnosticsLog.shared.record("error", "An assigned wallpaper could not be prepared")
                }
            }
            guard !Task.isCancelled, generation == self.applyGeneration else { return }
            self.sources.merge(prepared) { _, new in new }
            self.invalidatedSourceIDs.subtract(prepared.keys)
            self.failedSourceIDs.subtract(prepared.keys)
            for id in prepared.keys {
                self.sourceRetryWork[id]?.cancel()
                self.sourceRetryWork[id] = nil
            }
            self.refreshDisplays(showWindows: true)
            self.configureWindows()
            let renderedIDs = Set(self.windows.values.compactMap(\.renderedWallpaperID))
            let retainedIDs = neededIDs.union(renderedIDs)
            self.sources = self.sources.filter { retainedIDs.contains($0.key) }
            self.invalidatedSourceIDs.formIntersection(retainedIDs)
            self.failedSourceIDs.formIntersection(retainedIDs)
            for id in Array(self.sourceRetryWork.keys) where !retainedIDs.contains(id) {
                self.sourceRetryWork[id]?.cancel()
                self.sourceRetryWork[id] = nil
            }
            self.lastPlaybackFailure = failures.first
            if let failure = failures.first {
                self.onPlaybackFailure?(failure)
            }
            self.updatePlaybackPolicy()
        }
    }

    /// Applies preference or crop changes without rebuilding already prepared
    /// video pipelines. Source-changing operations still go through `apply`.
    func update(state: PersistedState, reconfigureWindows: Bool = false) {
        currentState = state
        if reconfigureWindows { configureWindows() }
        updatePlaybackPolicy()
    }

    func invalidateSource(id: UUID) {
        invalidatedSourceIDs.insert(id)
    }

    func stop() {
        isRunning = false
        wallpaperIsActivated = false
        applyTask?.cancel()
        applyTask = nil
        applyGeneration = UUID()
        displayRefreshWork?.cancel()
        displayRefreshWork = nil
        for source in sources.values {
            if case .video(let video) = source { video.setPlayback(active: false, rate: 1) }
        }
        windows.values.forEach { $0.close() }
        windows.removeAll()
        sources.removeAll()
        invalidatedSourceIDs.removeAll()
        failedSourceIDs.removeAll()
        sourceRetryWork.values.forEach { $0.cancel() }
        sourceRetryWork.removeAll()
        lastPlaybackFailure = nil
        onStatusChanged?(.stopped)
    }

    func updatePlaybackPolicy() {
        guard isRunning, wallpaperIsActivated else {
            onStatusChanged?(.stopped)
            return
        }
        let preferences = currentState.preferences
        thermalPause =
            preferences.energyProfile != .maximum
            && [.serious, .critical].contains(ProcessInfo.processInfo.thermalState)
        let reducedMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && preferences.honorReduceMotion
        let lowPowerRest = preferences.energyProfile == .batterySaver && ProcessInfo.processInfo.isLowPowerModeEnabled
        let active =
            !preferences.isPaused && inactivityReasons.isEmpty && !thermalPause && !reducedMotion
            && !lowPowerRest
        let rate = preferences.playbackSpeed
        let hostTime = CACurrentMediaTime()

        for (id, source) in sources {
            if case .video(let video) = source {
                video.setPlayback(active: active && !failedSourceIDs.contains(id), rate: rate)
            }
        }
        for (identity, window) in windows {
            let maxFPS = display(for: identity)?.maximumFramesPerSecond ?? 60
            let sourceLimit: Int
            if case .video(let video) = window.renderer.renderSource, video.nominalFrameRate > 0 {
                sourceLimit = max(1, Int(ceil(video.nominalFrameRate * preferences.playbackSpeed)))
            } else {
                // Gradients drift slowly: 30 fps looks the same as 60 at half the cost.
                sourceLimit = preferences.energyProfile == .maximum ? maxFPS : 30
            }
            let nativeFPS = min(maxFPS, sourceLimit)
            let fps = preferences.energyProfile == .batterySaver ? min(30, nativeFPS) : nativeFPS
            let sourceIsHealthy = window.renderedWallpaperID.map { !failedSourceIDs.contains($0) } ?? true
            window.renderer.setAnimation(
                active: active && sourceIsHealthy,
                frameRateLimit: fps,
                playbackRate: rate,
                hostTime: hostTime
            )
        }

        if let failure = lastPlaybackFailure {
            onStatusChanged?(.failed(failure))
        } else if preferences.isPaused || reducedMotion {
            onStatusChanged?(.paused)
        } else if let reason = inactivityReasons.sorted(by: { $0.priority < $1.priority }).first {
            onStatusChanged?(.resting(reason.label))
        } else if thermalPause {
            onStatusChanged?(.resting("Cooling down"))
        } else if lowPowerRest {
            onStatusChanged?(.resting("Low Power Mode"))
        } else {
            onStatusChanged?(.playing)
        }
    }

    var displaySnapshots: [DisplaySnapshot] {
        connectedScreens().compactMap(\.motionpaperSnapshot)
    }

    private func prepareSource(for item: WallpaperItem) async throws -> ActiveRenderSource {
        if !invalidatedSourceIDs.contains(item.id),
            let existing = sources[item.id], existing.matches(item)
        {
            return existing
        }
        if let definition = item.source.proceduralDefinition {
            return .procedural(definition.repaired())
        }
        switch item.source {
        case .video(let reference):
            let resolved = BookmarkAccess.resolve(reference)
            guard FileManager.default.fileExists(atPath: resolved.url.path) else {
                throw VideoInspectionError.missing
            }
            let video = try await SharedVideoSource.prepare(fileAccess: resolved)
            let id = item.id
            video.onFailure = { [weak self, weak video] reason in
                Task { @MainActor [weak self, weak video] in
                    guard let self, let video else { return }
                    self.handlePlaybackFailure(for: id, source: video, reason: reason)
                }
            }
            return .video(video)
        case .procedural, .customGradient:
            // Handled through `proceduralDefinition` above. Keeping this branch
            // explicit makes future source cases fail safely instead of being
            // mistaken for video.
            preconditionFailure("A procedural wallpaper did not provide a definition")
        }
    }

    private func configureWindows() {
        let assignments = assignmentsForConnectedDisplays(state: currentState)
        for (identity, window) in windows {
            let assignment = assignments[identity] ?? currentState.globalAssignment
            window.renderer.performConfigurationUpdates {
                if let source = sources[assignment.wallpaperID] {
                    if window.renderedWallpaperID != assignment.wallpaperID
                        || !window.renderer.renderSource.isIdentical(to: source)
                    {
                        window.renderer.renderSource = source
                    }
                    window.renderedWallpaperID = assignment.wallpaperID
                }
                window.renderer.scaleMode = assignment.scaleMode
                window.renderer.focalPoint = assignment.focalPoint
                window.renderer.zoom = assignment.zoom
                window.renderer.fitBackgroundHex = assignment.fitBackgroundHex
            }
        }
    }

    private func assignmentsForConnectedDisplays(state: PersistedState) -> [String: DisplayAssignment] {
        Dictionary(
            uniqueKeysWithValues: displaySnapshots.map { display in
                var assignment = state.displayAssignments[display.id] ?? state.globalAssignment
                if state.preferences.linkDisplays {
                    // Linking means one wallpaper selection. Framing remains a
                    // property of each physical display so portrait/ultrawide
                    // crops can still be tuned independently.
                    assignment.wallpaperID = state.globalAssignment.wallpaperID
                }
                return (display.id, assignment)
            })
    }

    private func refreshDisplays(showWindows: Bool = true) {
        let screens = connectedScreens()
        let activeIDs = Set(screens.compactMap(\.motionpaperIdentity))
        for (id, window) in windows where !activeIDs.contains(id) {
            window.close()
            windows[id] = nil
        }
        if showWindows {
            for screen in screens {
                guard let identity = screen.motionpaperIdentity else { continue }
                let window = windows[identity] ?? WallpaperWindow(screen: screen, identity: identity)
                windows[identity] = window
                window.attach(to: screen)
            }
            configureWindows()
        }
        onDisplaysChanged?(displaySnapshots)
    }

    private func connectedScreens() -> [NSScreen] {
        NSScreen.screens.filter { screen in
            guard let id = screen.motionpaperDisplayID else { return false }
            return CGDisplayMirrorsDisplay(id) == kCGNullDirectDisplay
        }
    }

    private func display(for identity: String) -> DisplaySnapshot? {
        displaySnapshots.first { $0.id == identity }
    }

    private func installObservers() {
        let defaultCenter = NotificationCenter.default
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        defaultObservers.append(
            defaultCenter.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in self?.debouncedDisplayRefresh() }
            })
        workspaceObservers.append(
            workspaceCenter.addObserver(
                forName: NSWorkspace.activeSpaceDidChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.isRunning else { return }
                    self.refreshDisplays(showWindows: self.wallpaperIsActivated)
                    self.updatePlaybackPolicy()
                }
            })
        workspaceObservers.append(
            workspaceCenter.addObserver(
                forName: NSWorkspace.screensDidSleepNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in self?.setInactive(.screensAsleep, active: true) }
            })
        workspaceObservers.append(
            workspaceCenter.addObserver(
                forName: NSWorkspace.screensDidWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in self?.setInactive(.screensAsleep, active: false) }
            })
        workspaceObservers.append(
            workspaceCenter.addObserver(
                forName: NSWorkspace.willSleepNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in self?.setInactive(.systemAsleep, active: true) }
            })
        workspaceObservers.append(
            workspaceCenter.addObserver(
                forName: NSWorkspace.didWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in self?.setInactive(.systemAsleep, active: false) }
            })
        workspaceObservers.append(
            workspaceCenter.addObserver(
                forName: NSWorkspace.sessionDidResignActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in self?.setInactive(.sessionInactive, active: true) }
            })
        workspaceObservers.append(
            workspaceCenter.addObserver(
                forName: NSWorkspace.sessionDidBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in self?.setInactive(.sessionInactive, active: false) }
            })
        defaultObservers.append(
            defaultCenter.addObserver(
                forName: ProcessInfo.thermalStateDidChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in self?.updateThermalState() }
            })
        workspaceObservers.append(
            workspaceCenter.addObserver(
                forName: NSWorkspace.didMountNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.isRunning, self.wallpaperIsActivated,
                        self.lastPlaybackFailure != nil
                    else { return }
                    self.apply(state: self.currentState)
                }
            })
        defaultObservers.append(
            defaultCenter.addObserver(
                forName: .NSProcessInfoPowerStateDidChange,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in self?.updatePlaybackPolicy() }
            })
        workspaceObservers.append(
            workspaceCenter.addObserver(
                forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in self?.updatePlaybackPolicy() }
            })
    }

    private func debouncedDisplayRefresh() {
        displayRefreshWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isRunning else { return }
            if self.wallpaperIsActivated {
                self.apply(state: self.currentState)
            } else {
                self.refreshDisplays(showWindows: false)
            }
        }
        displayRefreshWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    private func setInactive(_ reason: InactivityReason, active: Bool) {
        let changed: Bool
        if active {
            changed = inactivityReasons.insert(reason).inserted
        } else {
            changed = inactivityReasons.remove(reason) != nil
        }
        guard changed else { return }
        if inactivityReasons.isEmpty {
            refreshDisplays(showWindows: wallpaperIsActivated)
        }
        updatePlaybackPolicy()
    }

    private func updateThermalState() {
        updatePlaybackPolicy()
    }

    private func handlePlaybackFailure(for id: UUID, source: SharedVideoSource, reason: String) {
        guard isRunning, wallpaperIsActivated,
            case .video(let current) = sources[id], current === source
        else { return }
        invalidatedSourceIDs.insert(id)
        failedSourceIDs.insert(id)
        lastPlaybackFailure = reason
        updatePlaybackPolicy()

        let title = currentState.wallpaper(id: id)?.title ?? "Video"
        onPlaybackFailure?("\(title): playback stopped. \(reason)")
        sourceRetryWork[id]?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isRunning, self.wallpaperIsActivated else { return }
            let assignedIDs = Set(
                self.assignmentsForConnectedDisplays(state: self.currentState).values.map(\.wallpaperID))
            guard assignedIDs.contains(id) else { return }
            self.apply(state: self.currentState)
        }
        sourceRetryWork[id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }
}

private enum InactivityReason: Hashable {
    case screensAsleep
    case systemAsleep
    case sessionInactive

    var priority: Int {
        switch self {
        case .sessionInactive: 0
        case .systemAsleep: 1
        case .screensAsleep: 2
        }
    }

    var label: String {
        switch self {
        case .screensAsleep: "Displays asleep"
        case .systemAsleep: "Mac asleep"
        case .sessionInactive: "Session locked"
        }
    }
}

private extension ActiveRenderSource {
    func isIdentical(to other: ActiveRenderSource) -> Bool {
        switch (self, other) {
        case (.procedural(let current), .procedural(let requested)):
            current == requested
        case (.video(let current), .video(let requested)):
            current === requested
        default:
            false
        }
    }

    func matches(_ item: WallpaperItem) -> Bool {
        if case .procedural(let current) = self,
            let requested = item.source.proceduralDefinition
        {
            return current == requested.repaired()
        }
        switch (self, item.source) {
        case (.video(let current), .video(let reference)):
            return current.url.standardizedFileURL
                == BookmarkAccess.resolve(reference).url.standardizedFileURL
        default:
            return false
        }
    }
}
