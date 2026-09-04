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

    init(store: StateStore = StateStore()) {
        self.store = store
        self.coordinator = WallpaperCoordinator()
        do {
            self.state = try store.load()
        } catch {
            self.state = PersistedState()
            self.notice = AppNotice(
                kind: .warning,
                title: "Settings were safely reset",
                message:
                    "Motionpaper preserved the unreadable settings file for diagnostics. \(error.localizedDescription)"
            )
        }

        coordinator.onDisplaysChanged = { [weak self] displays in self?.displays = displays }
        coordinator.onStatusChanged = { [weak self] status in self?.playbackStatus = status }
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
        isImporting = true
        Task {
            var added: [WallpaperItem] = []
            var failures: [String] = []
            for url in urls {
                do {
                    let inspected = try await VideoInspector.inspect(url)
                    let duplicate = state.importedWallpapers.first { item in
                        guard case .video(let reference) = item.source else { return false }
                        return URL(fileURLWithPath: reference.originalPath).standardizedFileURL
                            == url.standardizedFileURL
                    }
                    if let duplicate {
                        added.append(duplicate)
                        continue
                    }
                    added.append(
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
            for item in added where !state.importedWallpapers.contains(where: { $0.id == item.id }) {
                state.importedWallpapers.insert(item, at: 0)
            }
            isImporting = false
            if andApply, let first = added.first {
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

    func setWallpaper(_ item: WallpaperItem, displayID: String? = nil) {
        selectedWallpaperID = item.id
        if let displayID, !state.preferences.linkDisplays {
            var assignment = state.displayAssignments[displayID] ?? state.globalAssignment
            assignment.wallpaperID = item.id
            state.displayAssignments[displayID] = assignment
        } else {
            state.globalAssignment.wallpaperID = item.id
        }
        state.didCompleteOnboarding = true
        persistAndApply()
        synchronizeLockScreenIfInstalled()
    }

    func setPaused(_ paused: Bool) {
        state.preferences.isPaused = paused
        persist()
        coordinator.apply(state: state)
    }

    func togglePause() { setPaused(!state.preferences.isPaused) }

    func setEnergyProfile(_ profile: EnergyProfile) {
        state.preferences.energyProfile = profile
        persistAndApply()
    }

    func setPlaybackSpeed(_ speed: Double) {
        state.preferences.playbackSpeed = speed
        persistAndApply()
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
        persistAndApply()
    }

    func setFocalPoint(_ point: NormalizedPoint, displayID: String? = nil) {
        if let displayID, !state.preferences.linkDisplays {
            var assignment = state.displayAssignments[displayID] ?? state.globalAssignment
            assignment.focalPoint = point
            state.displayAssignments[displayID] = assignment
        } else {
            state.globalAssignment.focalPoint = point
        }
        persistAndApply()
    }

    func setHonorReduceMotion(_ enabled: Bool) {
        state.preferences.honorReduceMotion = enabled
        persistAndApply()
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
        state.displayAssignments = state.displayAssignments.mapValues { assignment in
            assignment.wallpaperID == item.id ? state.globalAssignment : assignment
        }
        if state.globalAssignment.wallpaperID == item.id {
            state.globalAssignment.wallpaperID = WallpaperItem.auroraID
        }
        Task { await ThumbnailService.shared.evict(item.id) }
        persistAndApply()
        synchronizeLockScreenIfInstalled()
    }

    func reveal(_ item: WallpaperItem) {
        guard case .video(let reference) = item.source else { return }
        let url = BookmarkAccess.resolve(reference).url
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func locate(_ item: WallpaperItem) {
        guard !item.isBuiltIn,
            let index = state.importedWallpapers.firstIndex(where: { $0.id == item.id })
        else { return }
        let panel = NSOpenPanel()
        panel.title = "Locate \(item.title)"
        panel.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do {
                let inspected = try await VideoInspector.inspect(url)
                state.importedWallpapers[index].source = .video(
                    VideoReference(
                        bookmark: BookmarkAccess.makeBookmark(for: url),
                        originalPath: url.path
                    ))
                state.importedWallpapers[index].metadata = inspected.metadata
                persistAndApply()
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
            try lockScreenManager.synchronize(item: currentWallpaper)
            notice = AppNotice(
                kind: .info,
                title: "Companion installed",
                message:
                    "Select Motionpaper in Wallpaper settings, then lock your Mac to test it. Lid-wake remains untested on this macOS build."
            )
            lockScreenManager.openSystemSettings()
        } catch {
            notice = AppNotice(kind: .error, title: "Installation failed", message: error.localizedDescription)
        }
    }

    func uninstallLockScreenCompanion() {
        do {
            try lockScreenManager.uninstall()
        } catch {
            notice = AppNotice(kind: .error, title: "Uninstall failed", message: error.localizedDescription)
        }
    }

    func exportDiagnostics() {
        DiagnosticsExporter.export(state: state, displays: displays, status: playbackStatus)
    }

    private func persist() {
        do {
            try store.save(state)
        } catch {
            notice = AppNotice(kind: .error, title: "Settings could not be saved", message: error.localizedDescription)
        }
    }

    private func persistAndApply() {
        persist()
        coordinator.apply(state: state)
    }

    private func synchronizeLockScreenIfInstalled() {
        guard lockScreenManager.isInstalled else { return }
        do {
            try lockScreenManager.synchronize(item: currentWallpaper)
        } catch {
            notice = AppNotice(
                kind: .warning,
                title: "Lock Screen copy is out of date",
                message: error.localizedDescription
            )
        }
    }
}
