import AppKit
import CryptoKit
import Foundation
import MotionpaperCore

@MainActor
final class LockScreenManager: ObservableObject {
    enum ManagerError: LocalizedError {
        case companionMissing
        case companionNotInstalled
        case invalidBundle
        case destinationOccupied
        case screenSaverEngineMissing
        case unsafeCompatibilityPath

        var errorDescription: String? {
            switch self {
            case .companionMissing: "The Motionpaper screen saver is missing from this app build."
            case .companionNotInstalled:
                "Install the Motionpaper screen saver companion before starting it."
            case .invalidBundle: "The embedded screen saver failed validation and was not installed."
            case .destinationOccupied:
                "A screen saver named Motionpaper.saver already exists but was not installed by Motionpaper. It was left untouched."
            case .screenSaverEngineMissing:
                "The macOS Screen Saver Engine could not be found at its expected system location."
            case .unsafeCompatibilityPath:
                "Motionpaper found an unexpected item at its compatibility-media path and left it untouched."
            }
        }
    }

    @Published private(set) var isInstalled = false
    @Published private(set) var compatibilityCopySize: Int64 = 0
    @Published private(set) var isSynchronizing = false
    @Published private(set) var needsUpdate = false

    private let fileManager = FileManager.default
    let installationURL: URL
    let lockScreenDirectory: URL
    let compatibilityMovieURL: URL
    let compatibilityManifestURL: URL
    private let screenSaverEngineURL = URL(
        fileURLWithPath: "/System/Library/CoreServices/ScreenSaverEngine.app", isDirectory: true)
    private var synchronizationGeneration: UInt = 0
    private var synchronizationCount = 0
    private let stager = CompatibilityStager()

    init() {
        installationURL = fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Screen Savers/Motionpaper.saver", isDirectory: true)
        lockScreenDirectory = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Motionpaper/Lock Screen", isDirectory: true)
        compatibilityMovieURL = lockScreenDirectory.appendingPathComponent("current.mov")
        compatibilityManifestURL = lockScreenDirectory.appendingPathComponent("current.json")
        Self.removeOrphanedCandidates(in: lockScreenDirectory)
        refreshStatus()
    }

    var embeddedSaverURL: URL? {
        Bundle.main.builtInPlugInsURL?.appendingPathComponent("Motionpaper.saver", isDirectory: true)
    }

    func refreshStatus() {
        isInstalled = isOurCompanion(at: installationURL)
        needsUpdate =
            isInstalled
            && embeddedSaverURL.flatMap(Self.bundleFingerprint)
                != Self.bundleFingerprint(at: installationURL)
        compatibilityCopySize = Int64(
            (try? compatibilityMovieURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    func install() throws {
        guard let source = embeddedSaverURL,
            fileManager.fileExists(atPath: source.path)
        else { throw ManagerError.companionMissing }
        guard Self.isStructurallyValidCompanion(at: source) else {
            throw ManagerError.invalidBundle
        }

        let parent = installationURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
        let hasExistingCompanion = Self.pathEntryExists(at: installationURL)
        if hasExistingCompanion, !isOurCompanion(at: installationURL) {
            throw ManagerError.destinationOccupied
        }

        let token = UUID().uuidString
        let stagedBundle = parent.appendingPathComponent(".Motionpaper.saver.installing-\(token)")
        defer { try? fileManager.removeItem(at: stagedBundle) }

        try fileManager.copyItem(at: source, to: stagedBundle)
        guard Self.isStructurallyValidCompanion(at: stagedBundle) else {
            throw ManagerError.invalidBundle
        }

        if hasExistingCompanion {
            _ = try fileManager.replaceItemAt(
                installationURL,
                withItemAt: stagedBundle,
                backupItemName: nil,
                options: [.usingNewMetadataOnly]
            )
            Self.restartScreenSaverHosts()
        } else {
            try fileManager.moveItem(at: stagedBundle, to: installationURL)
        }
        refreshStatus()
        DiagnosticsLog.shared.record("info", "Installed the per-user lock-screen companion")
    }

    /// macOS keeps a loaded saver's code in memory, so an updated companion
    /// only takes effect once the processes hosting it restart. Both relaunch
    /// on demand.
    private static func restartScreenSaverHosts() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        process.arguments = ["-q", "legacyScreenSaver", "WallpaperLegacyExtension"]
        try? process.run()
    }

    func uninstall() throws {
        synchronizationGeneration &+= 1
        if Self.pathEntryExists(at: installationURL) {
            guard isOurCompanion(at: installationURL) else { throw ManagerError.destinationOccupied }
        }
        if Self.pathEntryExists(at: compatibilityMovieURL) {
            try Self.validateSafeFile(at: compatibilityMovieURL)
        }
        if Self.pathEntryExists(at: compatibilityManifestURL) {
            try Self.validateSafeFile(at: compatibilityManifestURL)
        }
        if Self.pathEntryExists(at: installationURL) {
            var resultingURL: NSURL?
            try fileManager.trashItem(at: installationURL, resultingItemURL: &resultingURL)
        }
        try removeCompatibilityMovieIfPresent()
        try Self.removeSafeFileIfPresent(at: compatibilityManifestURL)
        refreshStatus()
        DiagnosticsLog.shared.record("info", "Moved the per-user lock-screen companion to Trash")
    }

    /// Invalidates the manager-side transaction immediately. The caller still
    /// cancels its owning Task so VideoToolbox/Core Image work receives
    /// cooperative cancellation as well.
    func cancelSynchronization() {
        synchronizationGeneration &+= 1
    }

    /// Returns false when a newer synchronization or uninstall superseded this
    /// request. Superseded work is intentionally silent to avoid stale UI.
    func synchronize(item: WallpaperItem?) async throws -> Bool {
        guard isInstalled else { return false }
        synchronizationGeneration &+= 1
        let generation = synchronizationGeneration
        synchronizationCount += 1
        isSynchronizing = true
        defer {
            synchronizationCount -= 1
            isSynchronizing = synchronizationCount > 0
        }

        let directory = lockScreenDirectory
        let destination = compatibilityMovieURL
        let manifest = compatibilityManifestURL
        let candidate: CompatibilityCandidate
        do {
            candidate = try await stager.prepare(
                item: item, directory: directory, destination: destination, manifest: manifest)
        } catch {
            guard generation == synchronizationGeneration else { return false }
            throw error
        }

        guard generation == synchronizationGeneration else {
            if case .staged(let url, _) = candidate {
                try? fileManager.removeItem(at: url)
            }
            return false
        }

        // The expensive link/copy is complete. Keep the generation check and
        // atomic filesystem commit on the MainActor so a newer sync or uninstall
        // cannot interleave and then be overwritten by this candidate.
        try Self.commitCompatibilityCandidate(candidate, destination: destination, manifest: manifest)
        refreshStatus()
        return true
    }

    func openSystemSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Wallpaper-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Starts the user's currently selected screen saver through Apple's system
    /// engine. Whether authentication is required is controlled exclusively by
    /// the user's “Require password after screen saver begins” setting.
    func startSelectedScreenSaver() async throws {
        refreshStatus()
        guard isInstalled else { throw ManagerError.companionNotInstalled }
        guard let engineBundle = Bundle(url: screenSaverEngineURL),
            engineBundle.bundleIdentifier == "com.apple.ScreenSaver.Engine",
            engineBundle.executableURL != nil
        else { throw ManagerError.screenSaverEngineMissing }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = true
        try await withCheckedThrowingContinuation {
            (continuation: CheckedContinuation<Void, Error>) in
            NSWorkspace.shared.openApplication(
                at: screenSaverEngineURL,
                configuration: configuration
            ) { _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    private func removeCompatibilityMovieIfPresent() throws {
        try Self.removeSafeFileIfPresent(at: compatibilityMovieURL)
    }

    fileprivate enum CompatibilityCandidate: Sendable {
        case unchanged
        case refreshManifest(CompatibilityManifest)
        case remove
        case staged(URL, CompatibilityManifest)
    }

    nonisolated fileprivate static func prepareCompatibilityCandidate(
        item: WallpaperItem?,
        directory: URL,
        destination: URL,
        manifest: URL
    ) throws -> CompatibilityCandidate {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let item, case .video(let reference) = item.source else { return .remove }

        let access = BookmarkAccess.resolve(reference)
        defer { withExtendedLifetime(access) {} }
        let source = access.url
        guard fileManager.fileExists(atPath: source.path) else { throw VideoInspectionError.missing }
        let sourceValues = try source.resourceValues(forKeys: [.isRegularFileKey, .isReadableKey])
        guard sourceValues.isRegularFile == true, sourceValues.isReadable != false else {
            throw VideoInspectionError.unreadable
        }
        let signature = try compatibilitySignature(for: source)
        if filesShareStorage(source, destination) {
            return manifestMatches(signature, at: manifest) ? .unchanged : .refreshManifest(signature)
        }
        if copiedFilesAppearIdentical(source, destination, manifest: manifest, signature: signature) {
            return .unchanged
        }

        let staged = directory.appendingPathComponent(".current-\(UUID().uuidString).mov")
        do {
            do {
                try fileManager.linkItem(at: source, to: staged)
            } catch {
                // Cross-volume media cannot be hard-linked. FileManager uses APFS cloning where
                // available; otherwise this is the one explicit compatibility copy the UI discloses.
                try fileManager.copyItem(at: source, to: staged)
            }
            return .staged(staged, signature)
        } catch {
            try? fileManager.removeItem(at: staged)
            throw error
        }
    }

    nonisolated fileprivate static func commitCompatibilityCandidate(
        _ candidate: CompatibilityCandidate,
        destination: URL,
        manifest: URL
    ) throws {
        let fileManager = FileManager.default
        switch candidate {
        case .unchanged:
            return
        case .refreshManifest(let signature):
            try removeSafeFileIfPresent(at: manifest)
            let data = try JSONEncoder().encode(signature)
            try data.write(to: manifest, options: [.atomic, .completeFileProtectionUnlessOpen])
        case .remove:
            try removeSafeFileIfPresent(at: destination)
            try removeSafeFileIfPresent(at: manifest)
        case .staged(let staged, let signature):
            defer { try? fileManager.removeItem(at: staged) }
            if pathEntryExists(at: manifest) {
                try validateSafeFile(at: manifest)
            }
            try CompatibilityFileTransaction.install(stagedFile: staged, at: destination)
            try removeSafeFileIfPresent(at: manifest)
            let data = try JSONEncoder().encode(signature)
            try data.write(to: manifest, options: [.atomic, .completeFileProtectionUnlessOpen])
        }
    }

    nonisolated private static func copiedFilesAppearIdentical(
        _ source: URL,
        _ destination: URL,
        manifest: URL,
        signature: CompatibilityManifest
    ) -> Bool {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: destination.path),
            let sourceValues = try? source.resourceValues(forKeys: [
                .fileResourceIdentifierKey, .fileSizeKey, .contentModificationDateKey,
            ]),
            let destinationValues = try? destination.resourceValues(
                forKeys: [.fileResourceIdentifierKey, .fileSizeKey, .contentModificationDateKey])
        else { return false }

        guard sourceValues.fileSize == destinationValues.fileSize,
            sourceValues.contentModificationDate == destinationValues.contentModificationDate,
            manifestMatches(signature, at: manifest)
        else { return false }
        return true
    }

    nonisolated private static func manifestMatches(
        _ signature: CompatibilityManifest, at manifest: URL
    ) -> Bool {
        guard let data = try? Data(contentsOf: manifest),
            let stored = try? JSONDecoder().decode(CompatibilityManifest.self, from: data)
        else { return false }
        return stored == signature
    }

    nonisolated private static func filesShareStorage(_ lhs: URL, _ rhs: URL) -> Bool {
        guard let left = try? lhs.resourceValues(forKeys: [.fileResourceIdentifierKey]),
            let right = try? rhs.resourceValues(forKeys: [.fileResourceIdentifierKey]),
            let leftID = left.fileResourceIdentifier as? AnyHashable,
            let rightID = right.fileResourceIdentifier as? AnyHashable
        else { return false }
        return leftID == rightID
    }

    nonisolated private static func compatibilitySignature(for source: URL) throws -> CompatibilityManifest {
        let values = try source.resourceValues(forKeys: [
            .fileResourceIdentifierKey, .fileSizeKey, .contentModificationDateKey,
        ])
        let identifier: String?
        if let data = values.fileResourceIdentifier as? Data {
            identifier = data.base64EncodedString()
        } else if let value = values.fileResourceIdentifier {
            identifier = String(describing: value)
        } else {
            identifier = nil
        }
        return CompatibilityManifest(
            sourcePath: source.standardizedFileURL.path,
            resourceIdentifier: identifier,
            fileSize: Int64(values.fileSize ?? 0),
            modificationDate: values.contentModificationDate,
            proceduralFingerprint: nil
        )
    }

    nonisolated fileprivate static func proceduralCompatibilityFingerprint(
        for item: WallpaperItem
    ) throws -> String {
        guard let definition = item.source.proceduralDefinition else {
            throw AerialMediaPreparationError.renderingFailed(
                "the compatibility wallpaper is not procedural"
            )
        }
        let payload = ProceduralCompatibilityFingerprintPayload(
            mediaPreparationRevision: legacyProceduralMediaPreparationRevision,
            definition: ProceduralPixelContract(definition)
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(payload)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    nonisolated fileprivate static func proceduralCompatibilityIsCurrent(
        fingerprint: String,
        destination: URL,
        manifest: URL
    ) -> Bool {
        guard let data = try? Data(contentsOf: manifest),
            let stored = try? JSONDecoder().decode(CompatibilityManifest.self, from: data),
            stored.proceduralFingerprint == fingerprint,
            let values = try? destination.resourceValues(forKeys: [
                .isRegularFileKey, .isReadableKey, .fileSizeKey,
            ]),
            values.isRegularFile == true,
            values.isReadable != false,
            let size = values.fileSize,
            size > 0,
            Int64(size) == stored.fileSize
        else { return false }
        return true
    }

    nonisolated fileprivate static let legacyProceduralMediaPreparationRevision = 2
    nonisolated fileprivate static let proceduralWorkingDirectoryPrefix = ".procedural-"
    nonisolated private static let proceduralWorkingDirectoryMarker =
        ".motionpaper-procedural-work-v1"
    nonisolated private static let proceduralWorkingDirectoryMarkerContents = Data(
        "io.github.fourluckynikita.motionpaper.procedural-work-v1".utf8
    )

    nonisolated private static func validateSafeFile(at url: URL) throws {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let type = attributes[.type] as? FileAttributeType,
            type == .typeRegular || type == .typeSymbolicLink
        else { throw ManagerError.unsafeCompatibilityPath }
    }

    nonisolated private static func removeSafeFileIfPresent(at url: URL) throws {
        do {
            try validateSafeFile(at: url)
        } catch let error as CocoaError {
            if error.code == .fileReadNoSuchFile { return }
            throw error
        } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileNoSuchFileError {
            return
        }
        try FileManager.default.removeItem(at: url)
    }

    nonisolated private static func removeOrphanedCandidates(in directory: URL) {
        let fileManager = FileManager.default
        guard
            let contents = try? fileManager.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: nil, options: [])
        else { return }
        for url in contents {
            if url.lastPathComponent.hasPrefix(".current-") && url.pathExtension == "mov" {
                try? removeSafeFileIfPresent(at: url)
            } else if url.lastPathComponent.hasPrefix(proceduralWorkingDirectoryPrefix) {
                removeOwnedProceduralWorkingDirectoryIfPresent(at: url)
            }
        }
    }

    nonisolated fileprivate static func prepareProceduralWorkingDirectory(at url: URL) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try fileManager.createDirectory(at: url, withIntermediateDirectories: false)
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else {
            throw ManagerError.unsafeCompatibilityPath
        }
        let marker = url.appendingPathComponent(proceduralWorkingDirectoryMarker)
        try proceduralWorkingDirectoryMarkerContents.write(
            to: marker,
            options: [.atomic, .completeFileProtectionUnlessOpen]
        )
    }

    /// Recursively removes only a random work directory carrying Motionpaper's
    /// exact ownership marker. A matching filename alone is never destructive
    /// authority, and symlinked directories/markers are rejected.
    nonisolated fileprivate static func removeOwnedProceduralWorkingDirectoryIfPresent(
        at url: URL
    ) {
        let fileManager = FileManager.default
        guard
            let directoryValues = try? url.resourceValues(forKeys: [
                .isDirectoryKey, .isSymbolicLinkKey,
            ]),
            directoryValues.isDirectory == true,
            directoryValues.isSymbolicLink != true
        else { return }

        let marker = url.appendingPathComponent(proceduralWorkingDirectoryMarker)
        guard
            let markerValues = try? marker.resourceValues(forKeys: [
                .isRegularFileKey, .isSymbolicLinkKey,
            ]),
            markerValues.isRegularFile == true,
            markerValues.isSymbolicLink != true,
            let contents = try? Data(contentsOf: marker),
            contents == proceduralWorkingDirectoryMarkerContents
        else { return }
        try? fileManager.removeItem(at: url)
    }

    private func isOurCompanion(at url: URL) -> Bool {
        Self.isStructurallyValidCompanion(at: url)
    }

    nonisolated private static func isStructurallyValidCompanion(at url: URL) -> Bool {
        guard let bundle = Bundle(url: url),
            let markerURL = bundle.url(forResource: "MotionpaperOwnership", withExtension: "plist"),
            let markerData = try? Data(contentsOf: markerURL),
            let marker = try? PropertyListSerialization.propertyList(from: markerData, format: nil)
                as? [String: Any]
        else { return false }
        return bundle.bundleIdentifier == "io.github.fourluckynikita.motionpaper.screensaver"
            && bundle.object(forInfoDictionaryKey: "NSPrincipalClass") as? String
                == "MotionpaperScreenSaverView"
            && bundle.object(forInfoDictionaryKey: "CFBundleExecutable") as? String
                == "MotionpaperScreenSaver"
            && bundle.object(forInfoDictionaryKey: "CFBundlePackageType") as? String == "BNDL"
            && bundle.executableURL != nil
            && marker["OwnerIdentifier"] as? String == "io.github.fourluckynikita.motionpaper"
            && marker["FormatVersion"] as? Int == 1
    }

    nonisolated private static func bundleFingerprint(at url: URL) -> String? {
        guard isStructurallyValidCompanion(at: url),
            let executable = Bundle(url: url)?.executableURL,
            let data = try? Data(contentsOf: executable, options: .mappedIfSafe)
        else { return nil }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    nonisolated private static func pathEntryExists(at url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil
    }
}

fileprivate struct CompatibilityManifest: Codable, Equatable, Sendable {
    let sourcePath: String
    let resourceIdentifier: String?
    let fileSize: Int64
    let modificationDate: Date?
    let proceduralFingerprint: String?
}

private struct ProceduralCompatibilityFingerprintPayload: Encodable {
    let mediaPreparationRevision: Int
    let definition: ProceduralPixelContract
}

/// Serializes potentially large cross-volume copies so rapid wallpaper changes
/// never launch several competing copies. The manager's generation check still
/// ensures only the newest completed candidate can be committed.
private actor CompatibilityStager {
    func prepare(
        item: WallpaperItem?,
        directory: URL,
        destination: URL,
        manifest: URL
    ) async throws -> LockScreenManager.CompatibilityCandidate {
        guard let item, item.source.proceduralDefinition != nil else {
            return try LockScreenManager.prepareCompatibilityCandidate(
                item: item,
                directory: directory,
                destination: destination,
                manifest: manifest
            )
        }

        let fingerprint = try LockScreenManager.proceduralCompatibilityFingerprint(for: item)
        if LockScreenManager.proceduralCompatibilityIsCurrent(
            fingerprint: fingerprint,
            destination: destination,
            manifest: manifest
        ) {
            return .unchanged
        }

        let fileManager = FileManager.default
        let token = UUID().uuidString
        let workingDirectory = directory.appendingPathComponent(
            "\(LockScreenManager.proceduralWorkingDirectoryPrefix)\(token)",
            isDirectory: true
        )
        let staged = directory.appendingPathComponent(".current-\(token).mov")
        try LockScreenManager.prepareProceduralWorkingDirectory(at: workingDirectory)
        defer {
            LockScreenManager.removeOwnedProceduralWorkingDirectoryIfPresent(
                at: workingDirectory
            )
        }
        do {
            let prepared = try await AerialMediaPreparer.prepare(
                item: item,
                in: workingDirectory
            )
            try Task.checkCancellation()
            try fileManager.moveItem(at: prepared.videoURL, to: staged)
            let values = try staged.resourceValues(forKeys: [.fileSizeKey])
            let size = Int64(values.fileSize ?? 0)
            guard size > 0 else {
                throw AerialMediaPreparationError.renderingFailed(
                    "the rendered screen-saver movie is empty"
                )
            }
            return .staged(
                staged,
                CompatibilityManifest(
                    sourcePath: "motionpaper-procedural:\(item.id.uuidString.lowercased())",
                    resourceIdentifier: nil,
                    fileSize: size,
                    modificationDate: nil,
                    proceduralFingerprint: fingerprint
                )
            )
        } catch {
            try? fileManager.removeItem(at: staged)
            throw error
        }
    }
}
