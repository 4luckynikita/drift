import AppKit
import Foundation
import MotionpaperCore

@MainActor
final class LockScreenManager: ObservableObject {
    enum ManagerError: LocalizedError {
        case companionMissing
        case invalidBundle
        case destinationOccupied

        var errorDescription: String? {
            switch self {
            case .companionMissing: "The Motionpaper screen saver is missing from this app build."
            case .invalidBundle: "The embedded screen saver failed validation and was not installed."
            case .destinationOccupied:
                "A screen saver named Motionpaper.saver already exists but was not installed by Motionpaper. It was left untouched."
            }
        }
    }

    @Published private(set) var isInstalled = false
    @Published private(set) var compatibilityCopySize: Int64 = 0

    private let fileManager = FileManager.default
    let installationURL: URL
    let lockScreenDirectory: URL
    let compatibilityMovieURL: URL

    init() {
        installationURL = fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Screen Savers/Motionpaper.saver", isDirectory: true)
        lockScreenDirectory = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Motionpaper/Lock Screen", isDirectory: true)
        compatibilityMovieURL = lockScreenDirectory.appendingPathComponent("current.mov")
        refreshStatus()
    }

    var embeddedSaverURL: URL? {
        Bundle.main.builtInPlugInsURL?.appendingPathComponent("Motionpaper.saver", isDirectory: true)
    }

    func refreshStatus() {
        isInstalled = isOurCompanion(at: installationURL)
        compatibilityCopySize = Int64(
            (try? compatibilityMovieURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    func install() throws {
        guard let source = embeddedSaverURL,
            fileManager.fileExists(atPath: source.path)
        else { throw ManagerError.companionMissing }
        guard
            Bundle(url: source)?.object(forInfoDictionaryKey: "NSPrincipalClass") as? String
                == "MotionpaperScreenSaverView"
        else {
            throw ManagerError.invalidBundle
        }

        let parent = installationURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
        if fileManager.fileExists(atPath: installationURL.path), !isOurCompanion(at: installationURL) {
            throw ManagerError.destinationOccupied
        }
        let staged = parent.appendingPathComponent(".Motionpaper.saver.installing-\(UUID().uuidString)")
        defer { try? fileManager.removeItem(at: staged) }
        try fileManager.copyItem(at: source, to: staged)

        if fileManager.fileExists(atPath: installationURL.path) {
            _ = try fileManager.replaceItemAt(installationURL, withItemAt: staged)
        } else {
            try fileManager.moveItem(at: staged, to: installationURL)
        }
        refreshStatus()
        DiagnosticsLog.shared.record("info", "Installed the per-user lock-screen companion")
    }

    func uninstall() throws {
        if fileManager.fileExists(atPath: installationURL.path) {
            guard isOurCompanion(at: installationURL) else { throw ManagerError.destinationOccupied }
            var resultingURL: NSURL?
            try fileManager.trashItem(at: installationURL, resultingItemURL: &resultingURL)
        }
        try removeCompatibilityMovieIfPresent()
        refreshStatus()
        DiagnosticsLog.shared.record("info", "Moved the per-user lock-screen companion to Trash")
    }

    func synchronize(item: WallpaperItem?) throws {
        guard isInstalled else { return }
        try fileManager.createDirectory(at: lockScreenDirectory, withIntermediateDirectories: true)

        guard let item, case .video(let reference) = item.source else {
            try removeCompatibilityMovieIfPresent()
            refreshStatus()
            return
        }
        let source = BookmarkAccess.resolve(reference).url
        guard fileManager.fileExists(atPath: source.path) else { throw VideoInspectionError.missing }

        let staged = lockScreenDirectory.appendingPathComponent(".current-\(UUID().uuidString).mov")
        do {
            try fileManager.linkItem(at: source, to: staged)
        } catch {
            // Cross-volume media cannot be hard-linked. FileManager uses APFS cloning where
            // available; otherwise this is the one explicit compatibility copy the UI discloses.
            try fileManager.copyItem(at: source, to: staged)
        }
        if fileManager.fileExists(atPath: compatibilityMovieURL.path) {
            _ = try fileManager.replaceItemAt(compatibilityMovieURL, withItemAt: staged)
        } else {
            try fileManager.moveItem(at: staged, to: compatibilityMovieURL)
        }
        refreshStatus()
    }

    func openSystemSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Wallpaper-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    private func removeCompatibilityMovieIfPresent() throws {
        if fileManager.fileExists(atPath: compatibilityMovieURL.path) {
            try fileManager.removeItem(at: compatibilityMovieURL)
        }
    }

    private func isOurCompanion(at url: URL) -> Bool {
        Bundle(url: url)?.bundleIdentifier == "io.github.fourluckynikita.motionpaper.screensaver"
    }
}
