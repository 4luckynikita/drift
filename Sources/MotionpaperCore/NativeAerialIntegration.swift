import CoreFoundation
import CryptoKit
import Darwin
import Foundation

@_silgen_name("flock")
private func motionpaperFlock(_ descriptor: Int32, _ operation: Int32) -> Int32

/// Files used by the experimental native Aerial integration.
///
/// The convenience initializer deliberately takes a root URL so callers and tests can point the
/// integration at an isolated tree. This type never discovers a user's Library directory itself.
public struct NativeAerialIntegrationPaths: Sendable {
    public let wallpaperRootURL: URL
    public let manifestURL: URL
    public let wallpaperStoreURL: URL
    public let mediaDirectoryURL: URL
    public let thumbnailDirectoryURL: URL
    public let backupDirectoryURL: URL

    public init(wallpaperRootURL: URL, backupDirectoryURL: URL) {
        self.wallpaperRootURL = wallpaperRootURL
        self.manifestURL =
            wallpaperRootURL
            .appendingPathComponent("aerials", isDirectory: true)
            .appendingPathComponent("manifest", isDirectory: true)
            .appendingPathComponent("entries.json")
        self.wallpaperStoreURL =
            wallpaperRootURL
            .appendingPathComponent("Store", isDirectory: true)
            .appendingPathComponent("Index.plist")
        self.mediaDirectoryURL =
            wallpaperRootURL
            .appendingPathComponent("aerials", isDirectory: true)
            .appendingPathComponent("videos", isDirectory: true)
        self.thumbnailDirectoryURL =
            wallpaperRootURL
            .appendingPathComponent("aerials", isDirectory: true)
            .appendingPathComponent("thumbnails", isDirectory: true)
        self.backupDirectoryURL = backupDirectoryURL
    }

    public init(
        wallpaperRootURL: URL,
        manifestURL: URL,
        wallpaperStoreURL: URL,
        mediaDirectoryURL: URL,
        thumbnailDirectoryURL: URL,
        backupDirectoryURL: URL
    ) {
        self.wallpaperRootURL = wallpaperRootURL
        self.manifestURL = manifestURL
        self.wallpaperStoreURL = wallpaperStoreURL
        self.mediaDirectoryURL = mediaDirectoryURL
        self.thumbnailDirectoryURL = thumbnailDirectoryURL
        self.backupDirectoryURL = backupDirectoryURL
    }
}

public struct NativeAerialAsset: Sendable {
    public let identifier: UUID
    public let displayName: String
    public let preparedVideoURL: URL
    public let preparedPreviewURL: URL
    public let sourceFingerprint: String?

    public init(
        identifier: UUID,
        displayName: String,
        preparedVideoURL: URL,
        preparedPreviewURL: URL,
        sourceFingerprint: String? = nil
    ) {
        self.identifier = identifier
        self.displayName = displayName
        self.preparedVideoURL = preparedVideoURL
        self.preparedPreviewURL = preparedPreviewURL
        self.sourceFingerprint = sourceFingerprint
    }
}

public struct NativeAerialInstallation: Equatable, Sendable {
    public let assetID: String
    public let installedVideoURL: URL
    public let installedPreviewURL: URL

    public init(assetID: String, installedVideoURL: URL, installedPreviewURL: URL) {
        self.assetID = assetID
        self.installedVideoURL = installedVideoURL
        self.installedPreviewURL = installedPreviewURL
    }
}

public enum NativeAerialInstallSelectionPolicy: Equatable, Sendable {
    /// Explicit user activation may replace whatever wallpaper selection is currently stored.
    case replaceCurrentSelection

    /// Automatic synchronization may update only while both primary records still contain the
    /// exact Motionpaper-generated selection for the receipt's current asset.
    case requireCurrentMotionpaperSelection
}

public struct NativeAerialUninstallResult: Equatable, Sendable {
    public let removedInstallation: Bool
    public let restoredWallpaperSelection: Bool

    public init(removedInstallation: Bool, restoredWallpaperSelection: Bool) {
        self.removedInstallation = removedInstallation
        self.restoredWallpaperSelection = restoredWallpaperSelection
    }
}

public enum NativeAerialInstallationState: String, Equatable, Sendable {
    case notInstalled
    case active
    case needsRepair
}

public struct NativeAerialInstallationStatus: Equatable, Sendable {
    public let state: NativeAerialInstallationState
    public let assetID: String?
    public let wallpaperStoreSelectsAsset: Bool
    public let sourceFingerprint: String?
    /// macOS re-extracted its Aerial catalog, dropping Motionpaper's entry (and usually its
    /// media), while everything else Motionpaper owns is intact and still selected. That
    /// exact state is safe to heal by installing again.
    public let assetDroppedByCatalogRefresh: Bool

    public init(
        state: NativeAerialInstallationState,
        assetID: String?,
        wallpaperStoreSelectsAsset: Bool,
        sourceFingerprint: String? = nil,
        assetDroppedByCatalogRefresh: Bool = false
    ) {
        self.state = state
        self.assetID = assetID
        self.wallpaperStoreSelectsAsset = wallpaperStoreSelectsAsset
        self.sourceFingerprint = sourceFingerprint
        self.assetDroppedByCatalogRefresh = assetDroppedByCatalogRefresh
    }
}

public enum NativeAerialIntegrationError: LocalizedError {
    case requiredFileMissing(URL)
    case unsafeFile(URL)
    case invalidPreparedMedia(String)
    case malformedManifest(String)
    case malformedWallpaperStore(String)
    case invalidOwnershipMetadata
    case inconsistentBackups
    case operationInProgress
    case wallpaperSelectionChanged
    case mixedWallpaperSelection(String)
    case recoveryRequired(URL)
    case unsafePathConfiguration(String)
    case ownershipCollision(String)
    case rollbackFailed(operation: String, rollback: String)

    public var errorDescription: String? {
        switch self {
        case .requiredFileMissing(let url):
            "A required native wallpaper file is missing: \(url.path)"
        case .unsafeFile(let url):
            "Motionpaper refused to modify a non-regular file: \(url.path)"
        case .invalidPreparedMedia(let reason):
            "The prepared native-wallpaper media is invalid: \(reason)"
        case .malformedManifest(let reason):
            "The native Aerial manifest is malformed: \(reason)"
        case .malformedWallpaperStore(let reason):
            "The native wallpaper store is malformed: \(reason)"
        case .invalidOwnershipMetadata:
            "Motionpaper's native-wallpaper ownership receipt is invalid. No files were changed."
        case .inconsistentBackups:
            "Motionpaper's native-wallpaper backups are incomplete. No files were changed."
        case .operationInProgress:
            "Another Motionpaper native-wallpaper operation is already in progress."
        case .wallpaperSelectionChanged:
            "The macOS wallpaper selection changed after Motionpaper activated it. Automatic sync was cancelled."
        case .mixedWallpaperSelection(let key):
            "Motionpaper found both its native wallpaper and a newer wallpaper choice inside \(key). To preserve that newer choice, select one normal macOS wallpaper on every display and Space, then retry Restore Previous Wallpaper. No files were changed."
        case .recoveryRequired(let url):
            "A previous native-wallpaper operation could not be rolled back completely. Motionpaper preserved its recovery snapshots at \(url.path) and will not make another change automatically. Keep the Native Lock Screen backup folder intact and export diagnostics before filing an issue."
        case .unsafePathConfiguration(let reason):
            "Motionpaper refused an unsafe native-wallpaper path configuration: \(reason)"
        case .ownershipCollision(let description):
            "Motionpaper found data it cannot prove it owns: \(description)"
        case .rollbackFailed(let operation, let rollback):
            "The native-wallpaper operation failed (\(operation)) and rollback also failed (\(rollback))."
        }
    }
}

/// A filesystem-only implementation of Motionpaper's opt-in native Aerial experiment.
///
/// It does not inspect the operating system, launch or stop processes, or derive live paths. The
/// caller must perform those policy checks and provide explicit paths and already-prepared media.
public final class NativeAerialIntegration {
    public static let ownerIdentifier = "io.github.fourluckynikita.motionpaper"
    public static let categoryIdentifier = "91B7AC3C-34A8-4C8C-B741-EC42B11DB381"
    public static let subcategoryIdentifier = "798E20D7-C96B-4F7B-9CFA-507FE6E07D1B"

    private static let ownershipSchemaVersion = 1
    private static let manifestBackupName = "entries.original.json"
    private static let wallpaperStoreBackupName = "Index.original.plist"
    private static let ownershipReceiptName = "ownership.json"
    private static let lifecycleLockName = ".lifecycle.lock"
    fileprivate static let transactionDirectoryName = ".transaction"
    fileprivate static let transactionPreparingPrefix = ".transaction.prepare-"
    fileprivate static let transactionReclaimPrefix = ".transaction.reclaim-"
    fileprivate static let transactionMarkerPrefix = ".transaction.marker-"
    fileprivate static let transactionRecoveryMarkerName = ".recovery-required"

    private let paths: NativeAerialIntegrationPaths
    private let fileManager: FileManager
    private let mutationHook: ((NativeAerialMutationPoint) throws -> Void)?

    public init(paths: NativeAerialIntegrationPaths, fileManager: FileManager = .default) {
        self.paths = paths
        self.fileManager = fileManager
        self.mutationHook = nil
    }

    init(
        paths: NativeAerialIntegrationPaths,
        fileManager: FileManager = .default,
        mutationHook: @escaping (NativeAerialMutationPoint) throws -> Void
    ) {
        self.paths = paths
        self.fileManager = fileManager
        self.mutationHook = mutationHook
    }

    @discardableResult
    public func install(
        _ asset: NativeAerialAsset,
        selectionPolicy: NativeAerialInstallSelectionPolicy = .replaceCurrentSelection
    ) throws -> NativeAerialInstallation {
        try validateConfiguredPaths()
        try validatePreparedMedia(asset)
        let lifecycleLock = try NativeAerialLifecycleLock(
            url: paths.backupDirectoryURL.appendingPathComponent(Self.lifecycleLockName),
            exclusive: true,
            createIfMissing: true,
            fileManager: fileManager
        )
        defer { lifecycleLock.release() }
        try NativeAerialFileTransaction.removeAbandonedSnapshot(
            at: paths.backupDirectoryURL.appendingPathComponent(Self.transactionDirectoryName),
            fileManager: fileManager
        )

        let manifestData = try readRequiredRegularFile(at: paths.manifestURL)
        var manifest = try parseManifest(manifestData)
        let storeData = try readRequiredRegularFile(at: paths.wallpaperStoreURL)
        var wallpaperStore = try parseWallpaperStore(storeData)
        let existingReceipt = try loadOwnershipReceiptIfPresent()
        if let existingReceipt,
            selectionPolicy == .requireCurrentMotionpaperSelection
        {
            let selectionIsStillOurs =
                ["AllSpacesAndDisplays", "SystemDefault"].allSatisfy { key in
                    guard let value = wallpaperStore[key] else { return false }
                    return wallpaperSelectionMatchesGeneratedShape(
                        value, assetID: existingReceipt.assetID)
                }
                && ["Displays", "Spaces"].allSatisfy { key in
                    guard let dictionary = wallpaperStore[key] as? [String: Any] else { return false }
                    return dictionary.isEmpty
                }
            guard selectionIsStillOurs else {
                throw NativeAerialIntegrationError.wallpaperSelectionChanged
            }
        }
        let backups = try backupStateForInstall(
            manifestData: manifestData,
            storeData: storeData,
            manifest: manifest,
            wallpaperStore: wallpaperStore,
            receipt: existingReceipt
        )

        let assetID = asset.identifier.uuidString.uppercased()
        let videoFilename = "\(assetID).mov"
        let previewFilename = "\(assetID).png"
        let installedVideoURL = paths.mediaDirectoryURL.appendingPathComponent(videoFilename)
        let installedPreviewURL = paths.thumbnailDirectoryURL.appendingPathComponent(previewFilename)
        try validatePreparedSourceLocations(asset)
        try validateInstallOwnership(
            manifest: manifest,
            receipt: existingReceipt,
            newAssetID: assetID,
            installedVideoURL: installedVideoURL,
            installedPreviewURL: installedPreviewURL
        )

        let videoDigest = try digest(of: asset.preparedVideoURL)
        let previewDigest = try digest(of: asset.preparedPreviewURL)
        let installationIdentifier = existingReceipt?.installationIdentifier ?? UUID().uuidString.uppercased()
        let manifestBackupDigest = existingReceipt?.manifestBackupSHA256 ?? digest(of: manifestData)
        let storeBackupDigest = existingReceipt?.wallpaperStoreBackupSHA256 ?? digest(of: storeData)
        let sameAssetRecords = (existingReceipt?.allMedia ?? []).filter { $0.assetID == assetID }
        let previousVideoDigests = Set(sameAssetRecords.flatMap(\.allowedVideoDigests))
            .subtracting([videoDigest])
            .sorted()
        let previousPreviewDigests = Set(sameAssetRecords.flatMap(\.allowedPreviewDigests))
            .subtracting([previewDigest])
            .sorted()
        var seenPendingAssetIDs = Set<String>()
        let pendingCleanup = (existingReceipt?.allMedia ?? []).filter { record in
            record.assetID != assetID && seenPendingAssetIDs.insert(record.assetID).inserted
        }
        let receipt = NativeAerialOwnershipReceipt(
            schemaVersion: Self.ownershipSchemaVersion,
            ownerIdentifier: Self.ownerIdentifier,
            installationIdentifier: installationIdentifier,
            assetID: assetID,
            videoFilename: videoFilename,
            previewFilename: previewFilename,
            videoSHA256: videoDigest,
            previewSHA256: previewDigest,
            manifestBackupSHA256: manifestBackupDigest,
            wallpaperStoreBackupSHA256: storeBackupDigest,
            sourceFingerprint: asset.sourceFingerprint,
            previousVideoSHA256: previousVideoDigests,
            previousPreviewSHA256: previousPreviewDigests,
            pendingCleanup: pendingCleanup
        )
        let finalizedReceipt = NativeAerialOwnershipReceipt(
            schemaVersion: receipt.schemaVersion,
            ownerIdentifier: receipt.ownerIdentifier,
            installationIdentifier: receipt.installationIdentifier,
            assetID: receipt.assetID,
            videoFilename: receipt.videoFilename,
            previewFilename: receipt.previewFilename,
            videoSHA256: receipt.videoSHA256,
            previewSHA256: receipt.previewSHA256,
            manifestBackupSHA256: receipt.manifestBackupSHA256,
            wallpaperStoreBackupSHA256: receipt.wallpaperStoreBackupSHA256,
            sourceFingerprint: receipt.sourceFingerprint,
            previousVideoSHA256: [],
            previousPreviewSHA256: [],
            pendingCleanup: []
        )

        try updateManifest(
            &manifest,
            asset: asset,
            assetID: assetID,
            installedVideoURL: installedVideoURL,
            installedPreviewURL: installedPreviewURL,
            receipt: receipt,
            previousReceipt: existingReceipt
        )
        try updateWallpaperStore(&wallpaperStore, assetID: assetID)

        let updatedManifestData = try serializeManifest(manifest)
        let updatedStoreData = try serializeWallpaperStore(wallpaperStore)
        let receiptData = try serializeReceipt(receipt)
        let finalizedReceiptData = try serializeReceipt(finalizedReceipt)
        let oldMediaURLs = try mediaURLs(for: pendingCleanup)

        let manifestBackupURL = paths.backupDirectoryURL.appendingPathComponent(Self.manifestBackupName)
        let storeBackupURL = paths.backupDirectoryURL.appendingPathComponent(Self.wallpaperStoreBackupName)
        let receiptURL = paths.backupDirectoryURL.appendingPathComponent(Self.ownershipReceiptName)
        var targets = [
            // Snapshot the receipt first so reverse-order rollback restores/removes this recovery
            // anchor only after every live store, backup, and media target is back in place.
            receiptURL,
            paths.manifestURL,
            paths.wallpaperStoreURL,
            installedVideoURL,
            installedPreviewURL,
            manifestBackupURL,
            storeBackupURL,
        ]
        targets.append(contentsOf: oldMediaURLs)

        let transaction = try NativeAerialFileTransaction(
            targets: targets,
            snapshotRootURL: paths.backupDirectoryURL,
            fileManager: fileManager
        )
        do {
            if backups != .complete {
                try checkpoint(.writeManifestBackup)
                try atomicallyWrite(manifestData, to: manifestBackupURL)
                try checkpoint(.writeWallpaperStoreBackup)
                try atomicallyWrite(storeData, to: storeBackupURL)
            }

            // Persist proof of ownership before the first live native-store mutation so a process
            // death leaves a state that the next launch can identify as repairable.
            try checkpoint(.writeOwnershipReceipt)
            try atomicallyWrite(receiptData, to: receiptURL)
            try checkpoint(.installVideo)
            try atomicallyCopy(asset.preparedVideoURL, to: installedVideoURL)
            try checkpoint(.installPreview)
            try atomicallyCopy(asset.preparedPreviewURL, to: installedPreviewURL)
            try checkpoint(.writeManifest)
            try atomicallyWrite(updatedManifestData, to: paths.manifestURL, preservingExistingMetadata: true)
            try checkpoint(.writeWallpaperStore)
            try atomicallyWrite(updatedStoreData, to: paths.wallpaperStoreURL, preservingExistingMetadata: true)
            for oldMediaURL in oldMediaURLs {
                try checkpoint(.removeSupersededMedia)
                try removeRegularFileIfPresent(at: oldMediaURL)
            }
            if receipt.requiresFinalization {
                try checkpoint(.finalizeOwnershipReceipt)
                try atomicallyWrite(finalizedReceiptData, to: receiptURL)
            }
            transaction.commit()
        } catch {
            try rollback(transaction, after: error)
        }

        return NativeAerialInstallation(
            assetID: assetID,
            installedVideoURL: installedVideoURL,
            installedPreviewURL: installedPreviewURL
        )
    }

    @discardableResult
    public func uninstall() throws -> NativeAerialUninstallResult {
        try validateConfiguredPaths()
        let lifecycleLock = try NativeAerialLifecycleLock(
            url: paths.backupDirectoryURL.appendingPathComponent(Self.lifecycleLockName),
            exclusive: true,
            createIfMissing: true,
            fileManager: fileManager
        )
        defer { lifecycleLock.release() }
        try NativeAerialFileTransaction.removeAbandonedSnapshot(
            at: paths.backupDirectoryURL.appendingPathComponent(Self.transactionDirectoryName),
            fileManager: fileManager
        )
        guard let receipt = try loadOwnershipReceiptIfPresent() else {
            return NativeAerialUninstallResult(removedInstallation: false, restoredWallpaperSelection: false)
        }

        let manifestData = try readRequiredRegularFile(at: paths.manifestURL)
        var manifest = try parseManifest(manifestData)
        let storeData = try readRequiredRegularFile(at: paths.wallpaperStoreURL)
        var wallpaperStore = try parseWallpaperStore(storeData)
        do {
            guard try validateBackupState(expectedBy: receipt) == .complete else {
                if try remainingBackupsMatchReceipt(receipt),
                    try uninstallLiveStateIsCleared(
                        manifest: manifest, wallpaperStore: wallpaperStore, receipt: receipt)
                {
                    try finishInterruptedUninstall()
                    return NativeAerialUninstallResult(
                        removedInstallation: true, restoredWallpaperSelection: false)
                }
                throw NativeAerialIntegrationError.inconsistentBackups
            }
        } catch NativeAerialIntegrationError.inconsistentBackups {
            if try remainingBackupsMatchReceipt(receipt),
                try uninstallLiveStateIsCleared(
                    manifest: manifest, wallpaperStore: wallpaperStore, receipt: receipt)
            {
                try finishInterruptedUninstall()
                return NativeAerialUninstallResult(
                    removedInstallation: true, restoredWallpaperSelection: false)
            }
            throw NativeAerialIntegrationError.inconsistentBackups
        }
        let backupStoreURL = paths.backupDirectoryURL.appendingPathComponent(Self.wallpaperStoreBackupName)
        let backupStoreData = try readRequiredRegularFile(at: backupStoreURL)
        let backupWallpaperStore = try parseWallpaperStore(backupStoreData)

        try validateOwnedManifestEntries(manifest: manifest, receipt: receipt)
        let ownedMedia = try ownedMediaURLs(from: receipt)
        try validateOwnedMedia(receipt)
        try validateWallpaperRestoreIsUnambiguous(
            wallpaperStore, assetIDs: receipt.ownedAssetIDs)
        removeOwnedManifestEntries(from: &manifest, receipt: receipt)
        let restoredWallpaperSelection = restoreWallpaperSelectionIfStillOwned(
            in: &wallpaperStore,
            from: backupWallpaperStore,
            assetIDs: receipt.ownedAssetIDs
        )

        let updatedManifestData = try serializeManifest(manifest)
        let updatedStoreData = try serializeWallpaperStore(wallpaperStore)
        let receiptURL = paths.backupDirectoryURL.appendingPathComponent(Self.ownershipReceiptName)
        let manifestBackupURL = paths.backupDirectoryURL.appendingPathComponent(Self.manifestBackupName)
        let targets =
            [
                receiptURL,
                paths.manifestURL,
                paths.wallpaperStoreURL,
                manifestBackupURL,
                backupStoreURL,
            ] + ownedMedia
        let transaction = try NativeAerialFileTransaction(
            targets: targets,
            snapshotRootURL: paths.backupDirectoryURL,
            fileManager: fileManager
        )
        do {
            try checkpoint(.writeManifest)
            try atomicallyWrite(updatedManifestData, to: paths.manifestURL, preservingExistingMetadata: true)
            if restoredWallpaperSelection {
                try checkpoint(.writeWallpaperStore)
                try atomicallyWrite(updatedStoreData, to: paths.wallpaperStoreURL, preservingExistingMetadata: true)
            }
            for mediaURL in ownedMedia {
                try checkpoint(.removeOwnedMedia)
                try removeRegularFileIfPresent(at: mediaURL)
            }
            try checkpoint(.removeActiveBackups)
            try removeRegularFileIfPresent(at: manifestBackupURL)
            try removeRegularFileIfPresent(at: backupStoreURL)
            // Keep the receipt until every other owned artifact is gone. A process death during
            // uninstall therefore leaves enough ownership data for the next launch to finish.
            try checkpoint(.removeOwnershipReceipt)
            try removeRegularFileIfPresent(at: receiptURL)
            transaction.commit()
        } catch {
            try rollback(transaction, after: error)
        }

        return NativeAerialUninstallResult(
            removedInstallation: true,
            restoredWallpaperSelection: restoredWallpaperSelection
        )
    }

    /// Reports whether the installed native payload is internally healthy without exposing receipt
    /// internals. A valid payload the user has deselected remains `active` with
    /// `wallpaperStoreSelectsAsset == false`; partial or damaged owned state is `needsRepair`.
    public func currentInstallation() throws -> NativeAerialInstallationStatus {
        try validateConfiguredPaths()
        let lifecycleLock = try readLifecycleLockIfPresent()
        defer { lifecycleLock?.release() }
        guard let receipt = try loadOwnershipReceiptIfPresent() else {
            return try statusWithoutReceipt()
        }

        var manifestIsOwned = false
        var manifestHasNoMotionpaperEntries = false
        if let data = try? readRequiredRegularFile(at: paths.manifestURL),
            let manifest = try? parseManifest(data)
        {
            manifestIsOwned = manifestRegistrationMatches(manifest, receipt: receipt)
            let tagged = { (entries: Any?) in
                ((entries as? [[String: Any]]) ?? []).contains { $0["source"] as? String == Self.ownerIdentifier }
            }
            manifestHasNoMotionpaperEntries = !tagged(manifest["assets"]) && !tagged(manifest["categories"])
        }

        let ownedMedia = try mediaURLs(for: [receipt.currentMedia])
        let expectedDigests = [receipt.videoSHA256, receipt.previewSHA256]
        let mediaIsOwned = zip(ownedMedia, expectedDigests).allSatisfy { url, expectedDigest in
            guard fileManager.fileExists(atPath: url.path), let actualDigest = try? digest(of: url) else {
                return false
            }
            return actualDigest == expectedDigest
        }

        var storeSelectsAsset = false
        var generatedSelectionMatches = false
        var selectionStateIsHealthy = false
        if let data = try? readRequiredRegularFile(at: paths.wallpaperStoreURL),
            let store = try? parseWallpaperStore(data)
        {
            let primaryKeys = ["AllSpacesAndDisplays", "SystemDefault"]
            let primaryReferencesOwnedAsset = primaryKeys.map { key in
                guard let value = store[key] else { return false }
                return receipt.ownedAssetIDs.contains { wallpaperTree(value, references: $0) }
            }
            storeSelectsAsset = primaryKeys.allSatisfy { key in
                guard let value = store[key] else { return false }
                return wallpaperTree(value, references: receipt.assetID)
            }
            generatedSelectionMatches =
                storeSelectsAsset
                && primaryKeys.allSatisfy { key in
                    guard let value = store[key] else { return false }
                    return wallpaperSelectionMatchesGeneratedShape(value, assetID: receipt.assetID)
                }
                && ["Displays", "Spaces"].allSatisfy { key in
                    guard let dictionary = store[key] as? [String: Any] else { return false }
                    return dictionary.isEmpty
                }
            let auxiliaryReferencesOwnedAsset = ["Displays", "Spaces"].contains { key in
                guard let value = store[key] else { return false }
                return receipt.ownedAssetIDs.contains { wallpaperTree(value, references: $0) }
            }
            let cleanlyDeselected =
                primaryReferencesOwnedAsset.allSatisfy { !$0 }
                && !auxiliaryReferencesOwnedAsset
            selectionStateIsHealthy = generatedSelectionMatches || cleanlyDeselected
        }
        let backupsAreComplete = (try? validateBackupState(expectedBy: receipt)) == .complete
        let transactionWorkspaceIsAbsent = !hasTransactionWorkspace()
        let state: NativeAerialInstallationState =
            manifestIsOwned && mediaIsOwned && selectionStateIsHealthy && backupsAreComplete
                && !receipt.requiresFinalization && transactionWorkspaceIsAbsent
            ? .active : .needsRepair
        return NativeAerialInstallationStatus(
            state: state,
            assetID: receipt.assetID,
            wallpaperStoreSelectsAsset: storeSelectsAsset,
            sourceFingerprint: receipt.sourceFingerprint,
            assetDroppedByCatalogRefresh: state == .needsRepair && manifestHasNoMotionpaperEntries
                && generatedSelectionMatches && backupsAreComplete && !receipt.requiresFinalization
                && transactionWorkspaceIsAbsent
        )
    }

    /// Checks only the native selection record. This intentionally avoids hashing large media so
    /// callers can cheaply verify the selected asset during service reload and synchronization.
    public func wallpaperStoreSelectsInstalledAsset() throws -> Bool {
        try validateConfiguredPaths()
        let lifecycleLock = try readLifecycleLockIfPresent()
        defer { lifecycleLock?.release() }
        guard let receipt = try loadOwnershipReceiptIfPresent() else { return false }
        guard !receipt.requiresFinalization, !hasTransactionWorkspace() else { return false }
        let data = try readRequiredRegularFile(at: paths.wallpaperStoreURL)
        let store = try parseWallpaperStore(data)
        return ["AllSpacesAndDisplays", "SystemDefault"].allSatisfy { key in
            guard let value = store[key] else { return false }
            return wallpaperTree(value, references: receipt.assetID)
        }
    }
}

extension NativeAerialIntegration {
    private enum BackupState: Equatable {
        case missing
        case complete
        case orphanedAndSafeToReplace
    }

    private func readLifecycleLockIfPresent() throws -> NativeAerialLifecycleLock? {
        let url = paths.backupDirectoryURL.appendingPathComponent(Self.lifecycleLockName)
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        return try NativeAerialLifecycleLock(
            url: url,
            exclusive: false,
            createIfMissing: false,
            fileManager: fileManager
        )
    }

    private func statusWithoutReceipt() throws -> NativeAerialInstallationStatus {
        let backupArtifacts =
            [
                Self.manifestBackupName,
                Self.wallpaperStoreBackupName,
            ].contains {
                fileManager.fileExists(
                    atPath: paths.backupDirectoryURL.appendingPathComponent($0).path)
            } || hasTransactionWorkspace()

        var taggedAssetID: String?
        var hasTaggedManifestState = false
        if let data = try? readRequiredRegularFile(at: paths.manifestURL),
            let manifest = try? parseManifest(data)
        {
            let assets = manifest["assets"] as? [[String: Any]] ?? []
            let categories = manifest["categories"] as? [[String: Any]] ?? []
            let taggedAssets = assets.filter { $0["source"] as? String == Self.ownerIdentifier }
            hasTaggedManifestState =
                !taggedAssets.isEmpty
                || categories.contains { $0["source"] as? String == Self.ownerIdentifier }
            if taggedAssets.count == 1 {
                taggedAssetID = taggedAssets[0]["id"] as? String
            }
        }

        var storeSelectsAsset = false
        if let taggedAssetID,
            let data = try? readRequiredRegularFile(at: paths.wallpaperStoreURL),
            let store = try? parseWallpaperStore(data)
        {
            storeSelectsAsset = ["AllSpacesAndDisplays", "SystemDefault"].allSatisfy { key in
                guard let value = store[key] else { return false }
                return wallpaperTree(value, references: taggedAssetID)
            }
        }

        return NativeAerialInstallationStatus(
            state: backupArtifacts || hasTaggedManifestState ? .needsRepair : .notInstalled,
            assetID: taggedAssetID,
            wallpaperStoreSelectsAsset: storeSelectsAsset
        )
    }

    private func hasTransactionWorkspace() -> Bool {
        guard fileManager.fileExists(atPath: paths.backupDirectoryURL.path) else { return false }
        guard
            let contents = try? fileManager.contentsOfDirectory(
                at: paths.backupDirectoryURL, includingPropertiesForKeys: nil)
        else {
            // Inability to inspect recovery state is uncertainty, never proof that no recovery
            // workspace exists. Report repair and let the next exclusive operation fail closed.
            return true
        }
        return contents.contains { url in
            url.lastPathComponent == Self.transactionDirectoryName
                || url.lastPathComponent.hasPrefix(Self.transactionPreparingPrefix)
                || url.lastPathComponent.hasPrefix(Self.transactionReclaimPrefix)
                || url.lastPathComponent.hasPrefix(Self.transactionMarkerPrefix)
        }
    }

    private func validateConfiguredPaths() throws {
        // `standardizedFileURL` canonicalizes Apple's `/private/var` spelling back through the
        // `/var` compatibility symlink. Use lexical standardization here so symlink validation
        // evaluates the paths the caller actually supplied.
        let root = paths.wallpaperRootURL.standardized
        let manifest = paths.manifestURL.standardized
        let store = paths.wallpaperStoreURL.standardized
        let media = paths.mediaDirectoryURL.standardized
        let thumbnails = paths.thumbnailDirectoryURL.standardized
        let backup = paths.backupDirectoryURL.standardized

        for url in [root, manifest, store, media, thumbnails, backup] {
            guard url.isFileURL, url.path.hasPrefix("/") else {
                throw NativeAerialIntegrationError.unsafePathConfiguration(
                    "every destination must be an absolute file URL")
            }
        }

        for (label, url) in [
            ("manifest", manifest),
            ("wallpaper store", store),
            ("video directory", media),
            ("thumbnail directory", thumbnails),
        ] {
            guard path(url, isWithin: root) else {
                throw NativeAerialIntegrationError.unsafePathConfiguration(
                    "the \(label) is outside the configured wallpaper root")
            }
            try rejectSymbolicLinks(from: root, through: url)
        }
        guard media != thumbnails, manifest != store else {
            throw NativeAerialIntegrationError.unsafePathConfiguration("configured destinations overlap")
        }
        guard !path(backup, isWithin: root), !path(root, isWithin: backup) else {
            throw NativeAerialIntegrationError.unsafePathConfiguration(
                "the backup and wallpaper roots must be disjoint")
        }

        for directory in [media, thumbnails] {
            guard !path(manifest, isWithin: directory), !path(store, isWithin: directory) else {
                throw NativeAerialIntegrationError.unsafePathConfiguration(
                    "a manifest or store file overlaps a media directory")
            }
        }
        guard !path(media, isWithin: thumbnails), !path(thumbnails, isWithin: media),
            !path(backup, isWithin: media), !path(backup, isWithin: thumbnails),
            !path(media, isWithin: backup), !path(thumbnails, isWithin: backup)
        else {
            throw NativeAerialIntegrationError.unsafePathConfiguration(
                "media, thumbnail, and backup directories must not contain one another")
        }

        var fileDestinations = [manifest, store]
        for filename in [
            Self.manifestBackupName,
            Self.wallpaperStoreBackupName,
            Self.ownershipReceiptName,
            Self.lifecycleLockName,
        ] {
            let destination = backup.appendingPathComponent(filename).standardized
            guard destination.deletingLastPathComponent() == backup else {
                throw NativeAerialIntegrationError.unsafePathConfiguration("a backup destination escapes its root")
            }
            try rejectSymbolicLinks(from: backup, through: destination)
            fileDestinations.append(destination)
        }
        guard Set(fileDestinations).count == fileDestinations.count else {
            throw NativeAerialIntegrationError.unsafePathConfiguration("configured file destinations overlap")
        }
        try rejectSymbolicLinks(
            from: backup,
            through: backup.appendingPathComponent(Self.transactionDirectoryName, isDirectory: true)
        )
    }

    private func path(_ candidate: URL, isWithin root: URL) -> Bool {
        let rootPath = root.path.hasSuffix("/") ? root.path : root.path + "/"
        return candidate.path == root.path || candidate.path.hasPrefix(rootPath)
    }

    private func rejectSymbolicLinks(from root: URL, through target: URL) throws {
        guard path(target, isWithin: root) else {
            throw NativeAerialIntegrationError.unsafePathConfiguration("a destination escapes its configured root")
        }
        var candidates = [URL]()
        var cursor = URL(fileURLWithPath: "/", isDirectory: true)
        for component in target.pathComponents.dropFirst() {
            cursor.appendPathComponent(component)
            candidates.append(cursor)
        }
        for candidate in candidates {
            guard let attributes = try? fileManager.attributesOfItem(atPath: candidate.path) else { continue }
            if attributes[.type] as? FileAttributeType == .typeSymbolicLink {
                throw NativeAerialIntegrationError.unsafePathConfiguration(
                    "a path component is a symbolic link: \(candidate.path)")
            }
        }
    }

    private func validatePreparedMedia(_ asset: NativeAerialAsset) throws {
        let name = asset.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            throw NativeAerialIntegrationError.invalidPreparedMedia("the display name is empty")
        }
        guard asset.preparedVideoURL.pathExtension.lowercased() == "mov" else {
            throw NativeAerialIntegrationError.invalidPreparedMedia("the video must be a .mov file")
        }
        guard asset.preparedPreviewURL.pathExtension.lowercased() == "png" else {
            throw NativeAerialIntegrationError.invalidPreparedMedia("the preview must be a .png file")
        }
        guard asset.preparedVideoURL.standardizedFileURL != asset.preparedPreviewURL.standardizedFileURL else {
            throw NativeAerialIntegrationError.invalidPreparedMedia("the video and preview resolve to the same file")
        }
        guard asset.sourceFingerprint.map(isSHA256) ?? true else {
            throw NativeAerialIntegrationError.invalidPreparedMedia("the source fingerprint is malformed")
        }
        try requireRegularFile(at: asset.preparedVideoURL)
        try requireRegularFile(at: asset.preparedPreviewURL)
    }

    private func validatePreparedSourceLocations(_ asset: NativeAerialAsset) throws {
        let manifest = paths.manifestURL.standardized
        let store = paths.wallpaperStoreURL.standardized
        let media = paths.mediaDirectoryURL.standardized
        let thumbnails = paths.thumbnailDirectoryURL.standardized
        let backup = paths.backupDirectoryURL.standardized
        for source in [asset.preparedVideoURL.standardized, asset.preparedPreviewURL.standardized] {
            guard source != manifest, source != store,
                !path(source, isWithin: media),
                !path(source, isWithin: thumbnails),
                !path(source, isWithin: backup)
            else {
                throw NativeAerialIntegrationError.invalidPreparedMedia(
                    "prepared media overlaps a native or Motionpaper-owned destination")
            }
        }
    }

    private func validateBackupState(expectedBy receipt: NativeAerialOwnershipReceipt? = nil) throws -> BackupState {
        let manifestBackupURL = paths.backupDirectoryURL.appendingPathComponent(Self.manifestBackupName)
        let storeBackupURL = paths.backupDirectoryURL.appendingPathComponent(Self.wallpaperStoreBackupName)
        let hasManifest = fileManager.fileExists(atPath: manifestBackupURL.path)
        let hasStore = fileManager.fileExists(atPath: storeBackupURL.path)
        guard hasManifest == hasStore else { throw NativeAerialIntegrationError.inconsistentBackups }
        guard hasManifest else { return .missing }

        let manifestData = try readRequiredRegularFile(at: manifestBackupURL)
        _ = try parseManifest(manifestData)
        let storeData = try readRequiredRegularFile(at: storeBackupURL)
        _ = try parseWallpaperStore(storeData)
        if let receipt {
            guard digest(of: manifestData) == receipt.manifestBackupSHA256,
                digest(of: storeData) == receipt.wallpaperStoreBackupSHA256
            else {
                throw NativeAerialIntegrationError.inconsistentBackups
            }
        }
        return .complete
    }

    private func backupStateForInstall(
        manifestData: Data,
        storeData: Data,
        manifest: [String: Any],
        wallpaperStore: [String: Any],
        receipt: NativeAerialOwnershipReceipt?
    ) throws -> BackupState {
        if let receipt {
            guard try validateBackupState(expectedBy: receipt) == .complete else {
                throw NativeAerialIntegrationError.inconsistentBackups
            }
            return .complete
        }

        guard !containsMotionpaperNativeState(manifest: manifest, store: wallpaperStore) else {
            throw NativeAerialIntegrationError.inconsistentBackups
        }

        let manifestBackupURL = paths.backupDirectoryURL.appendingPathComponent(Self.manifestBackupName)
        let storeBackupURL = paths.backupDirectoryURL.appendingPathComponent(Self.wallpaperStoreBackupName)
        let hasManifest = fileManager.fileExists(atPath: manifestBackupURL.path)
        let hasStore = fileManager.fileExists(atPath: storeBackupURL.path)
        guard hasManifest || hasStore else { return .missing }

        // A receipt is deliberately written only after both backups. Without that receipt, an
        // orphan can be reclaimed only when every surviving byte is an exact copy of the current
        // live baseline. Fixed filenames alone are not proof that Motionpaper owns the files.
        if hasManifest {
            guard try readRequiredRegularFile(at: manifestBackupURL) == manifestData else {
                throw NativeAerialIntegrationError.inconsistentBackups
            }
        }
        if hasStore {
            guard try readRequiredRegularFile(at: storeBackupURL) == storeData else {
                throw NativeAerialIntegrationError.inconsistentBackups
            }
        }
        return .orphanedAndSafeToReplace
    }

    private func containsMotionpaperNativeState(manifest: [String: Any], store: [String: Any]) -> Bool {
        let assets = manifest["assets"] as? [[String: Any]] ?? []
        let categories = manifest["categories"] as? [[String: Any]] ?? []
        let ownedAssetIDs = Set(
            assets.compactMap { entry -> String? in
                guard entry["source"] as? String == Self.ownerIdentifier else { return nil }
                return entry["id"] as? String
            })
        if !ownedAssetIDs.isEmpty
            || categories.contains(where: { $0["source"] as? String == Self.ownerIdentifier })
        {
            return true
        }
        return ["AllSpacesAndDisplays", "SystemDefault"].contains { key in
            guard let value = store[key] else { return false }
            return ownedAssetIDs.contains { wallpaperTree(value, references: $0) }
        }
    }

    private func remainingBackupsMatchReceipt(_ receipt: NativeAerialOwnershipReceipt) throws -> Bool {
        let backups = [
            (
                paths.backupDirectoryURL.appendingPathComponent(Self.manifestBackupName),
                receipt.manifestBackupSHA256
            ),
            (
                paths.backupDirectoryURL.appendingPathComponent(Self.wallpaperStoreBackupName),
                receipt.wallpaperStoreBackupSHA256
            ),
        ]
        for (url, expectedDigest) in backups where fileManager.fileExists(atPath: url.path) {
            guard try digest(of: url) == expectedDigest else { return false }
        }
        return true
    }

    private func uninstallLiveStateIsCleared(
        manifest: [String: Any],
        wallpaperStore: [String: Any],
        receipt: NativeAerialOwnershipReceipt
    ) throws -> Bool {
        let assets = manifest["assets"] as! [[String: Any]]
        let categories = manifest["categories"] as! [[String: Any]]
        guard
            !assets.contains(where: {
                guard let identifier = $0["id"] as? String else { return false }
                return receipt.ownedAssetIDs.contains(identifier)
            }),
            !categories.contains(where: { $0["id"] as? String == Self.categoryIdentifier }),
            !["AllSpacesAndDisplays", "SystemDefault", "Displays", "Spaces"].contains(where: { key in
                guard let value = wallpaperStore[key] else { return false }
                return receipt.ownedAssetIDs.contains { wallpaperTree(value, references: $0) }
            })
        else { return false }

        return try ownedMediaURLs(from: receipt).allSatisfy {
            !fileManager.fileExists(atPath: $0.path)
        }
    }

    private func finishInterruptedUninstall() throws {
        let manifestBackupURL = paths.backupDirectoryURL.appendingPathComponent(Self.manifestBackupName)
        let storeBackupURL = paths.backupDirectoryURL.appendingPathComponent(Self.wallpaperStoreBackupName)
        let receiptURL = paths.backupDirectoryURL.appendingPathComponent(Self.ownershipReceiptName)
        let transaction = try NativeAerialFileTransaction(
            targets: [receiptURL, manifestBackupURL, storeBackupURL],
            snapshotRootURL: paths.backupDirectoryURL,
            fileManager: fileManager
        )
        do {
            try checkpoint(.removeActiveBackups)
            try removeRegularFileIfPresent(at: manifestBackupURL)
            try removeRegularFileIfPresent(at: storeBackupURL)
            try checkpoint(.removeOwnershipReceipt)
            try removeRegularFileIfPresent(at: receiptURL)
            transaction.commit()
        } catch {
            try rollback(transaction, after: error)
        }
    }

    private func validateInstallOwnership(
        manifest: [String: Any],
        receipt: NativeAerialOwnershipReceipt?,
        newAssetID: String,
        installedVideoURL: URL,
        installedPreviewURL: URL
    ) throws {
        let assets = manifest["assets"] as! [[String: Any]]
        let categories = manifest["categories"] as! [[String: Any]]
        try rejectDuplicateIdentifiers(in: assets, kind: "asset")
        try rejectDuplicateIdentifiers(in: categories, kind: "category")

        if let existingAsset = assets.first(where: { $0["id"] as? String == newAssetID }) {
            guard let receipt, entry(existingAsset, belongsTo: receipt) else {
                throw NativeAerialIntegrationError.ownershipCollision("Aerial asset \(newAssetID)")
            }
        }
        if let existingCategory = categories.first(where: { $0["id"] as? String == Self.categoryIdentifier }) {
            guard let receipt, entry(existingCategory, belongsTo: receipt) else {
                throw NativeAerialIntegrationError.ownershipCollision("Motionpaper's reserved Aerial category")
            }
        }

        if let receipt {
            try validateOwnedManifestEntries(manifest: manifest, receipt: receipt)
            try validateOwnedMedia(receipt)
        }

        try validateDestination(installedVideoURL, ownedBy: receipt)
        try validateDestination(installedPreviewURL, ownedBy: receipt)
    }

    private func validateDestination(_ url: URL, ownedBy receipt: NativeAerialOwnershipReceipt?) throws {
        guard fileManager.fileExists(atPath: url.path) else { return }
        guard let receipt else {
            throw NativeAerialIntegrationError.ownershipCollision(url.path)
        }
        let ownedURLs = try ownedMediaURLs(from: receipt).map(\.standardizedFileURL)
        guard ownedURLs.contains(url.standardizedFileURL) else {
            throw NativeAerialIntegrationError.ownershipCollision(url.path)
        }
    }

    private func validateOwnedMedia(_ receipt: NativeAerialOwnershipReceipt) throws {
        for record in receipt.allMedia {
            let urls = try mediaURLs(for: [record])
            let allowedDigests = [record.allowedVideoDigests, record.allowedPreviewDigests]
            for (url, accepted) in zip(urls, allowedDigests) where fileManager.fileExists(atPath: url.path) {
                guard accepted.contains(try digest(of: url)) else {
                    throw NativeAerialIntegrationError.ownershipCollision("modified media at \(url.path)")
                }
            }
        }
    }

    private func validateOwnedManifestEntries(
        manifest: [String: Any], receipt: NativeAerialOwnershipReceipt
    ) throws {
        let assets = manifest["assets"] as! [[String: Any]]
        let categories = manifest["categories"] as! [[String: Any]]
        try rejectDuplicateIdentifiers(in: assets, kind: "asset")
        try rejectDuplicateIdentifiers(in: categories, kind: "category")

        for assetID in receipt.ownedAssetIDs {
            if let asset = assets.first(where: { $0["id"] as? String == assetID }),
                !entry(asset, belongsTo: receipt)
            {
                throw NativeAerialIntegrationError.ownershipCollision("Aerial asset \(assetID)")
            }
        }
        if let category = categories.first(where: { $0["id"] as? String == Self.categoryIdentifier }) {
            guard entry(category, belongsTo: receipt),
                let subcategories = category["subcategories"] as? [[String: Any]]
            else {
                throw NativeAerialIntegrationError.ownershipCollision(
                    "Motionpaper's reserved Aerial category")
            }
            try rejectDuplicateIdentifiers(in: subcategories, kind: "subcategory")
            guard
                subcategories.allSatisfy({ subcategory in
                    subcategory["id"] as? String == Self.subcategoryIdentifier
                        && entry(subcategory, belongsTo: receipt)
                })
            else {
                throw NativeAerialIntegrationError.ownershipCollision(
                    "nested data in Motionpaper's reserved Aerial category")
            }
        }
    }

    private func rejectDuplicateIdentifiers(in dictionaries: [[String: Any]], kind: String) throws {
        var identifiers = Set<String>()
        for dictionary in dictionaries {
            guard let identifier = dictionary["id"] as? String else { continue }
            guard identifiers.insert(identifier).inserted else {
                throw NativeAerialIntegrationError.malformedManifest("duplicate \(kind) id \(identifier)")
            }
        }
    }

    private func entry(_ dictionary: [String: Any], belongsTo receipt: NativeAerialOwnershipReceipt) -> Bool {
        dictionary["source"] as? String == Self.ownerIdentifier
            && dictionary["motionpaperInstallationID"] as? String == receipt.installationIdentifier
    }

    private func manifestRegistrationMatches(
        _ manifest: [String: Any], receipt: NativeAerialOwnershipReceipt
    ) -> Bool {
        guard let assets = manifest["assets"] as? [[String: Any]],
            let categories = manifest["categories"] as? [[String: Any]],
            identifiersAreUnique(in: assets),
            identifiersAreUnique(in: categories),
            let asset = assets.first(where: { $0["id"] as? String == receipt.assetID }),
            entry(asset, belongsTo: receipt),
            asset["categories"] as? [String] == [Self.categoryIdentifier],
            asset["subcategories"] as? [String] == [Self.subcategoryIdentifier],
            asset["previewImage"] as? String
                == paths.thumbnailDirectoryURL.appendingPathComponent(receipt.previewFilename)
                .absoluteURL.absoluteString,
            asset["url-4K-SDR-240FPS"] as? String
                == paths.mediaDirectoryURL.appendingPathComponent(receipt.videoFilename)
                .absoluteURL.absoluteString,
            let category = categories.first(where: { $0["id"] as? String == Self.categoryIdentifier }),
            entry(category, belongsTo: receipt),
            category["representativeAssetID"] as? String == receipt.assetID,
            category["previewImage"] as? String
                == paths.thumbnailDirectoryURL.appendingPathComponent(receipt.previewFilename)
                .absoluteURL.absoluteString,
            let subcategories = category["subcategories"] as? [[String: Any]],
            subcategories.count == 1,
            identifiersAreUnique(in: subcategories),
            let subcategory = subcategories.first(where: {
                $0["id"] as? String == Self.subcategoryIdentifier
            }),
            entry(subcategory, belongsTo: receipt),
            subcategory["representativeAssetID"] as? String == receipt.assetID,
            subcategory["previewImage"] as? String
                == paths.thumbnailDirectoryURL.appendingPathComponent(receipt.previewFilename)
                .absoluteURL.absoluteString
        else { return false }
        return true
    }

    private func identifiersAreUnique(in dictionaries: [[String: Any]]) -> Bool {
        let identifiers = dictionaries.compactMap { $0["id"] as? String }
        return Set(identifiers).count == identifiers.count
    }
}

extension NativeAerialIntegration {
    private func parseManifest(_ data: Data) throws -> [String: Any] {
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw NativeAerialIntegrationError.malformedManifest(error.localizedDescription)
        }
        guard let root = object as? [String: Any] else {
            throw NativeAerialIntegrationError.malformedManifest("the root value is not an object")
        }
        guard let version = root["version"] as? NSNumber,
            CFGetTypeID(version) != CFBooleanGetTypeID(),
            version.doubleValue == 1
        else {
            throw NativeAerialIntegrationError.malformedManifest("version is missing or is not the supported value 1")
        }
        guard let assets = root["assets"] as? [Any], assets.allSatisfy({ $0 is [String: Any] }) else {
            throw NativeAerialIntegrationError.malformedManifest("assets is not an array of objects")
        }
        guard let categories = root["categories"] as? [Any], categories.allSatisfy({ $0 is [String: Any] }) else {
            throw NativeAerialIntegrationError.malformedManifest("categories is not an array of objects")
        }
        for category in categories.compactMap({ $0 as? [String: Any] }) {
            if let subcategories = category["subcategories"],
                !(subcategories is [Any])
                    || !(subcategories as! [Any]).allSatisfy({ $0 is [String: Any] })
            {
                throw NativeAerialIntegrationError.malformedManifest(
                    "a category's subcategories value is not an array of objects")
            }
        }
        return root
    }

    private func parseWallpaperStore(_ data: Data) throws -> [String: Any] {
        let object: Any
        do {
            object = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        } catch {
            throw NativeAerialIntegrationError.malformedWallpaperStore(error.localizedDescription)
        }
        guard let root = object as? [String: Any] else {
            throw NativeAerialIntegrationError.malformedWallpaperStore("the root value is not a dictionary")
        }
        for key in ["AllSpacesAndDisplays", "SystemDefault", "Displays", "Spaces"] {
            guard root[key] is [String: Any] else {
                throw NativeAerialIntegrationError.malformedWallpaperStore("\(key) is missing or is not a dictionary")
            }
        }
        return root
    }

    private func serializeManifest(_ manifest: [String: Any]) throws -> Data {
        do {
            return try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
        } catch {
            throw NativeAerialIntegrationError.malformedManifest(error.localizedDescription)
        }
    }

    private func serializeWallpaperStore(_ store: [String: Any]) throws -> Data {
        do {
            return try PropertyListSerialization.data(fromPropertyList: store, format: .binary, options: 0)
        } catch {
            throw NativeAerialIntegrationError.malformedWallpaperStore(error.localizedDescription)
        }
    }

    private func updateManifest(
        _ manifest: inout [String: Any],
        asset: NativeAerialAsset,
        assetID: String,
        installedVideoURL: URL,
        installedPreviewURL: URL,
        receipt: NativeAerialOwnershipReceipt,
        previousReceipt: NativeAerialOwnershipReceipt?
    ) throws {
        var assets = manifest["assets"] as! [[String: Any]]
        let previousAssetIDs = previousReceipt?.ownedAssetIDs ?? []
        let oldIndex = assets.firstIndex { dictionary in
            guard let identifier = dictionary["id"] as? String else { return false }
            return previousAssetIDs.contains(identifier)
        }
        assets.removeAll { dictionary in
            guard let identifier = dictionary["id"] as? String else { return false }
            return identifier != assetID && previousAssetIDs.contains(identifier)
        }
        let existingIndex = assets.firstIndex { $0["id"] as? String == assetID }
        var entry = existingIndex.map { assets[$0] } ?? [:]
        entry["accessibilityLabel"] = asset.displayName
        entry["categories"] = [Self.categoryIdentifier]
        entry["id"] = assetID
        entry["includeInShuffle"] = true
        entry["localizedNameKey"] = asset.displayName
        entry["motionpaperInstallationID"] = receipt.installationIdentifier
        entry["pointsOfInterest"] = [String: String]()
        entry["preferredOrder"] = 999
        entry["previewImage"] = installedPreviewURL.absoluteURL.absoluteString
        entry["shotID"] = "MOTIONPAPER_\(assetID.replacingOccurrences(of: "-", with: "").prefix(12))"
        entry["showInTopLevel"] = true
        entry["source"] = Self.ownerIdentifier
        entry["subcategories"] = [Self.subcategoryIdentifier]
        entry["url-4K-SDR-240FPS"] = installedVideoURL.absoluteURL.absoluteString
        if let existingIndex {
            assets[existingIndex] = entry
        } else if let oldIndex, oldIndex <= assets.endIndex {
            assets.insert(entry, at: min(oldIndex, assets.endIndex))
        } else {
            assets.append(entry)
        }
        manifest["assets"] = assets

        var categories = manifest["categories"] as! [[String: Any]]
        let categoryIndex = categories.firstIndex { $0["id"] as? String == Self.categoryIdentifier }
        var category = categoryIndex.map { categories[$0] } ?? [:]
        category["id"] = Self.categoryIdentifier
        category["localizedDescriptionKey"] = "Motionpaper video wallpapers"
        category["localizedNameKey"] = "Motionpaper"
        category["motionpaperInstallationID"] = receipt.installationIdentifier
        category["preferredOrder"] = 999
        category["previewImage"] = installedPreviewURL.absoluteURL.absoluteString
        category["representativeAssetID"] = assetID
        category["source"] = Self.ownerIdentifier

        var subcategories = (category["subcategories"] as? [[String: Any]]) ?? []
        let subcategoryIndex = subcategories.firstIndex { $0["id"] as? String == Self.subcategoryIdentifier }
        var subcategory = subcategoryIndex.map { subcategories[$0] } ?? [:]
        subcategory["id"] = Self.subcategoryIdentifier
        subcategory["localizedDescriptionKey"] = "Motionpaper video wallpapers"
        subcategory["localizedNameKey"] = "Motionpaper"
        subcategory["motionpaperInstallationID"] = receipt.installationIdentifier
        subcategory["preferredOrder"] = 999
        subcategory["previewImage"] = installedPreviewURL.absoluteURL.absoluteString
        subcategory["representativeAssetID"] = assetID
        subcategory["source"] = Self.ownerIdentifier
        if let subcategoryIndex {
            subcategories[subcategoryIndex] = subcategory
        } else {
            subcategories.append(subcategory)
        }
        category["subcategories"] = subcategories
        if let categoryIndex {
            categories[categoryIndex] = category
        } else {
            categories.append(category)
        }
        manifest["categories"] = categories
    }

    private func removeOwnedManifestEntries(
        from manifest: inout [String: Any], receipt: NativeAerialOwnershipReceipt
    ) {
        var assets = manifest["assets"] as! [[String: Any]]
        assets.removeAll {
            guard let identifier = $0["id"] as? String else { return false }
            return receipt.ownedAssetIDs.contains(identifier) && entry($0, belongsTo: receipt)
        }
        manifest["assets"] = assets

        var categories = manifest["categories"] as! [[String: Any]]
        categories.removeAll {
            $0["id"] as? String == Self.categoryIdentifier && entry($0, belongsTo: receipt)
        }
        manifest["categories"] = categories
    }
}

extension NativeAerialIntegration {
    private func updateWallpaperStore(_ store: inout [String: Any], assetID: String) throws {
        let encodedOptions: Data
        if let existingOptions = firstEncodedOptionValues(in: store) {
            encodedOptions = existingOptions
        } else {
            encodedOptions = try makeBinaryPlist([
                "values": [
                    "placement": [
                        "picker": [
                            "_0": ["id": "FillScreen"]
                        ]
                    ]
                ]
            ])
        }
        let configuration = try makeBinaryPlist(["assetID": assetID])
        let linkedChoice: [String: Any] = [
            "Type": "linked",
            "Linked": [
                "Content": [
                    "Choices": [
                        [
                            "Provider": "com.apple.wallpaper.choice.aerials",
                            "Files": [Any](),
                            "Configuration": configuration,
                        ]
                    ],
                    "EncodedOptionValues": encodedOptions,
                    "Shuffle": "$null",
                ],
                "LastSet": Date(),
                "LastUse": Date(),
            ],
        ]
        store["AllSpacesAndDisplays"] = linkedChoice
        store["SystemDefault"] = linkedChoice
        store["Displays"] = [String: Any]()
        store["Spaces"] = [String: Any]()
    }

    private func restoreWallpaperSelectionIfStillOwned(
        in store: inout [String: Any], from backupStore: [String: Any], assetIDs: Set<String>
    ) -> Bool {
        let primaryKeys = ["AllSpacesAndDisplays", "SystemDefault"]
        let ownedPrimaryKeys = primaryKeys.filter { key in
            guard let value = store[key] else { return false }
            return assetIDs.contains { wallpaperTree(value, references: $0) }
        }
        let auxiliaryKeys = ["Displays", "Spaces"]
        let referencedAuxiliaryKeys = auxiliaryKeys.filter { key in
            guard let value = store[key] else { return false }
            return assetIDs.contains { wallpaperTree(value, references: $0) }
        }
        let auxiliaryMapsStillOwned = auxiliaryKeys.allSatisfy { key in
            guard let dictionary = store[key] as? [String: Any] else { return false }
            return dictionary.isEmpty || referencedAuxiliaryKeys.contains(key)
        }
        let restoreAllAuxiliaryKeys =
            ownedPrimaryKeys.count == primaryKeys.count
            && auxiliaryMapsStillOwned
        guard !ownedPrimaryKeys.isEmpty || !referencedAuxiliaryKeys.isEmpty else { return false }

        for key in ownedPrimaryKeys {
            store[key] = backupStore[key]
        }
        if restoreAllAuxiliaryKeys {
            for key in auxiliaryKeys {
                store[key] = backupStore[key]
            }
        } else {
            for key in referencedAuxiliaryKeys {
                store[key] = backupStore[key]
            }
        }
        return true
    }

    /// Restore replaces complete top-level wallpaper nodes because Apple's private schema does not
    /// expose a stable per-display merge contract. If macOS has placed an owned choice and a newer
    /// foreign choice in the same node, fail closed instead of erasing either one.
    private func validateWallpaperRestoreIsUnambiguous(
        _ store: [String: Any], assetIDs: Set<String>
    ) throws {
        for key in ["AllSpacesAndDisplays", "SystemDefault", "Displays", "Spaces"] {
            guard let value = store[key],
                assetIDs.contains(where: { wallpaperTree(value, references: $0) })
            else { continue }
            let containsUnownedStructure: Bool
            if ["Displays", "Spaces"].contains(key) {
                containsUnownedStructure = auxiliaryWallpaperMapContainsUnownedEntry(
                    value, assetIDs: assetIDs)
            } else {
                containsUnownedStructure = !wallpaperSelectionNodeIsWhollyOwned(
                    value, assetIDs: assetIDs)
            }
            guard !containsUnownedStructure,
                !wallpaperTreeContainsForeignChoice(value, assetIDs: assetIDs)
            else {
                throw NativeAerialIntegrationError.mixedWallpaperSelection(key)
            }
        }
    }

    /// Every immediate child of `Displays` and `Spaces` is a complete selection record. Treat an
    /// opaque/provider-less sibling as user or future-macOS data rather than assuming it is safe to
    /// erase when the containing top-level node is restored wholesale.
    private func auxiliaryWallpaperMapContainsUnownedEntry(
        _ value: Any, assetIDs: Set<String>
    ) -> Bool {
        guard let selections = value as? [String: Any] else { return true }
        return selections.values.contains { selection in
            !wallpaperSelectionNodeIsWhollyOwned(selection, assetIDs: assetIDs)
        }
    }

    /// Recognizes only the exact linked record Motionpaper emits and a narrow migration wrapper
    /// made entirely of those records. Any extra provider-less branch is future or user data that
    /// restore must not erase merely because a sibling references Motionpaper.
    private func wallpaperSelectionNodeIsWhollyOwned(
        _ value: Any, assetIDs: Set<String>
    ) -> Bool {
        if assetIDs.contains(where: { wallpaperSelectionMatchesGeneratedShape(value, assetID: $0) }) {
            return true
        }
        guard let dictionary = value as? [String: Any],
            Set(dictionary.keys) == Set(["Type", "Desktop", "Idle"]),
            dictionary["Type"] as? String == "individual",
            let desktop = dictionary["Desktop"] as? [String: Any],
            let idle = dictionary["Idle"] as? [String: Any],
            !desktop.isEmpty,
            !idle.isEmpty
        else { return false }
        return [desktop, idle].allSatisfy { section in
            section.values.allSatisfy {
                wallpaperSelectionNodeIsWhollyOwned($0, assetIDs: assetIDs)
            }
        }
    }

    private func wallpaperTreeContainsForeignChoice(
        _ value: Any, assetIDs: Set<String>
    ) -> Bool {
        if let dictionary = value as? [String: Any] {
            if dictionary["Provider"] != nil {
                return !wallpaperChoiceIsOwned(dictionary, assetIDs: assetIDs)
            }
            return dictionary.values.contains {
                wallpaperTreeContainsForeignChoice($0, assetIDs: assetIDs)
            }
        }
        if let array = value as? [Any] {
            return array.contains { wallpaperTreeContainsForeignChoice($0, assetIDs: assetIDs) }
        }
        return false
    }

    private func wallpaperChoiceIsOwned(
        _ choice: [String: Any], assetIDs: Set<String>
    ) -> Bool {
        guard choice["Provider"] as? String == "com.apple.wallpaper.choice.aerials",
            let configuration = choice["Configuration"] as? Data,
            let decoded = try? PropertyListSerialization.propertyList(
                from: configuration, options: [], format: nil) as? [String: Any],
            let assetID = decoded["assetID"] as? String
        else { return false }
        return assetIDs.contains(assetID)
    }

    private func wallpaperSelectionMatchesGeneratedShape(_ value: Any, assetID: String) -> Bool {
        guard let dictionary = value as? [String: Any],
            Set(dictionary.keys) == Set(["Type", "Linked"]),
            dictionary["Type"] as? String == "linked",
            let linked = dictionary["Linked"] as? [String: Any],
            Set(linked.keys) == Set(["Content", "LastSet", "LastUse"]),
            linked["LastSet"] is Date,
            linked["LastUse"] is Date,
            let content = linked["Content"] as? [String: Any],
            Set(content.keys) == Set(["Choices", "EncodedOptionValues", "Shuffle"]),
            content["EncodedOptionValues"] is Data,
            content["Shuffle"] as? String == "$null",
            let choices = content["Choices"] as? [[String: Any]],
            choices.count == 1,
            let choice = choices.first,
            Set(choice.keys) == Set(["Provider", "Files", "Configuration"]),
            choice["Provider"] as? String == "com.apple.wallpaper.choice.aerials",
            let files = choice["Files"] as? [Any], files.isEmpty,
            let configuration = choice["Configuration"] as? Data,
            let decoded = try? PropertyListSerialization.propertyList(
                from: configuration, options: [], format: nil) as? [String: Any],
            decoded.count == 1,
            decoded["assetID"] as? String == assetID
        else { return false }
        return true
    }

    private func wallpaperValue(_ value: Any, references assetID: String) -> Bool {
        guard let dictionary = value as? [String: Any], dictionary["Type"] as? String == "linked",
            let linked = dictionary["Linked"] as? [String: Any],
            let content = linked["Content"] as? [String: Any],
            let choices = content["Choices"] as? [[String: Any]]
        else { return false }

        return choices.contains { choice in
            guard choice["Provider"] as? String == "com.apple.wallpaper.choice.aerials",
                let configuration = choice["Configuration"] as? Data,
                let decoded = try? PropertyListSerialization.propertyList(
                    from: configuration, options: [], format: nil) as? [String: Any]
            else { return false }
            return decoded["assetID"] as? String == assetID
        }
    }

    private func wallpaperTree(_ value: Any, references assetID: String) -> Bool {
        if wallpaperValue(value, references: assetID) { return true }
        if let dictionary = value as? [String: Any] {
            return dictionary.values.contains { wallpaperTree($0, references: assetID) }
        }
        if let array = value as? [Any] {
            return array.contains { wallpaperTree($0, references: assetID) }
        }
        return false
    }

    private func firstEncodedOptionValues(in value: Any) -> Data? {
        if let dictionary = value as? [String: Any] {
            if let data = dictionary["EncodedOptionValues"] as? Data { return data }
            for key in dictionary.keys.sorted() {
                if let result = firstEncodedOptionValues(in: dictionary[key] as Any) { return result }
            }
        } else if let array = value as? [Any] {
            for child in array {
                if let result = firstEncodedOptionValues(in: child) { return result }
            }
        }
        return nil
    }

    private func makeBinaryPlist(_ value: Any) throws -> Data {
        do {
            return try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
        } catch {
            throw NativeAerialIntegrationError.malformedWallpaperStore(error.localizedDescription)
        }
    }
}

extension NativeAerialIntegration {
    private func loadOwnershipReceiptIfPresent() throws -> NativeAerialOwnershipReceipt? {
        let url = paths.backupDirectoryURL.appendingPathComponent(Self.ownershipReceiptName)
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        let data = try readRequiredRegularFile(at: url)
        let receipt: NativeAerialOwnershipReceipt
        do {
            receipt = try JSONDecoder().decode(NativeAerialOwnershipReceipt.self, from: data)
        } catch {
            throw NativeAerialIntegrationError.invalidOwnershipMetadata
        }
        guard receipt.schemaVersion == Self.ownershipSchemaVersion,
            receipt.ownerIdentifier == Self.ownerIdentifier,
            UUID(uuidString: receipt.installationIdentifier) != nil,
            isSHA256(receipt.manifestBackupSHA256),
            isSHA256(receipt.wallpaperStoreBackupSHA256),
            receipt.sourceFingerprint.map(isSHA256) ?? true,
            receipt.allMedia.allSatisfy({ isValid($0) }),
            Set(receipt.allMedia.map(\.assetID)).count == receipt.allMedia.count,
            Set(receipt.allMedia.flatMap { [$0.videoFilename, $0.previewFilename] }).count
                == receipt.allMedia.count * 2
        else {
            throw NativeAerialIntegrationError.invalidOwnershipMetadata
        }
        return receipt
    }

    private func serializeReceipt(_ receipt: NativeAerialOwnershipReceipt) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(receipt)
    }

    private func ownedMediaURLs(from receipt: NativeAerialOwnershipReceipt?) throws -> [URL] {
        guard let receipt else { return [] }
        return try mediaURLs(for: receipt.allMedia)
    }

    private func mediaURLs(for records: [NativeAerialOwnedMediaRecord]) throws -> [URL] {
        try records.flatMap { record -> [URL] in
            guard isValid(record) else { throw NativeAerialIntegrationError.invalidOwnershipMetadata }
            return [
                paths.mediaDirectoryURL.appendingPathComponent(record.videoFilename),
                paths.thumbnailDirectoryURL.appendingPathComponent(record.previewFilename),
            ]
        }
    }

    private func isValid(_ record: NativeAerialOwnedMediaRecord) -> Bool {
        UUID(uuidString: record.assetID) != nil
            && record.videoFilename == "\(record.assetID).mov"
            && record.previewFilename == "\(record.assetID).png"
            && URL(fileURLWithPath: record.videoFilename).lastPathComponent == record.videoFilename
            && URL(fileURLWithPath: record.previewFilename).lastPathComponent == record.previewFilename
            && !record.videoFilename.hasPrefix(".")
            && !record.previewFilename.hasPrefix(".")
            && isSHA256(record.videoSHA256)
            && isSHA256(record.previewSHA256)
            && record.previousVideoSHA256.allSatisfy(isSHA256)
            && record.previousPreviewSHA256.allSatisfy(isSHA256)
    }

    private func isSHA256(_ value: String) -> Bool {
        value.count == 64 && value.allSatisfy { $0.isHexDigit }
    }

    private func digest(of url: URL) throws -> String {
        guard try fileType(at: url) == .typeRegular else {
            throw NativeAerialIntegrationError.unsafeFile(url)
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let data = try handle.read(upToCount: 1_048_576), !data.isEmpty {
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func digest(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

extension NativeAerialIntegration {
    private func requireRegularFile(at url: URL) throws {
        guard fileManager.fileExists(atPath: url.path) else {
            throw NativeAerialIntegrationError.requiredFileMissing(url)
        }
        guard try fileType(at: url) == .typeRegular else {
            throw NativeAerialIntegrationError.unsafeFile(url)
        }
    }

    private func readRequiredRegularFile(at url: URL) throws -> Data {
        try requireRegularFile(at: url)
        return try Data(contentsOf: url)
    }

    private func fileType(at url: URL) throws -> FileAttributeType? {
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        let attributes = try fileManager.attributesOfItem(atPath: url.path)
        return attributes[.type] as? FileAttributeType
    }

    private func atomicallyCopy(_ source: URL, to destination: URL) throws {
        guard try fileType(at: source) == .typeRegular else {
            throw NativeAerialIntegrationError.unsafeFile(source)
        }
        try fileManager.createDirectory(
            at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let candidate = transactionStagingURL()
        defer { try? fileManager.removeItem(at: candidate) }
        try fileManager.copyItem(at: source, to: candidate)
        try atomicallyInstall(candidate, at: destination, preservingExistingMetadata: false)
    }

    private func atomicallyWrite(
        _ data: Data, to destination: URL, preservingExistingMetadata: Bool = false
    ) throws {
        try fileManager.createDirectory(
            at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let candidate = transactionStagingURL()
        defer { try? fileManager.removeItem(at: candidate) }
        try data.write(to: candidate)
        try atomicallyInstall(candidate, at: destination, preservingExistingMetadata: preservingExistingMetadata)
    }

    private func transactionStagingURL() -> URL {
        paths.backupDirectoryURL
            .appendingPathComponent(Self.transactionDirectoryName, isDirectory: true)
            .appendingPathComponent(UUID().uuidString)
    }

    private func atomicallyInstall(
        _ candidate: URL, at destination: URL, preservingExistingMetadata: Bool
    ) throws {
        if fileManager.fileExists(atPath: destination.path) {
            guard try fileType(at: destination) == .typeRegular else {
                throw NativeAerialIntegrationError.unsafeFile(destination)
            }
            _ = try fileManager.replaceItemAt(
                destination,
                withItemAt: candidate,
                backupItemName: nil,
                options: preservingExistingMetadata ? [] : [.usingNewMetadataOnly]
            )
        } else {
            try fileManager.moveItem(at: candidate, to: destination)
        }
    }

    private func removeRegularFileIfPresent(at url: URL) throws {
        guard fileManager.fileExists(atPath: url.path) else { return }
        guard try fileType(at: url) == .typeRegular else {
            throw NativeAerialIntegrationError.unsafeFile(url)
        }
        try fileManager.removeItem(at: url)
    }

    private func checkpoint(_ point: NativeAerialMutationPoint) throws {
        try mutationHook?(point)
    }

    private func rollback(_ transaction: NativeAerialFileTransaction, after error: Error) throws -> Never {
        do {
            try transaction.rollback()
        } catch let rollbackError {
            throw NativeAerialIntegrationError.rollbackFailed(
                operation: String(describing: error), rollback: String(describing: rollbackError))
        }
        throw error
    }
}

private struct NativeAerialOwnershipReceipt: Codable {
    let schemaVersion: Int
    let ownerIdentifier: String
    let installationIdentifier: String
    let assetID: String
    let videoFilename: String
    let previewFilename: String
    let videoSHA256: String
    let previewSHA256: String
    let manifestBackupSHA256: String
    let wallpaperStoreBackupSHA256: String
    let sourceFingerprint: String?
    let previousVideoSHA256: [String]
    let previousPreviewSHA256: [String]
    let pendingCleanup: [NativeAerialOwnedMediaRecord]

    init(
        schemaVersion: Int,
        ownerIdentifier: String,
        installationIdentifier: String,
        assetID: String,
        videoFilename: String,
        previewFilename: String,
        videoSHA256: String,
        previewSHA256: String,
        manifestBackupSHA256: String,
        wallpaperStoreBackupSHA256: String,
        sourceFingerprint: String?,
        previousVideoSHA256: [String],
        previousPreviewSHA256: [String],
        pendingCleanup: [NativeAerialOwnedMediaRecord]
    ) {
        self.schemaVersion = schemaVersion
        self.ownerIdentifier = ownerIdentifier
        self.installationIdentifier = installationIdentifier
        self.assetID = assetID
        self.videoFilename = videoFilename
        self.previewFilename = previewFilename
        self.videoSHA256 = videoSHA256
        self.previewSHA256 = previewSHA256
        self.manifestBackupSHA256 = manifestBackupSHA256
        self.wallpaperStoreBackupSHA256 = wallpaperStoreBackupSHA256
        self.sourceFingerprint = sourceFingerprint
        self.previousVideoSHA256 = previousVideoSHA256
        self.previousPreviewSHA256 = previousPreviewSHA256
        self.pendingCleanup = pendingCleanup
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        self.ownerIdentifier = try container.decode(String.self, forKey: .ownerIdentifier)
        self.installationIdentifier = try container.decode(String.self, forKey: .installationIdentifier)
        self.assetID = try container.decode(String.self, forKey: .assetID)
        self.videoFilename = try container.decode(String.self, forKey: .videoFilename)
        self.previewFilename = try container.decode(String.self, forKey: .previewFilename)
        self.videoSHA256 = try container.decode(String.self, forKey: .videoSHA256)
        self.previewSHA256 = try container.decode(String.self, forKey: .previewSHA256)
        self.manifestBackupSHA256 = try container.decode(String.self, forKey: .manifestBackupSHA256)
        self.wallpaperStoreBackupSHA256 = try container.decode(
            String.self, forKey: .wallpaperStoreBackupSHA256)
        self.sourceFingerprint = try container.decodeIfPresent(String.self, forKey: .sourceFingerprint)
        self.previousVideoSHA256 =
            try container.decodeIfPresent([String].self, forKey: .previousVideoSHA256) ?? []
        self.previousPreviewSHA256 =
            try container.decodeIfPresent([String].self, forKey: .previousPreviewSHA256) ?? []
        self.pendingCleanup =
            try container.decodeIfPresent(
                [NativeAerialOwnedMediaRecord].self, forKey: .pendingCleanup) ?? []
    }

    var currentMedia: NativeAerialOwnedMediaRecord {
        NativeAerialOwnedMediaRecord(
            assetID: assetID,
            videoFilename: videoFilename,
            previewFilename: previewFilename,
            videoSHA256: videoSHA256,
            previewSHA256: previewSHA256,
            previousVideoSHA256: previousVideoSHA256,
            previousPreviewSHA256: previousPreviewSHA256
        )
    }

    var allMedia: [NativeAerialOwnedMediaRecord] {
        [currentMedia] + pendingCleanup
    }

    var ownedAssetIDs: Set<String> {
        Set(allMedia.map(\.assetID))
    }

    var requiresFinalization: Bool {
        !pendingCleanup.isEmpty || !previousVideoSHA256.isEmpty || !previousPreviewSHA256.isEmpty
    }
}

private struct NativeAerialOwnedMediaRecord: Codable, Hashable {
    let assetID: String
    let videoFilename: String
    let previewFilename: String
    let videoSHA256: String
    let previewSHA256: String
    let previousVideoSHA256: [String]
    let previousPreviewSHA256: [String]

    init(
        assetID: String,
        videoFilename: String,
        previewFilename: String,
        videoSHA256: String,
        previewSHA256: String,
        previousVideoSHA256: [String],
        previousPreviewSHA256: [String]
    ) {
        self.assetID = assetID
        self.videoFilename = videoFilename
        self.previewFilename = previewFilename
        self.videoSHA256 = videoSHA256
        self.previewSHA256 = previewSHA256
        self.previousVideoSHA256 = previousVideoSHA256
        self.previousPreviewSHA256 = previousPreviewSHA256
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.assetID = try container.decode(String.self, forKey: .assetID)
        self.videoFilename = try container.decode(String.self, forKey: .videoFilename)
        self.previewFilename = try container.decode(String.self, forKey: .previewFilename)
        self.videoSHA256 = try container.decode(String.self, forKey: .videoSHA256)
        self.previewSHA256 = try container.decode(String.self, forKey: .previewSHA256)
        self.previousVideoSHA256 =
            try container.decodeIfPresent([String].self, forKey: .previousVideoSHA256) ?? []
        self.previousPreviewSHA256 =
            try container.decodeIfPresent([String].self, forKey: .previousPreviewSHA256) ?? []
    }

    var allowedVideoDigests: Set<String> {
        Set([videoSHA256] + previousVideoSHA256)
    }

    var allowedPreviewDigests: Set<String> {
        Set([previewSHA256] + previousPreviewSHA256)
    }
}

enum NativeAerialMutationPoint: Equatable {
    case writeManifestBackup
    case writeWallpaperStoreBackup
    case installVideo
    case installPreview
    case writeManifest
    case writeWallpaperStore
    case writeOwnershipReceipt
    case removeSupersededMedia
    case finalizeOwnershipReceipt
    case removeOwnedMedia
    case removeOwnershipReceipt
    case removeActiveBackups
}

private final class NativeAerialLifecycleLock {
    private var descriptor: Int32

    init(
        url: URL,
        exclusive: Bool,
        createIfMissing: Bool,
        fileManager: FileManager
    ) throws {
        if createIfMissing {
            try fileManager.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        } else {
            guard fileManager.fileExists(atPath: url.path) else {
                throw NativeAerialIntegrationError.requiredFileMissing(url)
            }
        }
        if fileManager.fileExists(atPath: url.path) {
            let attributes = try fileManager.attributesOfItem(atPath: url.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular else {
                throw NativeAerialIntegrationError.unsafeFile(url)
            }
        }

        let flags = O_RDWR | O_CLOEXEC | O_NOFOLLOW | (createIfMissing ? O_CREAT : 0)
        let opened = Darwin.open(url.path, flags, mode_t(0o600))
        guard opened >= 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        self.descriptor = opened

        let operation = (exclusive ? LOCK_EX : LOCK_SH) | LOCK_NB
        guard motionpaperFlock(opened, operation) == 0 else {
            let code = errno
            Darwin.close(opened)
            self.descriptor = -1
            if code == EWOULDBLOCK || code == EAGAIN {
                throw NativeAerialIntegrationError.operationInProgress
            }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
        }
    }

    func release() {
        guard descriptor >= 0 else { return }
        _ = motionpaperFlock(descriptor, LOCK_UN)
        Darwin.close(descriptor)
        descriptor = -1
    }

    deinit {
        release()
    }
}

private final class NativeAerialFileTransaction {
    private static let directoryName = NativeAerialIntegration.transactionDirectoryName
    private static let preparingPrefix = NativeAerialIntegration.transactionPreparingPrefix
    private static let reclaimPrefix = NativeAerialIntegration.transactionReclaimPrefix
    private static let markerPrefix = NativeAerialIntegration.transactionMarkerPrefix
    private static let markerName = ".owner"
    private static let rollbackReadyMarkerName = ".rollback-ready"
    private static let recoveryMarkerName = NativeAerialIntegration.transactionRecoveryMarkerName

    private enum Original {
        case missing(URL)
        case regularFile(URL, snapshot: URL)
    }

    private let fileManager: FileManager
    private let snapshotDirectory: URL
    private var originals: [Original] = []
    private var isFinished = false
    private var shouldPreserveWorkspace = false

    init(targets: [URL], snapshotRootURL: URL, fileManager: FileManager) throws {
        self.fileManager = fileManager
        self.snapshotDirectory =
            snapshotRootURL
            .appendingPathComponent(Self.directoryName, isDirectory: true)
        try Self.removeAbandonedSnapshot(at: snapshotDirectory, fileManager: fileManager)
        let preparingDirectory = snapshotRootURL.appendingPathComponent(
            "\(Self.preparingPrefix)\(UUID().uuidString)", isDirectory: true)
        let stagedMarker = snapshotRootURL.appendingPathComponent(
            "\(Self.markerPrefix)\(UUID().uuidString)")
        do {
            try fileManager.createDirectory(
                at: preparingDirectory, withIntermediateDirectories: false)
            try Data(NativeAerialIntegration.ownerIdentifier.utf8).write(
                to: stagedMarker,
                options: .atomic
            )
            try fileManager.moveItem(
                at: stagedMarker,
                to: preparingDirectory.appendingPathComponent(Self.markerName)
            )
            // Create the rollback token before any live mutation. Entering rollback only renames
            // this existing directory entry, which avoids allocating or writing file data in the
            // low-disk/error conditions where the recovery marker matters most.
            try fileManager.copyItem(
                at: preparingDirectory.appendingPathComponent(Self.markerName),
                to: preparingDirectory.appendingPathComponent(Self.rollbackReadyMarkerName)
            )
            try fileManager.moveItem(at: preparingDirectory, to: snapshotDirectory)
            var seen = Set<URL>()
            for target in targets.map(\.standardizedFileURL) where seen.insert(target).inserted {
                if fileManager.fileExists(atPath: target.path) {
                    let attributes = try fileManager.attributesOfItem(atPath: target.path)
                    guard attributes[.type] as? FileAttributeType == .typeRegular else {
                        throw NativeAerialIntegrationError.unsafeFile(target)
                    }
                    let snapshot = snapshotDirectory.appendingPathComponent(UUID().uuidString)
                    try fileManager.copyItem(at: target, to: snapshot)
                    originals.append(.regularFile(target, snapshot: snapshot))
                } else {
                    originals.append(.missing(target))
                }
            }
        } catch {
            try? Self.removeAbandonedSnapshot(at: snapshotDirectory, fileManager: fileManager)
            throw error
        }
    }

    /// Marks the point after which a process death must preserve snapshots for manual recovery.
    ///
    /// Ordinary operation interruption is recovered from the receipt journal on the next launch.
    /// Only rollback needs this stronger marker: rollback can temporarily produce a state that is
    /// neither the old nor the journaled new state, so a death while it is running must never let a
    /// later operation discard the snapshots.
    private func markRollbackInProgress() throws {
        guard !isFinished else { return }
        try fileManager.moveItem(
            at: snapshotDirectory.appendingPathComponent(Self.rollbackReadyMarkerName),
            to: snapshotDirectory.appendingPathComponent(Self.recoveryMarkerName)
        )
    }

    func commit() {
        guard !isFinished else { return }
        do {
            try clearRecoveryMarker()
        } catch {
            // The committed live state is valid, but keeping the marked snapshots forces the
            // caller's post-commit status check to report repair instead of hiding uncertainty.
            shouldPreserveWorkspace = true
            return
        }
        isFinished = true
        // Live mutations are already committed. If scratch reclamation itself fails, leave its
        // marker in place so status reports repair and the next exclusive operation retries it.
        try? Self.removeAbandonedSnapshot(at: snapshotDirectory, fileManager: fileManager)
    }

    func rollback() throws {
        guard !isFinished else { return }
        do {
            try markRollbackInProgress()
            for original in originals.reversed() {
                switch original {
                case .missing(let target):
                    if fileManager.fileExists(atPath: target.path) {
                        let attributes = try fileManager.attributesOfItem(atPath: target.path)
                        guard attributes[.type] as? FileAttributeType == .typeRegular else {
                            throw NativeAerialIntegrationError.unsafeFile(target)
                        }
                        try fileManager.removeItem(at: target)
                    }
                case .regularFile(let target, let snapshot):
                    try fileManager.createDirectory(
                        at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    let candidate = snapshotDirectory.appendingPathComponent(UUID().uuidString)
                    defer { try? fileManager.removeItem(at: candidate) }
                    try fileManager.copyItem(at: snapshot, to: candidate)
                    if fileManager.fileExists(atPath: target.path) {
                        let attributes = try fileManager.attributesOfItem(atPath: target.path)
                        guard attributes[.type] as? FileAttributeType == .typeRegular else {
                            throw NativeAerialIntegrationError.unsafeFile(target)
                        }
                        _ = try fileManager.replaceItemAt(
                            target,
                            withItemAt: candidate,
                            backupItemName: nil,
                            options: [.usingNewMetadataOnly]
                        )
                    } else {
                        try fileManager.moveItem(at: candidate, to: target)
                    }
                }
            }
            try clearRecoveryMarker()
            try Self.removeAbandonedSnapshot(at: snapshotDirectory, fileManager: fileManager)
            isFinished = true
        } catch {
            shouldPreserveWorkspace = true
            throw error
        }
    }

    private func clearRecoveryMarker() throws {
        let marker = snapshotDirectory.appendingPathComponent(Self.recoveryMarkerName)
        guard fileManager.fileExists(atPath: marker.path) else { return }
        let attributes = try fileManager.attributesOfItem(atPath: marker.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
            try Data(contentsOf: marker) == Data(NativeAerialIntegration.ownerIdentifier.utf8)
        else {
            throw NativeAerialIntegrationError.ownershipCollision(
                "unrecognized recovery marker at \(marker.path)")
        }
        try fileManager.removeItem(at: marker)
    }

    static func removeAbandonedSnapshot(
        at directory: URL, fileManager: FileManager
    ) throws {
        let root = directory.deletingLastPathComponent()
        guard fileManager.fileExists(atPath: root.path) else { return }
        let candidates = try fileManager.contentsOfDirectory(
            at: root, includingPropertiesForKeys: nil
        )
        for stagedMarker in candidates where stagedMarker.lastPathComponent.hasPrefix(Self.markerPrefix) {
            let attributes = try fileManager.attributesOfItem(atPath: stagedMarker.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular,
                try Data(contentsOf: stagedMarker)
                    == Data(NativeAerialIntegration.ownerIdentifier.utf8)
            else {
                throw NativeAerialIntegrationError.ownershipCollision(
                    "unrecognized transaction marker at \(stagedMarker.path)")
            }
            try fileManager.removeItem(at: stagedMarker)
        }
        let workspaces = candidates.filter {
            $0.lastPathComponent == Self.directoryName
                || $0.lastPathComponent.hasPrefix(Self.preparingPrefix)
                || $0.lastPathComponent.hasPrefix(Self.reclaimPrefix)
        }
        for candidate in workspaces {
            let recoveryMarker = candidate.appendingPathComponent(Self.recoveryMarkerName)
            if fileManager.fileExists(atPath: recoveryMarker.path) {
                let attributes = try fileManager.attributesOfItem(atPath: recoveryMarker.path)
                guard attributes[.type] as? FileAttributeType == .typeRegular,
                    try Data(contentsOf: recoveryMarker)
                        == Data(NativeAerialIntegration.ownerIdentifier.utf8)
                else {
                    throw NativeAerialIntegrationError.ownershipCollision(
                        "unrecognized recovery marker at \(recoveryMarker.path)")
                }
                throw NativeAerialIntegrationError.recoveryRequired(candidate)
            }
            try reclaimAndDelete(candidate, root: root, fileManager: fileManager)
        }
    }

    private static func reclaimAndDelete(
        _ directory: URL, root: URL, fileManager: FileManager
    ) throws {
        let directoryAttributes = try fileManager.attributesOfItem(atPath: directory.path)
        guard directoryAttributes[.type] as? FileAttributeType == .typeDirectory else {
            throw NativeAerialIntegrationError.ownershipCollision(
                "native-wallpaper transaction workspace at \(directory.path)")
        }
        var contents = try fileManager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil)
        if contents.isEmpty {
            // The only unmarked workspace we reclaim is empty: this is the unavoidable state
            // between mkdir and publishing the marker in a preparing directory, and contains no
            // user data that could be destroyed.
            try fileManager.removeItem(at: directory)
            return
        }
        let marker = directory.appendingPathComponent(Self.markerName)
        guard fileManager.fileExists(atPath: marker.path),
            try fileManager.attributesOfItem(atPath: marker.path)[.type] as? FileAttributeType
                == .typeRegular,
            try Data(contentsOf: marker) == Data(NativeAerialIntegration.ownerIdentifier.utf8)
        else {
            throw NativeAerialIntegrationError.ownershipCollision(
                "unrecognized native-wallpaper transaction workspace at \(directory.path)")
        }

        for child in contents {
            let name = child.lastPathComponent
            guard
                name == Self.markerName || name == Self.rollbackReadyMarkerName
                    || UUID(uuidString: name) != nil,
                try fileManager.attributesOfItem(atPath: child.path)[.type] as? FileAttributeType
                    == .typeRegular
            else {
                throw NativeAerialIntegrationError.ownershipCollision(
                    "unrecognized transaction artifact at \(child.path)")
            }
        }

        var reclaimDirectory = directory
        if !directory.lastPathComponent.hasPrefix(Self.reclaimPrefix) {
            reclaimDirectory = root.appendingPathComponent(
                "\(Self.reclaimPrefix)\(UUID().uuidString)", isDirectory: true)
            try fileManager.moveItem(at: directory, to: reclaimDirectory)
            contents = try fileManager.contentsOfDirectory(
                at: reclaimDirectory, includingPropertiesForKeys: nil)
        }
        // Delete the marker last. A kill at every earlier point leaves proof that the remaining
        // snapshots are ours; a kill after it leaves only an empty directory.
        for child in contents where child.lastPathComponent != Self.markerName {
            try fileManager.removeItem(at: child)
        }
        try fileManager.removeItem(
            at: reclaimDirectory.appendingPathComponent(Self.markerName))
        try fileManager.removeItem(at: reclaimDirectory)
    }

    deinit {
        if !isFinished && !shouldPreserveWorkspace {
            try? Self.removeAbandonedSnapshot(
                at: snapshotDirectory, fileManager: fileManager)
        }
    }
}
