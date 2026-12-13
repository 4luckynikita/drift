import AppKit
import Combine
import MotionpaperCore
import UniformTypeIdentifiers

enum StudioSection: String, CaseIterable, Identifiable {
    case library
    case displays
    case lockScreen
    case settings

    var id: String { rawValue }
    var title: String {
        switch self {
        case .library: "Library"
        case .displays: "Displays"
        case .lockScreen: "Lock Screen"
        case .settings: "Settings"
        }
    }
    var symbol: String {
        switch self {
        case .library: "square.grid.2x2"
        case .displays: "display.2"
        case .lockScreen: "lock"
        case .settings: "gearshape"
        }
    }
}

struct AppNotice: Identifiable, Equatable {
    enum Kind { case info, warning, error }
    enum Action { case openLoginItemsSettings }

    let id = UUID()
    let kind: Kind
    let title: String
    let message: String
    let action: Action?

    init(kind: Kind, title: String, message: String, action: Action? = nil) {
        self.kind = kind
        self.title = title
        self.message = message
        self.action = action
    }
}

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var state: PersistedState
    @Published private(set) var displays: [DisplaySnapshot] = []
    @Published private(set) var playbackStatus: PlaybackStatus = .stopped
    @Published private(set) var isImporting = false
    @Published var notice: AppNotice?
    @Published var selectedSection: StudioSection = .library
    @Published var selectedWallpaperID: UUID?
    @Published var searchText = ""

    let lockScreenManager = LockScreenManager()
    private lazy var systemWallpaperSync = SystemWallpaperSync(
        directory: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Motionpaper/System Wallpaper", isDirectory: true),
        isAllowed: { [weak self] in self?.systemWallpaperSyncIsAllowed ?? false })
    let nativeLockScreenManager = NativeLockScreenManager()
    private let store: StateStore
    private let coordinator: WallpaperCoordinator
    private var persistenceIsReadOnly = false
    private var importQueue: [ImportRequest] = []
    private var bookmarkRefreshTask: Task<Void, Never>?
    private var lockScreenSynchronizationTask: Task<Void, Never>?
    private var lockScreenSynchronizationToken: UUID?
    private var pendingNativeLockWallpaper: WallpaperItem?
    private var nativeLockSynchronizationTask: Task<Void, Never>?
    private var nativeLockUserTask: Task<Void, Never>?

    init(store: StateStore = StateStore(), initialPlaybackStatus: PlaybackStatus = .stopped) {
        self.store = store
        self.coordinator = WallpaperCoordinator()
        self.playbackStatus = initialPlaybackStatus
        do {
            self.state = try store.load()
        } catch let error as StateStore.StoreError {
            self.state = PersistedState()
            self.persistenceIsReadOnly = true
            self.notice = AppNotice(
                kind: .warning,
                title: "Settings need a newer Motionpaper",
                message:
                    "This version will not overwrite them. Changes made in this session will not be saved. \(error.localizedDescription)"
            )
        } catch {
            self.state = PersistedState()
            self.persistenceIsReadOnly = FileManager.default.fileExists(atPath: store.stateURL.path)
            self.notice = AppNotice(
                kind: .warning,
                title: persistenceIsReadOnly ? "Settings could not be repaired" : "Settings were safely reset",
                message: persistenceIsReadOnly
                    ? "Motionpaper will not overwrite the unreadable file. Changes made in this session will not be saved. \(error.localizedDescription)"
                    : "Motionpaper moved the unreadable settings file aside for diagnostics. \(error.localizedDescription)"
            )
        }

        coordinator.onDisplaysChanged = { [weak self] displays in
            self?.displays = displays
            self?.synchronizeSystemWallpaper()
        }
        coordinator.onStatusChanged = { [weak self] status in self?.playbackStatus = status }
        coordinator.onPlaybackFailure = { [weak self] message in
            self?.notice = AppNotice(
                kind: .error,
                title: "Wallpaper could not be prepared",
                message: "The previous wallpaper remains visible. \(message)"
            )
        }
    }

    var wallpapers: [WallpaperItem] { state.allWallpapers }
    var filteredWallpapers: [WallpaperItem] {
        guard !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return wallpapers }
        return wallpapers.filter { $0.title.localizedCaseInsensitiveContains(searchText) }
    }
    var currentWallpaper: WallpaperItem? { state.wallpaper(id: state.globalAssignment.wallpaperID) }
    var isFirstLaunch: Bool { !state.didCompleteOnboarding }
    var hasNativeLockScreenWork: Bool {
        lockScreenSynchronizationTask != nil
            || nativeLockScreenManager.isWorking
            || nativeLockSynchronizationTask != nil
            || nativeLockUserTask != nil
            || pendingNativeLockWallpaper != nil
    }

    func start() {
        refreshPersistedVideoReferences()
        refreshLaunchAtLoginStatus()
        coordinator.start(with: state, activateWallpaper: state.didCompleteOnboarding)
        lockScreenManager.refreshStatus()
        synchronizeSystemWallpaper()
        Task { [weak self] in
            guard let self else { return }
            let status = await self.nativeLockScreenManager.refreshStatusAndWait()
            self.healNativeLockScreenIfNeeded(status)
            self.nativeLockScreenManager.watchCatalog { [weak self] in
                Task { [weak self] in
                    guard let self else { return }
                    self.healNativeLockScreenIfNeeded(await self.nativeLockScreenManager.refreshStatusAndWait())
                }
            }
            if status.state == .active, status.wallpaperStoreSelectsAsset {
                self.synchronizeNativeLockScreenIfActive()
                // Let the user-facing native request enter the shared encoder
                // queue before the optional compatibility companion follows.
                await Task.yield()
            }
            self.synchronizeLockScreenIfInstalled()
        }
    }

    func stop() {
        bookmarkRefreshTask?.cancel()
        bookmarkRefreshTask = nil
        cancelLockScreenSynchronization()
        pendingNativeLockWallpaper = nil
        nativeLockSynchronizationTask?.cancel()
        nativeLockUserTask?.cancel()
        coordinator.stop()
    }

    func prepareForTermination() async -> Bool {
        cancelLockScreenSynchronization()
        pendingNativeLockWallpaper = nil
        nativeLockSynchronizationTask?.cancel()
        nativeLockUserTask?.cancel()
        let deadline = Date().addingTimeInterval(30)
        while hasNativeLockScreenWork, Date() < deadline {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        guard hasNativeLockScreenWork else { return true }
        notice = AppNotice(
            kind: .warning,
            title: "Motionpaper is still protecting wallpaper data",
            message:
                "Quit was canceled because a Lock Screen operation has not reached a safe stopping point. Try again after it finishes."
        )
        return false
    }

    func completeOnboarding(with wallpaper: WallpaperItem) {
        state.didCompleteOnboarding = true
        state.globalAssignment.wallpaperID = wallpaper.id
        selectedWallpaperID = wallpaper.id
        persistAndApply()
    }

    func importUsingPanel(andApply: Bool = false) {
        let panel = NSOpenPanel()
        panel.title = "Choose video wallpapers"
        panel.message = "Motionpaper uses the video locally and never uploads it."
        panel.prompt = "Add to Library"
        panel.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK else { return }
        importURLs(panel.urls, andApply: andApply)
    }

    func importURLs(_ urls: [URL], andApply: Bool = false) {
        guard !urls.isEmpty else { return }
        importQueue.append(ImportRequest(urls: urls, andApply: andApply))
        guard !isImporting else { return }
        isImporting = true
        Task {
            while !importQueue.isEmpty {
                let request = importQueue.removeFirst()
                await processImport(request)
            }
            isImporting = false
        }
    }

    /// Copies one of Apple's downloaded Aerials into Motionpaper's own folder and imports the copy,
    /// since macOS deletes its Aerial videos whenever it refreshes the catalog.
    func importAppleAerial(_ aerial: AppleAerial) {
        Task {
            do {
                importURLs([try await AppleAerialLibrary.copy(aerial)], andApply: false)
            } catch {
                notice = AppNotice(
                    kind: .warning,
                    title: "Aerial not added",
                    message: "Motionpaper couldn't copy \(aerial.title): \(error.localizedDescription)"
                )
            }
        }
    }

    func setWallpaper(_ item: WallpaperItem, displayID: String? = nil) {
        guard isWallpaperAvailable(item) else {
            notice = AppNotice(
                kind: .warning,
                title: "Video source is missing",
                message:
                    "Motionpaper left the current wallpaper unchanged because it can no longer find the video for \(item.title). Open the Library and use Locate Source to reconnect it."
            )
            return
        }
        selectedWallpaperID = item.id
        let updatesAllDisplays = displayID == nil || state.preferences.linkDisplays
        if let displayID, !state.preferences.linkDisplays {
            var assignment = state.displayAssignments[displayID] ?? state.globalAssignment
            assignment.wallpaperID = item.id
            state.displayAssignments[displayID] = assignment
        } else {
            state.globalAssignment.wallpaperID = item.id
            if !state.preferences.linkDisplays {
                let knownDisplayIDs = Set(state.displayAssignments.keys).union(displays.map(\.id))
                for displayID in knownDisplayIDs {
                    var assignment = state.displayAssignments[displayID] ?? state.globalAssignment
                    assignment.wallpaperID = item.id
                    state.displayAssignments[displayID] = assignment
                }
            }
        }
        state.didCompleteOnboarding = true
        persistAndApply()
        if updatesAllDisplays {
            synchronizeNativeLockScreenIfActive()
            synchronizeLockScreenIfInstalled()
        }
    }

    func setPaused(_ paused: Bool) {
        state.preferences.isPaused = paused
        persist()
        coordinator.update(state: state)
    }

    func togglePause() { setPaused(!state.preferences.isPaused) }

    func setEnergyProfile(_ profile: EnergyProfile) {
        state.preferences.energyProfile = profile
        persistAndUpdate()
    }

    func setPlaybackSpeed(_ speed: Double) {
        state.preferences.playbackSpeed = speed
        persistAndUpdate()
    }

    func setLinkDisplays(_ linked: Bool) {
        guard state.preferences.linkDisplays != linked else { return }
        if !linked {
            // Framing remains per-display while linked, but every display should
            // begin an unlinked session with the wallpaper the user was just
            // seeing instead of reviving a stale historical selection.
            let knownDisplayIDs = Set(state.displayAssignments.keys).union(displays.map(\.id))
            for displayID in knownDisplayIDs {
                var assignment = state.displayAssignments[displayID] ?? state.globalAssignment
                assignment.wallpaperID = state.globalAssignment.wallpaperID
                state.displayAssignments[displayID] = assignment
            }
        }
        state.preferences.linkDisplays = linked
        persistAndApply()
    }

    func setScaleMode(_ mode: WallpaperScaleMode, displayID: String? = nil) {
        if let displayID {
            var assignment = state.displayAssignments[displayID] ?? state.globalAssignment
            assignment.scaleMode = mode
            state.displayAssignments[displayID] = assignment
        } else {
            state.globalAssignment.scaleMode = mode
        }
        persistAndUpdate(reconfigureWindows: true)
    }

    func setFocalPoint(
        _ point: NormalizedPoint,
        displayID: String? = nil,
        persistChange: Bool = true
    ) {
        if let displayID {
            var assignment = state.displayAssignments[displayID] ?? state.globalAssignment
            assignment.focalPoint = point
            state.displayAssignments[displayID] = assignment
        } else {
            state.globalAssignment.focalPoint = point
        }
        if persistChange {
            persistAndUpdate(reconfigureWindows: true)
        } else {
            coordinator.update(state: state, reconfigureWindows: true)
        }
    }

    func setZoom(
        _ zoom: Double,
        displayID: String? = nil,
        persistChange: Bool = true
    ) {
        let repairedZoom = min(
            max(
                zoom.isFinite ? zoom : 1,
                DisplayAssignment.zoomRange.lowerBound
            ),
            DisplayAssignment.zoomRange.upperBound
        )
        if let displayID {
            var assignment = state.displayAssignments[displayID] ?? state.globalAssignment
            assignment.zoom = repairedZoom
            state.displayAssignments[displayID] = assignment
        } else {
            state.globalAssignment.zoom = repairedZoom
        }
        if persistChange {
            persistAndUpdate(reconfigureWindows: true)
        } else {
            coordinator.update(state: state, reconfigureWindows: true)
        }
    }

    func setHonorReduceMotion(_ enabled: Bool) {
        state.preferences.honorReduceMotion = enabled
        persistAndUpdate()
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LaunchAtLoginManager.setEnabled(enabled)
            let isEnabled = LaunchAtLoginManager.isEnabled
            state.preferences.launchAtLogin = isEnabled
            if enabled, !isEnabled {
                notice =
                    LaunchAtLoginManager.requiresApproval
                    ? launchAtLoginApprovalNotice()
                    : AppNotice(
                        kind: .error,
                        title: "Launch at Login did not stay enabled",
                        message:
                            "macOS did not keep the login item registered. Move Motionpaper to Applications and try again."
                    )
            }
            persist()
        } catch {
            state.preferences.launchAtLogin = LaunchAtLoginManager.isEnabled
            if enabled, LaunchAtLoginManager.requiresApproval {
                notice = launchAtLoginApprovalNotice()
            } else {
                notice = AppNotice(
                    kind: .error, title: "Could not change login setting", message: error.localizedDescription)
            }
            // Persist the truthful system state even when ServiceManagement
            // rejected the requested transition.
            persist()
        }
    }

    func refreshLaunchAtLoginStatus() {
        let isEnabled = LaunchAtLoginManager.isEnabled
        guard state.preferences.launchAtLogin != isEnabled else { return }
        state.preferences.launchAtLogin = isEnabled
        persist()
    }

    func rename(_ item: WallpaperItem, to title: String) {
        guard let index = state.importedWallpapers.firstIndex(where: { $0.id == item.id }) else { return }
        let trimmed = normalizedWallpaperTitle(title, fallback: "")
        guard !trimmed.isEmpty else { return }
        state.importedWallpapers[index].title = trimmed
        persist()
        if state.globalAssignment.wallpaperID == item.id {
            synchronizeNativeLockScreenIfActive()
        }
    }

    @discardableResult
    func saveGradient(
        replacing itemID: UUID? = nil,
        title: String,
        definition: ProceduralGradientDefinition,
        andApply: Bool
    ) -> WallpaperItem {
        let repairedDefinition = definition.repaired()
        let fallbackTitle = itemID == nil ? "Untitled Gradient" : "Custom Gradient"
        let normalizedTitle = normalizedWallpaperTitle(title, fallback: fallbackTitle)
        let savedItem: WallpaperItem

        if let itemID,
            let index = state.importedWallpapers.firstIndex(where: { $0.id == itemID }),
            case .customGradient = state.importedWallpapers[index].source
        {
            state.importedWallpapers[index].title = normalizedTitle
            state.importedWallpapers[index].source = .customGradient(repairedDefinition)
            state.importedWallpapers[index].metadata = nil
            savedItem = state.importedWallpapers[index]
            coordinator.invalidateSource(id: savedItem.id)
        } else {
            savedItem = WallpaperItem(
                title: normalizedTitle,
                source: .customGradient(repairedDefinition)
            )
            state.importedWallpapers.insert(savedItem, at: 0)
        }

        selectedWallpaperID = savedItem.id
        if andApply {
            setWallpaper(savedItem)
        } else if isWallpaperAssigned(savedItem.id) {
            persistAndApply()
            if state.globalAssignment.wallpaperID == savedItem.id {
                synchronizeNativeLockScreenIfActive()
                synchronizeLockScreenIfInstalled()
            }
        } else {
            persist()
        }
        return savedItem
    }

    func remove(_ item: WallpaperItem) {
        guard !item.isBuiltIn else { return }
        let removedItemWasSelected = selectedWallpaperID == item.id
        state.importedWallpapers.removeAll { $0.id == item.id }
        if state.globalAssignment.wallpaperID == item.id {
            state.globalAssignment.wallpaperID = WallpaperItem.auroraID
        }
        state.displayAssignments = state.displayAssignments.mapValues { assignment in
            guard assignment.wallpaperID == item.id else { return assignment }
            var repaired = assignment
            repaired.wallpaperID = state.globalAssignment.wallpaperID
            return repaired
        }
        if removedItemWasSelected {
            selectedWallpaperID = state.globalAssignment.wallpaperID
        }
        coordinator.invalidateSource(id: item.id)
        ThumbnailService.shared.evict(item.id)
        if case .video(let reference) = item.source,
            AppleAerialLibrary.isCopy(URL(fileURLWithPath: reference.originalPath)),
            !state.importedWallpapers.contains(where: {
                guard case .video(let other) = $0.source else { return false }
                return other.originalPath == reference.originalPath
            })
        {
            AppleAerialLibrary.removeCopy(at: URL(fileURLWithPath: reference.originalPath))
        }
        persistAndApply()
        synchronizeNativeLockScreenIfActive()
        synchronizeLockScreenIfInstalled()
    }

    func reveal(_ item: WallpaperItem) {
        guard case .video(let reference) = item.source else { return }
        let access = BookmarkAccess.resolve(reference)
        NSWorkspace.shared.activateFileViewerSelecting([access.url])
        withExtendedLifetime(access) {}
    }

    func locate(_ item: WallpaperItem) {
        guard case .video = item.source,
            state.importedWallpapers.contains(where: { $0.id == item.id })
        else { return }
        let panel = NSOpenPanel()
        panel.title = "Locate \(item.title)"
        panel.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do {
                let inspected = try await VideoInspector.inspect(url)
                guard let currentIndex = state.importedWallpapers.firstIndex(where: { $0.id == item.id }) else {
                    return
                }
                state.importedWallpapers[currentIndex].source = .video(
                    VideoReference(
                        bookmark: BookmarkAccess.makeBookmark(for: url),
                        originalPath: url.path
                    ))
                state.importedWallpapers[currentIndex].metadata = inspected.metadata
                coordinator.invalidateSource(id: item.id)
                ThumbnailService.shared.evict(item.id)
                persistAndApply()
                synchronizeNativeLockScreenIfActive()
                synchronizeLockScreenIfInstalled()
            } catch {
                notice = AppNotice(kind: .error, title: "That file cannot be used", message: error.localizedDescription)
            }
        }
    }

    func assignment(for displayID: String) -> DisplayAssignment {
        var assignment = state.displayAssignments[displayID] ?? state.globalAssignment
        if state.preferences.linkDisplays {
            assignment.wallpaperID = state.globalAssignment.wallpaperID
        }
        return assignment
    }

    func isWallpaperAvailable(_ item: WallpaperItem) -> Bool {
        guard case .video(let reference) = item.source else { return true }
        let access = BookmarkAccess.resolve(reference)
        defer { withExtendedLifetime(access) {} }
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: access.url.path, isDirectory: &isDirectory)
            && !isDirectory.boolValue
    }

    func item(for displayID: String) -> WallpaperItem? {
        state.wallpaper(id: assignment(for: displayID).wallpaperID)
    }

    func installLockScreenCompanion() {
        do {
            try lockScreenManager.install()
            lockScreenManager.openSystemSettings()
            guard !persistenceIsReadOnly else {
                notice = AppNotice(
                    kind: .warning,
                    title: "Companion installed without changing media",
                    message:
                        "These settings belong to a newer Motionpaper version, so its staged Lock Screen media was left untouched."
                )
                return
            }
            synchronizeLockScreenIfInstalled(reportsInstallationResult: true)
        } catch {
            notice = AppNotice(kind: .error, title: "Installation failed", message: error.localizedDescription)
        }
    }

    func startSelectedScreenSaver() {
        Task {
            do {
                try await lockScreenManager.startSelectedScreenSaver()
            } catch {
                notice = AppNotice(
                    kind: .error,
                    title: "Screen saver could not start",
                    message: error.localizedDescription
                )
            }
        }
    }

    func uninstallLockScreenCompanion() {
        do {
            cancelLockScreenSynchronization()
            try lockScreenManager.uninstall()
            notice = AppNotice(
                kind: .info,
                title: "Companion removed",
                message: "Choose another screen saver in Wallpaper settings if Motionpaper was still selected."
            )
            lockScreenManager.openSystemSettings()
        } catch {
            notice = AppNotice(kind: .error, title: "Uninstall failed", message: error.localizedDescription)
        }
    }

    func enableNativeLockScreen() {
        guard nativeLockUserTask == nil else { return }
        guard let item = currentWallpaper else {
            notice = AppNotice(
                kind: .error,
                title: "No wallpaper is selected",
                message: "Choose a Motionpaper wallpaper before enabling Native Lock Screen."
            )
            return
        }

        systemWallpaperSync.stop()
        nativeLockUserTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.nativeLockUserTask = nil
                // Resumes the still if activation didn't stick.
                self.synchronizeSystemWallpaper()
            }
            do {
                try await self.nativeLockScreenManager.install(item: item)
                try Task.checkCancellation()
                self.notice = AppNotice(
                    kind: .info,
                    title: "Native Lock Screen enabled — experimental",
                    message:
                        "Motionpaper registered \(item.title) with Tahoe's native wallpaper renderer. No separate Update Native Copy step is required. Please test at least three consecutive lock/unlock cycles with Control–Command–Q, the power/Touch ID button, and lid wake; Restore Previous Wallpaper reverses the integration when the saved nodes remain safe to restore."
                )
                if self.currentWallpaper != item {
                    self.synchronizeNativeLockScreenIfActive()
                }
            } catch is CancellationError {
                return
            } catch {
                self.nativeLockScreenManager.refreshStatus()
                self.notice = AppNotice(
                    kind: .error,
                    title: "Native Lock Screen could not be enabled",
                    message: error.localizedDescription
                )
            }
        }
    }

    func restoreNativeLockScreen() {
        guard nativeLockUserTask == nil else { return }
        pendingNativeLockWallpaper = nil
        nativeLockUserTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.nativeLockUserTask = nil
                self.synchronizeSystemWallpaper()
            }
            do {
                let result = try await self.nativeLockScreenManager.restore()
                try Task.checkCancellation()
                guard result.removedInstallation || result.restoredWallpaperSelection else {
                    self.notice = AppNotice(kind: .info, title: "Nothing to restore", message: "Nothing was changed.")
                    return
                }
                let message: String
                if !result.restoredWallpaperSelection, self.state.preferences.matchesSystemWallpaper {
                    // The user picked a wallpaper in System Settings meanwhile. Keep it, and stop
                    // the still from replacing it later.
                    self.setMatchesSystemWallpaper(false)
                    message =
                        "Native Lock Screen is off. The wallpaper you picked since then was kept, so the lock screen still is off too. You can turn it back on above."
                } else if self.state.preferences.matchesSystemWallpaper {
                    message = "Native Lock Screen is off. Your lock screen will show a still of your wallpaper."
                } else if result.restoredWallpaperSelection {
                    message = "Native Lock Screen is off and your previous wallpaper is back."
                } else {
                    message = "Native Lock Screen is off. The wallpaper you picked since then was kept."
                }
                self.notice = AppNotice(kind: .info, title: "Native Lock Screen turned off", message: message)
            } catch is CancellationError {
                return
            } catch {
                self.nativeLockScreenManager.refreshStatus()
                self.notice = AppNotice(
                    kind: .error,
                    title: "Native Lock Screen could not be restored",
                    message: error.localizedDescription
                )
            }
        }
    }

    func refreshNativeLockScreenStatus() {
        nativeLockScreenManager.refreshStatus()
    }

    func exportDiagnostics() {
        let nativeSupported: Bool
        if case .supported = nativeLockScreenManager.availability {
            nativeSupported = true
        } else {
            nativeSupported = false
        }
        DiagnosticsExporter.export(
            state: state,
            displays: displays,
            status: playbackStatus,
            screenSaverInstalled: lockScreenManager.isInstalled,
            nativeLockStatus: nativeLockScreenManager.status,
            nativeLockSupported: nativeSupported
        )
    }

    private func persist() {
        guard !persistenceIsReadOnly else { return }
        do {
            try store.save(state)
        } catch {
            notice = AppNotice(kind: .error, title: "Settings could not be saved", message: error.localizedDescription)
        }
    }

    private func isWallpaperAssigned(_ id: UUID) -> Bool {
        guard state.didCompleteOnboarding else { return false }
        if state.globalAssignment.wallpaperID == id { return true }
        return !state.preferences.linkDisplays
            && state.displayAssignments.values.contains { $0.wallpaperID == id }
    }

    private func normalizedWallpaperTitle(
        _ title: String,
        fallback: String = "Wallpaper"
    ) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate = trimmed.isEmpty ? fallback : trimmed
        return String(candidate.prefix(120))
    }

    private func launchAtLoginApprovalNotice() -> AppNotice {
        AppNotice(
            kind: .warning,
            title: "Approval required for Launch at Login",
            message:
                "macOS still has Motionpaper disabled, so Launch at Login remains off. Open Login Items and allow Motionpaper, then switch this setting on again.",
            action: .openLoginItemsSettings
        )
    }

    private func refreshPersistedVideoReferences() {
        guard !persistenceIsReadOnly, bookmarkRefreshTask == nil else { return }
        let candidates = state.importedWallpapers.compactMap { item -> BookmarkRefreshCandidate? in
            guard case .video(let reference) = item.source else { return nil }
            return BookmarkRefreshCandidate(itemID: item.id, reference: reference)
        }
        guard !candidates.isEmpty else { return }

        let worker = Task.detached(priority: .utility) {
            var refreshed: [BookmarkRefreshResult] = []
            for candidate in candidates {
                guard !Task.isCancelled else { break }
                let access = BookmarkAccess.resolve(candidate.reference)
                let replacement: VideoReference? = withExtendedLifetime(access) {
                    let resolvedURL = access.url.standardizedFileURL
                    guard FileManager.default.fileExists(atPath: resolvedURL.path) else { return nil }
                    let originalURL = URL(fileURLWithPath: candidate.reference.originalPath).standardizedFileURL
                    guard access.isStale || resolvedURL != originalURL else { return nil }

                    var updated = candidate.reference
                    updated.originalPath = resolvedURL.path
                    if let bookmark = BookmarkAccess.makeBookmark(for: resolvedURL) {
                        updated.bookmark = bookmark
                    }
                    return updated == candidate.reference ? nil : updated
                }
                if let replacement {
                    refreshed.append(
                        BookmarkRefreshResult(
                            itemID: candidate.itemID,
                            original: candidate.reference,
                            replacement: replacement
                        ))
                }
            }
            return refreshed
        }

        bookmarkRefreshTask = Task { [weak self] in
            let refreshed = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard let self else { return }
            defer { self.bookmarkRefreshTask = nil }
            guard !Task.isCancelled, !self.persistenceIsReadOnly else { return }

            var changed = false
            for result in refreshed {
                guard
                    let index = self.state.importedWallpapers.firstIndex(where: { $0.id == result.itemID }),
                    self.state.importedWallpapers[index].source == .video(result.original)
                else { continue }
                self.state.importedWallpapers[index].source = .video(result.replacement)
                changed = true
            }
            if changed {
                DiagnosticsLog.shared.record("info", "Refreshed persistent references for moved video files")
                self.persist()
            }
        }
    }

    private func persistAndApply() {
        persist()
        if state.didCompleteOnboarding {
            coordinator.apply(state: state)
        } else {
            coordinator.update(state: state)
        }
        synchronizeSystemWallpaper()
    }

    func setMatchesSystemWallpaper(_ matches: Bool) {
        state.preferences.matchesSystemWallpaper = matches
        persist()
        synchronizeSystemWallpaper()
    }

    /// The native lock screen sets the system wallpaper itself, so the still
    /// steps aside while it is installed.
    private var systemWallpaperSyncIsAllowed: Bool {
        !persistenceIsReadOnly && state.didCompleteOnboarding && state.preferences.matchesSystemWallpaper
            && !nativeLockScreenManager.hasInstallation && !nativeLockScreenManager.isWorking
            && nativeLockUserTask == nil && nativeLockSynchronizationTask == nil
    }

    private func synchronizeSystemWallpaper() {
        guard systemWallpaperSyncIsAllowed else {
            systemWallpaperSync.stop()
            return
        }
        let targets = NSScreen.screens.compactMap { screen -> SystemWallpaperSync.Target? in
            guard let displayID = screen.motionpaperIdentity, let item = item(for: displayID) else { return nil }
            return SystemWallpaperSync.Target(
                screen: screen, displayID: displayID, item: item, assignment: assignment(for: displayID))
        }
        systemWallpaperSync.update(targets)
    }

    private func persistAndUpdate(reconfigureWindows: Bool = false) {
        persist()
        coordinator.update(state: state, reconfigureWindows: reconfigureWindows)
    }

    private func synchronizeLockScreenIfInstalled(
        reportsInstallationResult: Bool = false
    ) {
        cancelLockScreenSynchronization()
        guard !persistenceIsReadOnly, lockScreenManager.isInstalled else { return }
        let item = currentWallpaper
        let token = UUID()
        lockScreenSynchronizationToken = token
        lockScreenSynchronizationTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.lockScreenSynchronizationToken == token {
                    self.lockScreenSynchronizationTask = nil
                    self.lockScreenSynchronizationToken = nil
                }
            }
            do {
                guard try await self.lockScreenManager.synchronize(item: item),
                    !Task.isCancelled,
                    self.lockScreenSynchronizationToken == token
                else { return }
                if reportsInstallationResult {
                    self.notice = AppNotice(
                        kind: .info,
                        title: "Screen saver installed",
                        message:
                            "In the Screen Saver settings that just opened, choose Custom, then pick Motionpaper under Other. Hover over the preview to try it."
                    )
                }
            } catch is CancellationError {
                return
            } catch {
                guard self.lockScreenSynchronizationToken == token else { return }
                if reportsInstallationResult {
                    self.notice = AppNotice(
                        kind: .warning,
                        title: "Screen saver installed",
                        message:
                            "It couldn't copy your wallpaper yet, so it will show a placeholder until it can. \(error.localizedDescription)"
                    )
                } else {
                    self.notice = AppNotice(
                        kind: .warning,
                        title: "Lock Screen copy is out of date",
                        message: error.localizedDescription
                    )
                }
            }
        }
    }

    private func cancelLockScreenSynchronization() {
        lockScreenSynchronizationTask?.cancel()
        lockScreenManager.cancelSynchronization()
    }

    /// macOS occasionally rebuilds its Aerial catalog, which drops Motionpaper's entry while
    /// the lock screen still points at it. Put it back with the current wallpaper.
    private func healNativeLockScreenIfNeeded(_ status: NativeAerialInstallationStatus) {
        guard status.assetDroppedByCatalogRefresh, !persistenceIsReadOnly,
            nativeLockScreenManager.availability.allowsActivation,
            !nativeLockScreenManager.isWorking, nativeLockSynchronizationTask == nil,
            nativeLockUserTask == nil, let item = currentWallpaper
        else { return }
        DiagnosticsLog.shared.record("info", "macOS rebuilt its Aerial catalog; re-adding the native lock screen")
        nativeLockSynchronizationTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.nativeLockScreenManager.install(
                    item: item, selectionPolicy: .requireCurrentMotionpaperSelection)
                self.nativeLockSynchronizationTask = nil
                // The wallpaper may have changed while the healed copy was preparing.
                self.synchronizeNativeLockScreenIfActive()
                return
            } catch is CancellationError {
                self.nativeLockSynchronizationTask = nil
                return
            } catch {
                self.nativeLockScreenManager.refreshStatus()
                self.notice = AppNotice(
                    kind: .warning,
                    title: "Native Lock Screen needs attention",
                    message:
                        "macOS reset its wallpaper list and Motionpaper couldn't add yours back. Try Turn On Again on the Lock Screen page. \(error.localizedDescription)"
                )
            }
            self.nativeLockSynchronizationTask = nil
        }
    }

    private func synchronizeNativeLockScreenIfActive() {
        guard !persistenceIsReadOnly, state.didCompleteOnboarding,
            nativeLockScreenManager.isActive,
            let item = currentWallpaper,
            nativeLockScreenManager.requiresSynchronization(with: item)
        else { return }

        pendingNativeLockWallpaper = item
        guard nativeLockSynchronizationTask == nil else { return }
        nativeLockSynchronizationTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled, let next = self.pendingNativeLockWallpaper {
                self.pendingNativeLockWallpaper = nil
                guard self.nativeLockScreenManager.requiresSynchronization(with: next) else {
                    continue
                }
                do {
                    try await self.nativeLockScreenManager.install(
                        item: next,
                        selectionPolicy: .requireCurrentMotionpaperSelection
                    )
                } catch is CancellationError {
                    break
                } catch {
                    self.nativeLockScreenManager.refreshStatus()
                    self.notice = AppNotice(
                        kind: .warning,
                        title: "Native Lock Screen is out of date",
                        message:
                            "The desktop changed, but Tahoe's native lock wallpaper could not be updated. \(error.localizedDescription)"
                    )
                    break
                }
            }
            self.nativeLockSynchronizationTask = nil
            if !Task.isCancelled, self.pendingNativeLockWallpaper != nil {
                self.synchronizeNativeLockScreenIfActive()
            }
        }
    }

    private func processImport(_ request: ImportRequest) async {
        var proposed: [WallpaperItem] = []
        var failures: [String] = []
        for url in request.urls {
            do {
                let inspected = try await VideoInspector.inspect(url)
                proposed.append(
                    WallpaperItem(
                        title: url.deletingPathExtension().lastPathComponent,
                        source: .video(
                            VideoReference(
                                bookmark: BookmarkAccess.makeBookmark(for: url),
                                originalPath: url.path
                            )),
                        metadata: inspected.metadata
                    ))
            } catch {
                failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }

        var committed: [WallpaperItem] = []
        for item in proposed {
            guard case .video(let proposedReference) = item.source else { continue }
            let proposedURL = URL(fileURLWithPath: proposedReference.originalPath).standardizedFileURL
            if let duplicate = (state.importedWallpapers + committed).first(where: { existing in
                guard case .video(let reference) = existing.source else { return false }
                return URL(fileURLWithPath: reference.originalPath).standardizedFileURL == proposedURL
            }) {
                committed.append(duplicate)
            } else {
                state.importedWallpapers.insert(item, at: 0)
                committed.append(item)
            }
        }

        if request.andApply, let first = committed.first {
            setWallpaper(first)
        } else {
            persist()
        }
        if !failures.isEmpty {
            notice = AppNotice(
                kind: .error,
                title: failures.count == 1 ? "Video not added" : "Some videos were not added",
                message: failures.joined(separator: "\n")
            )
        }
    }
}

private struct ImportRequest {
    let urls: [URL]
    let andApply: Bool
}

private struct BookmarkRefreshCandidate: Sendable {
    let itemID: UUID
    let reference: VideoReference
}

private struct BookmarkRefreshResult: Sendable {
    let itemID: UUID
    let original: VideoReference
    let replacement: VideoReference
}
