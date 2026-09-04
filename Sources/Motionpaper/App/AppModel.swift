import AppKit
import Combine
import MotionpaperCore
import UniformTypeIdentifiers

enum StudioSection: String, CaseIterable, Identifiable {
    case library
    case displays
    case playback
    case general
    case lockScreen
    case about

    var id: String { rawValue }
    var title: String {
        switch self {
        case .library: "Library"
        case .displays: "Displays"
        case .playback: "Playback"
        case .general: "General"
        case .lockScreen: "Lock Screen"
        case .about: "About"
        }
    }
    var symbol: String {
        switch self {
        case .library: "rectangle.stack.fill"
        case .displays: "display.2"
        case .playback: "play.square.stack"
        case .general: "gearshape.fill"
        case .lockScreen: "lock.square.stack.fill"
        case .about: "info.circle.fill"
        }
    }
}

struct AppNotice: Identifiable, Equatable {
    enum Kind { case info, warning, error }
    let id = UUID()
    let kind: Kind
    let title: String
    let message: String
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
    private let store: StateStore
    private let coordinator: WallpaperCoordinator
    private var persistenceIsReadOnly = false
    private var importQueue: [ImportRequest] = []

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

        coordinator.onDisplaysChanged = { [weak self] displays in self?.displays = displays }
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

    func start() {
        let restoredLoginSetting = LaunchAtLoginManager.isEnabled
        if restoredLoginSetting != state.preferences.launchAtLogin {
            state.preferences.launchAtLogin = restoredLoginSetting
            persist()
        }
        coordinator.start(with: state, activateWallpaper: state.didCompleteOnboarding)
        lockScreenManager.refreshStatus()
        synchronizeLockScreenIfInstalled()
    }

    func stop() {
        coordinator.stop()
    }

    func completeOnboarding(with wallpaper: WallpaperItem) {
        state.didCompleteOnboarding = true
        state.globalAssignment.wallpaperID = wallpaper.id
        selectedWallpaperID = wallpaper.id
        persistAndApply()
    }

    func importUsingPanel(andApply: Bool = true) {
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

    func importURLs(_ urls: [URL], andApply: Bool = true) {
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

    func setWallpaper(_ item: WallpaperItem, displayID: String? = nil) {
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
        if updatesAllDisplays { synchronizeLockScreenIfInstalled() }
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
        state.preferences.linkDisplays = linked
        persistAndApply()
    }

    func setScaleMode(_ mode: WallpaperScaleMode, displayID: String? = nil) {
        if let displayID, !state.preferences.linkDisplays {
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
        if let displayID, !state.preferences.linkDisplays {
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

    func setHonorReduceMotion(_ enabled: Bool) {
        state.preferences.honorReduceMotion = enabled
        persistAndUpdate()
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LaunchAtLoginManager.setEnabled(enabled)
            state.preferences.launchAtLogin = LaunchAtLoginManager.isEnabled
            persist()
        } catch {
            state.preferences.launchAtLogin = LaunchAtLoginManager.isEnabled
            notice = AppNotice(
                kind: .error, title: "Could not change login setting", message: error.localizedDescription)
        }
    }

    func rename(_ item: WallpaperItem, to title: String) {
        guard let index = state.importedWallpapers.firstIndex(where: { $0.id == item.id }) else { return }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        state.importedWallpapers[index].title = trimmed
        persist()
    }

    func remove(_ item: WallpaperItem) {
        guard !item.isBuiltIn else { return }
        state.importedWallpapers.removeAll { $0.id == item.id }
        if state.globalAssignment.wallpaperID == item.id {
            state.globalAssignment.wallpaperID = WallpaperItem.auroraID
        }
        state.displayAssignments = state.displayAssignments.mapValues { assignment in
            assignment.wallpaperID == item.id ? state.globalAssignment : assignment
        }
        coordinator.invalidateSource(id: item.id)
        ThumbnailService.shared.evict(item.id)
        persistAndApply()
        synchronizeLockScreenIfInstalled()
    }

    func reveal(_ item: WallpaperItem) {
        guard case .video(let reference) = item.source else { return }
        let access = BookmarkAccess.resolve(reference)
        NSWorkspace.shared.activateFileViewerSelecting([access.url])
        withExtendedLifetime(access) {}
    }

    func locate(_ item: WallpaperItem) {
        guard !item.isBuiltIn,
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
                synchronizeLockScreenIfInstalled()
            } catch {
                notice = AppNotice(kind: .error, title: "That file cannot be used", message: error.localizedDescription)
            }
        }
    }

    func assignment(for displayID: String) -> DisplayAssignment {
        state.preferences.linkDisplays
            ? state.globalAssignment
            : state.displayAssignments[displayID] ?? state.globalAssignment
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
            let item = currentWallpaper
            Task {
                do {
                    guard try await lockScreenManager.synchronize(item: item) else { return }
                    notice = AppNotice(
                        kind: .info,
                        title: "Companion installed",
                        message:
                            "Select Motionpaper in Wallpaper settings, then use Start Selected Screen Saver for a deterministic test. Control–Command–Q may show Tahoe's static system wallpaper. Authentication and lid-wake remain untested on this macOS build."
                    )
                } catch {
                    notice = AppNotice(
                        kind: .warning,
                        title: "Companion installed with fallback",
                        message:
                            "The screen saver is installed, but its video could not be staged. It will show the built-in animation. \(error.localizedDescription)"
                    )
                }
            }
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

    func exportDiagnostics() {
        DiagnosticsExporter.export(state: state, displays: displays, status: playbackStatus)
    }

    private func persist() {
        guard !persistenceIsReadOnly else { return }
        do {
            try store.save(state)
        } catch {
            notice = AppNotice(kind: .error, title: "Settings could not be saved", message: error.localizedDescription)
        }
    }

    private func persistAndApply() {
        persist()
        if state.didCompleteOnboarding {
            coordinator.apply(state: state)
        } else {
            coordinator.update(state: state)
        }
    }

    private func persistAndUpdate(reconfigureWindows: Bool = false) {
        persist()
        coordinator.update(state: state, reconfigureWindows: reconfigureWindows)
    }

    private func synchronizeLockScreenIfInstalled() {
        guard !persistenceIsReadOnly, lockScreenManager.isInstalled else { return }
        let item = currentWallpaper
        Task {
            do {
                guard try await lockScreenManager.synchronize(item: item) else { return }
            } catch {
                notice = AppNotice(
                    kind: .warning,
                    title: "Lock Screen copy is out of date",
                    message: error.localizedDescription
                )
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
