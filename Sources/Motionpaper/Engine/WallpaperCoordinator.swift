import AppKit
import CoreGraphics
import MotionpaperCore

@MainActor
final class WallpaperCoordinator {
    var onDisplaysChanged: (([DisplaySnapshot]) -> Void)?
    var onStatusChanged: ((PlaybackStatus) -> Void)?

    private var windows: [String: WallpaperWindow] = [:]
    private var sources: [UUID: ActiveRenderSource] = [:]
    private var currentState = PersistedState()
    private var observers: [NSObjectProtocol] = []
    private var displayRefreshWork: DispatchWorkItem?
    private var applyGeneration = UUID()
    private var systemIsInactive = false
    private var thermalPause = false

    init() {
        installObservers()
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    func start(with state: PersistedState, activateWallpaper: Bool) {
        currentState = state
        refreshDisplays(showWindows: activateWallpaper)
        if activateWallpaper {
            apply(state: state)
        } else {
            onStatusChanged?(.stopped)
        }
    }

    func apply(state: PersistedState) {
        currentState = state
        let generation = UUID()
        applyGeneration = generation
        onStatusChanged?(.preparing)

        Task { [weak self] in
            guard let self else { return }
            var prepared: [UUID: ActiveRenderSource] = [:]
            let neededIDs = Set(self.assignmentsForConnectedDisplays(state: state).values.map(\.wallpaperID))
            for id in neededIDs {
                guard let item = state.wallpaper(id: id) else { continue }
                do {
                    prepared[id] = try await self.prepareSource(for: item)
                } catch {
                    DiagnosticsLog.shared.record(
                        "error", "Could not prepare \(item.title): \(error.localizedDescription)")
                    if state.preferences.linkDisplays {
                        self.onStatusChanged?(.failed(error.localizedDescription))
                    }
                }
            }
            guard generation == self.applyGeneration else { return }
            self.sources.merge(prepared) { _, new in new }
            self.refreshDisplays(showWindows: true)
            self.configureWindows()
            self.updatePlaybackPolicy()
        }
    }

    func stop() {
        applyGeneration = UUID()
        for source in sources.values {
            if case .video(let video) = source { video.setPlayback(active: false, rate: 1) }
        }
        windows.values.forEach { $0.close() }
        windows.removeAll()
        onStatusChanged?(.stopped)
    }

    func updatePlaybackPolicy() {
        let preferences = currentState.preferences
        let reducedMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && preferences.honorReduceMotion
        let lowPowerRest = preferences.energyProfile == .batterySaver && ProcessInfo.processInfo.isLowPowerModeEnabled
        let active = !preferences.isPaused && !systemIsInactive && !thermalPause && !reducedMotion && !lowPowerRest
        let rate = preferences.playbackSpeed

        for source in sources.values {
            if case .video(let video) = source {
                video.setPlayback(active: active, rate: rate)
            }
        }
        for (identity, window) in windows {
            let maxFPS = display(for: identity)?.maximumFramesPerSecond ?? 60
            let fps = preferences.energyProfile == .batterySaver ? min(30, maxFPS) : maxFPS
            window.renderer.setAnimation(active: active, frameRateLimit: fps)
        }

        if preferences.isPaused || reducedMotion {
            onStatusChanged?(.paused)
        } else if systemIsInactive {
            onStatusChanged?(.resting("Display resting"))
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
        if let existing = sources[item.id] { return existing }
        switch item.source {
        case .procedural(let scene):
            return .procedural(scene)
        case .video(let reference):
            let resolved = BookmarkAccess.resolve(reference)
            guard FileManager.default.fileExists(atPath: resolved.url.path) else {
                throw VideoInspectionError.missing
            }
            return try await .video(SharedVideoSource.prepare(url: resolved.url))
        }
    }

    private func configureWindows() {
        let assignments = assignmentsForConnectedDisplays(state: currentState)
        for (identity, window) in windows {
            let assignment = assignments[identity] ?? currentState.globalAssignment
            window.renderer.renderSource = sources[assignment.wallpaperID] ?? .procedural(.aurora)
            window.renderer.scaleMode = assignment.scaleMode
            window.renderer.focalPoint = assignment.focalPoint
            window.renderer.fitBackgroundHex = assignment.fitBackgroundHex
        }
    }

    private func assignmentsForConnectedDisplays(state: PersistedState) -> [String: DisplayAssignment] {
        Dictionary(
            uniqueKeysWithValues: displaySnapshots.map { display in
                let assignment =
                    state.preferences.linkDisplays
                    ? state.globalAssignment
                    : state.displayAssignments[display.id] ?? state.globalAssignment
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
        let center = NotificationCenter.default
        observers.append(
            center.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in self?.debouncedDisplayRefresh() }
            })
        observers.append(
            center.addObserver(
                forName: NSWorkspace.activeSpaceDidChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in self?.refreshDisplays() }
            })
        observers.append(
            center.addObserver(
                forName: NSWorkspace.screensDidSleepNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in self?.setSystemInactive(true) }
            })
        observers.append(
            center.addObserver(
                forName: NSWorkspace.screensDidWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in self?.setSystemInactive(false) }
            })
        observers.append(
            center.addObserver(
                forName: NSWorkspace.sessionDidResignActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in self?.setSystemInactive(true) }
            })
        observers.append(
            center.addObserver(
                forName: NSWorkspace.sessionDidBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in self?.setSystemInactive(false) }
            })
        observers.append(
            center.addObserver(
                forName: ProcessInfo.thermalStateDidChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in self?.updateThermalState() }
            })
        observers.append(
            center.addObserver(
                forName: .NSProcessInfoPowerStateDidChange,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in self?.updatePlaybackPolicy() }
            })
        observers.append(
            center.addObserver(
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
            self?.refreshDisplays()
            self?.updatePlaybackPolicy()
        }
        displayRefreshWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    private func setSystemInactive(_ inactive: Bool) {
        guard systemIsInactive != inactive else { return }
        systemIsInactive = inactive
        if !inactive { refreshDisplays() }
        updatePlaybackPolicy()
    }

    private func updateThermalState() {
        thermalPause =
            currentState.preferences.energyProfile != .maximum
            && [.serious, .critical].contains(ProcessInfo.processInfo.thermalState)
        updatePlaybackPolicy()
    }
}
