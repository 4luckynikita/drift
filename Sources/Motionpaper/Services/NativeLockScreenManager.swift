import AppKit
import CryptoKit
import Darwin
import Foundation
import MotionpaperCore

enum NativeLockScreenAvailability: Equatable {
    case supported
    /// A Tahoe build nobody has checked by hand. Activation is allowed: the
    /// structural checks still refuse unfamiliar wallpaper files, and the
    /// originals are backed up before anything changes.
    case untested(String)
    case unsupported(String)

    var allowsActivation: Bool {
        switch self {
        case .supported, .untested: true
        case .unsupported: false
        }
    }
}

enum NativeLockScreenOperation: Equatable {
    case idle
    case preparing
    case installing
    case restoring

    var label: String {
        switch self {
        case .idle: ""
        case .preparing: "Preparing an Apple-compatible copy…"
        case .installing: "Activating the native wallpaper…"
        case .restoring: "Restoring the previous wallpaper…"
        }
    }
}

/// Owns the policy boundary around Motionpaper's opt-in native Aerial experiment.
///
/// The filesystem implementation lives in MotionpaperCore and receives explicit
/// paths so it can be tested entirely in temporary directories. This app-facing
/// layer is the only place that discovers a user's Library or asks macOS's
/// wallpaper processes to reload their per-user state.
@MainActor
final class NativeLockScreenManager: ObservableObject {
    enum ManagerError: LocalizedError {
        case unsupportedOperatingSystem(String)
        case operationInProgress
        case wallpaperServiceReloadFailed(String, Int32)
        case wallpaperServiceDidNotExit(String)
        case wallpaperServiceInspectionFailed(Int32)
        case wallpaperServiceGuardFailed
        case wallpaperServiceDidNotRestart
        case insufficientDiskSpace(required: Int64, available: Int64)
        case diskSpaceCouldNotBeMeasured
        case unsafePreparedMediaDirectory
        case sourceIdentityUnavailable
        case sourceChangedDuringPreparation
        case activationCouldNotBeVerified
        case restorationCouldNotBeVerified

        var errorDescription: String? {
            switch self {
            case .unsupportedOperatingSystem(let version):
                "Native Lock Screen needs macOS Tahoe 26 or later. This Mac runs \(version). An existing setup can still be restored."
            case .operationInProgress:
                "Another Native Lock Screen operation is still finishing."
            case .wallpaperServiceReloadFailed(let name, let status):
                "macOS did not accept the request to start \(name) after the guarded wallpaper transaction (status \(status)). The owned files remain recoverable; refresh this page before retrying or restoring."
            case .wallpaperServiceDidNotExit(let name):
                "macOS did not finish stopping \(name) before the safety timeout. Motionpaper did not continue with another wallpaper-data step after that timeout."
            case .wallpaperServiceInspectionFailed(let status):
                "Motionpaper could not safely inspect the current user's wallpaper processes (status \(status)). Any owned files remain recoverable; refresh this page before retrying or restoring."
            case .wallpaperServiceGuardFailed:
                "Motionpaper could not complete or verify the guarded handoff to macOS's wallpaper services safely. The owned files remain recoverable; refresh this page before retrying or restoring."
            case .wallpaperServiceDidNotRestart:
                "WallpaperAgent did not remain running after macOS was asked to reload it. The native files remain recoverable; log out and back in before retrying or restoring the integration."
            case .insufficientDiskSpace(let required, let available):
                "Native Lock Screen needs about \(Self.formattedBytes(required)) free for prepared media, transaction snapshots, and rollback headroom; this volume currently reports \(Self.formattedBytes(available)). No Apple wallpaper files were changed."
            case .diskSpaceCouldNotBeMeasured:
                "Motionpaper could not safely measure the free space or existing owned media needed for this operation. No Apple wallpaper files were changed."
            case .unsafePreparedMediaDirectory:
                "Motionpaper's native-media working directory is missing a real directory component or passes through a symbolic link. No Apple wallpaper files were changed."
            case .sourceIdentityUnavailable:
                "Motionpaper could not safely identify the selected source video. The existing native wallpaper was not changed. Locate the video in the library, then retry."
            case .sourceChangedDuringPreparation:
                "The selected source video changed while Motionpaper was preparing its native copy. The existing native wallpaper was not changed. Wait for the file copy or edit to finish, then retry."
            case .activationCouldNotBeVerified:
                "macOS did not keep Motionpaper's native wallpaper selection after its wallpaper services reloaded. The files were left recoverable; refresh this page, then re-enable or restore the integration."
            case .restorationCouldNotBeVerified:
                "Motionpaper removed its owned files, but macOS's restored wallpaper state could not be verified. Refresh this page before trying again."
            }
        }

        private static func formattedBytes(_ count: Int64) -> String {
            ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
        }
    }

    @Published private(set) var status = NativeAerialInstallationStatus(
        state: .notInstalled,
        assetID: nil,
        wallpaperStoreSelectsAsset: false
    )
    @Published private(set) var availability: NativeLockScreenAvailability
    @Published private(set) var operation: NativeLockScreenOperation = .idle
    @Published private(set) var progress = 0.0
    @Published private(set) var preparationPhase: AerialMediaPreparationPhase?
    @Published private(set) var isRefreshing = false

    let wallpaperRootURL: URL
    let workingRootURL: URL
    let preparedMediaURL: URL
    let backupURL: URL

    var isWorking: Bool { operation != .idle }
    var hasInstallation: Bool {
        guard
            let directoryDescriptor = try? Self.openRealDirectoryChain(
                serviceCoordinationDirectoryChain, createMissing: false)
        else { return false }
        defer { close(directoryDescriptor) }
        var information = stat()
        return fstatat(
            directoryDescriptor,
            "ownership.json",
            &information,
            AT_SYMLINK_NOFOLLOW
        ) == 0 && information.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG)
    }
    var isActive: Bool {
        status.state == .active && status.wallpaperStoreSelectsAsset
    }

    private let paths: NativeAerialIntegrationPaths
    private let homeDirectoryURL: URL
    private let applicationSupportURL: URL
    private let operatingSystemVersion: OperatingSystemVersion
    private let operatingSystemBuild: String
    private var refreshGeneration: UInt = 0
    private var operationToken: UUID?

    init(
        fileManager: FileManager = .default,
        homeDirectory: URL? = nil,
        operatingSystemVersion: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion,
        operatingSystemBuild: String? = nil
    ) {
        self.operatingSystemVersion = operatingSystemVersion
        let resolvedOperatingSystemBuild =
            operatingSystemBuild ?? Self.currentOperatingSystemBuild() ?? "unknown"
        self.operatingSystemBuild = resolvedOperatingSystemBuild

        let home = homeDirectory ?? fileManager.homeDirectoryForCurrentUser
        homeDirectoryURL = home
        let applicationSupport =
            home
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
        applicationSupportURL = applicationSupport
        wallpaperRootURL =
            applicationSupport
            .appendingPathComponent("com.apple.wallpaper", isDirectory: true)
        workingRootURL =
            applicationSupport
            .appendingPathComponent("Motionpaper", isDirectory: true)
            .appendingPathComponent("Native Lock Screen", isDirectory: true)
        preparedMediaURL = workingRootURL.appendingPathComponent("Prepared", isDirectory: true)
        backupURL = workingRootURL.appendingPathComponent("Backups", isDirectory: true)
        paths = NativeAerialIntegrationPaths(
            wallpaperRootURL: wallpaperRootURL,
            backupDirectoryURL: backupURL
        )

        let version = Self.versionDescription(operatingSystemVersion, build: resolvedOperatingSystemBuild)
        if Self.testedBuilds.contains(resolvedOperatingSystemBuild) {
            availability = .supported
        } else if operatingSystemVersion.majorVersion >= 26 {
            availability = .untested(version)
        } else {
            availability = .unsupported("Needs macOS Tahoe 26 or later. This Mac runs \(version).")
        }

        removeAbandonedPreparedMedia()
    }

    private var catalogTimer: Timer?
    private var lastCatalogSignature: String?

    /// Calls `onChange` when macOS rewrites its Aerial catalog. A one-minute
    /// stat survives the catalog folder being replaced, which a file watcher
    /// on the old folder would not.
    func watchCatalog(onChange: @escaping @MainActor () -> Void) {
        catalogTimer?.invalidate()
        lastCatalogSignature = catalogSignature()
        catalogTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let signature = self.catalogSignature()
                guard signature != self.lastCatalogSignature else { return }
                self.lastCatalogSignature = signature
                onChange()
            }
        }
    }

    private func catalogSignature() -> String? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: paths.manifestURL.path) else {
            return nil
        }
        return
            "\(attributes[.systemFileNumber] ?? "")-\((attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)"
    }

    /// macOS builds where the private wallpaper-store layout was checked by
    /// hand. Activation fails closed everywhere else.
    static let testedBuilds: Set<String> = ["25F80", "25G83"]

    func refreshStatus() {
        Task { [weak self] in
            await self?.refreshStatusAndWait()
        }
    }

    @discardableResult
    func refreshStatusAndWait() async -> NativeAerialInstallationStatus {
        refreshGeneration &+= 1
        let generation = refreshGeneration
        isRefreshing = true
        let paths = paths
        let result = await Task.detached(priority: .utility) {
            Result { try NativeAerialIntegration(paths: paths).currentInstallation() }
        }.value
        let refreshedStatus: NativeAerialInstallationStatus
        switch result {
        case .success(let status):
            refreshedStatus = status
        case .failure:
            refreshedStatus = NativeAerialInstallationStatus(
                state: .needsRepair,
                assetID: status.assetID,
                wallpaperStoreSelectsAsset: status.wallpaperStoreSelectsAsset,
                sourceFingerprint: status.sourceFingerprint
            )
            DiagnosticsLog.shared.record(
                "error", "Unable to inspect the native lock-screen installation safely")
        }
        if generation == refreshGeneration {
            isRefreshing = false
            status = refreshedStatus
        } else {
            // A caller awaiting an older generation must not observe the pre-refresh published
            // status and incorrectly skip startup reconciliation. The newest detached inspection
            // always resolves to a value, so wait for that generation to publish.
            while isRefreshing {
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
        }
        return status
    }

    @discardableResult
    func install(
        item: WallpaperItem,
        selectionPolicy: NativeAerialInstallSelectionPolicy = .replaceCurrentSelection
    ) async throws -> NativeAerialInstallation {
        try Task.checkCancellation()
        try requireSupportedPlatform()
        let operationToken = try beginOperation(.preparing)
        defer {
            progress = 0
            preparationPhase = nil
            finishOperation(operationToken)
        }
        try ensurePreparedMediaDirectoryIsSafe()
        try ensureServiceCoordinationDirectoryIsSafe()
        let existingOwnedMediaBytes = try currentOwnedMediaByteCount()
        let estimatedPreparedMediaBytes = Self.estimatedPreparedMediaBytes(for: item)
        try requireFreeSpace(
            Self.installHeadroomBeforePreparation(
                estimatedPreparedMediaBytes: estimatedPreparedMediaBytes,
                existingOwnedMediaBytes: existingOwnedMediaBytes
            ),
            onVolumeContaining: homeDirectoryURL
        )

        if selectionPolicy == .requireCurrentMotionpaperSelection {
            let paths = paths
            let selectionIsStillOurs = try await Task.detached(priority: .utility) {
                try NativeAerialIntegration(paths: paths).wallpaperStoreSelectsInstalledAsset()
            }.value
            guard selectionIsStillOurs else {
                refreshStatus()
                throw NativeAerialIntegrationError.wallpaperSelectionChanged
            }
        }

        progress = 0
        preparationPhase = .inspecting
        let sourceFingerprintBeforePreparation = try Self.sourceFingerprint(for: item)
        let activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled],
            reason: "Preparing and installing a native Motionpaper wallpaper"
        )
        defer {
            ProcessInfo.processInfo.endActivity(activity)
        }

        let prepared = try await AerialMediaPreparer.prepare(
            item: item,
            in: preparedMediaURL
        ) { [weak self] update in
            Task { @MainActor [weak self] in
                guard let self,
                    self.operationToken == operationToken,
                    self.operation == .preparing
                else { return }
                self.preparationPhase = update.phase
                self.progress = min(0.94, update.overallFraction * 0.94)
            }
        }
        defer {
            removePreparedMedia(prepared)
        }

        let sourceFingerprintAfterPreparation = try Self.sourceFingerprint(for: item)
        guard sourceFingerprintBeforePreparation == sourceFingerprintAfterPreparation else {
            throw ManagerError.sourceChangedDuringPreparation
        }

        let preparedBytes = try [prepared.videoURL, prepared.previewURL].reduce(Int64(0)) {
            partialResult, url in
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            return Self.saturatedAdd(partialResult, Int64(size))
        }
        let refreshedOwnedMediaBytes = try currentOwnedMediaByteCount()
        try requireFreeSpace(
            Self.installHeadroomAfterPreparation(
                preparedMediaBytes: preparedBytes,
                existingOwnedMediaBytes: refreshedOwnedMediaBytes
            ),
            onVolumeContaining: wallpaperRootURL
        )

        try Task.checkCancellation()
        operation = .installing
        progress = 0.95

        // A fresh identifier is deliberate even when the library item did not
        // change: WallpaperAgent caches Aerial media by asset ID.
        let asset = NativeAerialAsset(
            identifier: UUID(),
            displayName: Self.manifestDisplayName(for: item),
            preparedVideoURL: prepared.videoURL,
            preparedPreviewURL: prepared.previewURL,
            sourceFingerprint: sourceFingerprintAfterPreparation
        )
        let paths = paths
        let serviceCoordinationDirectoryChain = serviceCoordinationDirectoryChain
        let installation: NativeAerialInstallation
        let verifiedStatus: NativeAerialInstallationStatus
        do {
            let transactionTask = Task.detached(priority: .userInitiated) {
                try await Self.performWallpaperServiceTransaction(
                    coordinationDirectoryChain: serviceCoordinationDirectoryChain,
                    verificationFailure: ManagerError.activationCouldNotBeVerified
                ) {
                    try Task.checkCancellation()
                    return try NativeAerialIntegration(paths: paths).install(
                        asset,
                        selectionPolicy: selectionPolicy
                    )
                } verify: { installation, replacedServiceIdentities in
                    try await Self.waitForInstalledSelection(
                        paths: paths,
                        expectedAssetID: installation.assetID,
                        excluding: replacedServiceIdentities
                    )
                }
            }
            let result = try await withTaskCancellationHandler {
                try await transactionTask.value
            } onCancel: {
                transactionTask.cancel()
            }
            installation = result.0
            verifiedStatus = result.1
        } catch {
            DiagnosticsLog.shared.record(
                "error", "Native lock-screen activation did not complete successfully")
            throw error
        }

        status = verifiedStatus
        progress = 1
        DiagnosticsLog.shared.record(
            "info", "Activated the opt-in native Tahoe lock-screen wallpaper")
        return installation
    }

    @discardableResult
    func restore() async throws -> NativeAerialUninstallResult {
        try Task.checkCancellation()
        let operationToken = try beginOperation(.restoring)
        defer {
            progress = 0
            finishOperation(operationToken)
        }
        try ensureServiceCoordinationDirectoryIsSafe()
        let existingOwnedMediaBytes = try currentOwnedMediaByteCount()
        try requireFreeSpace(
            Self.restoreHeadroom(existingOwnedMediaBytes: existingOwnedMediaBytes),
            onVolumeContaining: wallpaperRootURL
        )

        progress = 0.1
        preparationPhase = nil

        let paths = paths
        let serviceCoordinationDirectoryChain = serviceCoordinationDirectoryChain
        let result: NativeAerialUninstallResult
        let verifiedStatus: NativeAerialInstallationStatus
        do {
            let transactionTask = Task.detached(priority: .userInitiated) {
                try await Self.performWallpaperServiceTransaction(
                    coordinationDirectoryChain: serviceCoordinationDirectoryChain,
                    verificationFailure: ManagerError.restorationCouldNotBeVerified
                ) {
                    try Task.checkCancellation()
                    return try NativeAerialIntegration(paths: paths).uninstall()
                } verify: { _, replacedServiceIdentities in
                    try await Self.waitForRestoredState(
                        paths: paths,
                        excluding: replacedServiceIdentities
                    )
                }
            }
            let transactionResult = try await withTaskCancellationHandler {
                try await transactionTask.value
            } onCancel: {
                transactionTask.cancel()
            }
            result = transactionResult.0
            verifiedStatus = transactionResult.1
        } catch {
            DiagnosticsLog.shared.record(
                "error", "Native lock-screen restoration did not complete successfully")
            throw error
        }

        status = verifiedStatus
        progress = 1
        DiagnosticsLog.shared.record(
            "info", "Removed the native Tahoe integration and restored eligible wallpaper choices")
        return result
    }

    private func requireSupportedPlatform() throws {
        guard availability.allowsActivation else {
            throw ManagerError.unsupportedOperatingSystem(
                Self.versionDescription(operatingSystemVersion, build: operatingSystemBuild))
        }
    }

    private func beginOperation(_ initialOperation: NativeLockScreenOperation) throws -> UUID {
        guard operationToken == nil, !isWorking else { throw ManagerError.operationInProgress }
        let token = UUID()
        operationToken = token
        operation = initialOperation
        return token
    }

    private func finishOperation(_ token: UUID) {
        guard operationToken == token else { return }
        operationToken = nil
        operation = .idle
    }

    func requiresSynchronization(with item: WallpaperItem) -> Bool {
        guard let fingerprint = try? Self.sourceFingerprint(for: item) else { return true }
        return status.sourceFingerprint != fingerprint
    }

    private func ensurePreparedMediaDirectoryIsSafe() throws {
        guard Self.path(preparedMediaURL, isWithin: applicationSupportURL) else {
            throw ManagerError.unsafePreparedMediaDirectory
        }
        try ensureRealDirectoryChain(preparedMediaDirectoryChain)
    }

    private func ensureServiceCoordinationDirectoryIsSafe() throws {
        guard Self.path(backupURL, isWithin: applicationSupportURL) else {
            throw ManagerError.unsafePreparedMediaDirectory
        }
        try ensureRealDirectoryChain(serviceCoordinationDirectoryChain)
    }

    private func ensureRealDirectoryChain(_ directories: [URL]) throws {
        let descriptor = try Self.openRealDirectoryChain(directories, createMissing: true)
        close(descriptor)
    }

    private var preparedMediaDirectoryChain: [URL] {
        [
            homeDirectoryURL,
            homeDirectoryURL.appendingPathComponent("Library", isDirectory: true),
            applicationSupportURL,
            applicationSupportURL.appendingPathComponent("Motionpaper", isDirectory: true),
            workingRootURL,
            preparedMediaURL,
        ]
    }

    private var serviceCoordinationDirectoryChain: [URL] {
        Array(preparedMediaDirectoryChain.dropLast()) + [backupURL]
    }

    private func removeAbandonedPreparedMedia() {
        guard Self.path(preparedMediaURL, isWithin: applicationSupportURL),
            let descriptor = try? Self.openRealDirectoryChain(
                preparedMediaDirectoryChain, createMissing: false)
        else { return }
        guard let directory = fdopendir(descriptor) else {
            close(descriptor)
            return
        }
        // fdopendir owns the descriptor after it succeeds.
        defer { closedir(directory) }
        let cutoff = Int64(Date().addingTimeInterval(-86_400).timeIntervalSince1970)
        while let entry = readdir(directory) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) { pointer in
                pointer.withMemoryRebound(to: CChar.self, capacity: Int(NAME_MAX) + 1) {
                    String(cString: $0)
                }
            }
            guard
                name.hasPrefix("Motionpaper-Aerial-")
                    || (name.hasPrefix(".motionpaper-")
                        && (name.hasSuffix(".encoding.mov") || name.hasSuffix(".preview.png")))
            else { continue }
            var information = stat()
            guard fstatat(descriptor, name, &information, AT_SYMLINK_NOFOLLOW) == 0,
                information.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
                information.st_mtimespec.tv_sec < cutoff
            else { continue }
            _ = unlinkat(descriptor, name, 0)
        }
    }

    private func removePreparedMedia(_ prepared: PreparedAerialMedia) {
        guard
            let descriptor = try? Self.openRealDirectoryChain(
                preparedMediaDirectoryChain, createMissing: false)
        else { return }
        defer { close(descriptor) }

        for url in [prepared.videoURL, prepared.previewURL] {
            guard url.deletingLastPathComponent().standardizedFileURL == preparedMediaURL.standardizedFileURL,
                url.lastPathComponent.hasPrefix("Motionpaper-Aerial-")
            else { continue }
            var information = stat()
            guard fstatat(descriptor, url.lastPathComponent, &information, AT_SYMLINK_NOFOLLOW) == 0,
                information.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG)
            else { continue }
            _ = unlinkat(descriptor, url.lastPathComponent, 0)
        }
    }

    private func requireFreeSpace(_ required: Int64, onVolumeContaining url: URL) throws {
        let values: URLResourceValues
        do {
            values = try url.resourceValues(forKeys: [
                .volumeAvailableCapacityKey,
                .volumeAvailableCapacityForImportantUsageKey,
            ])
        } catch {
            throw ManagerError.diskSpaceCouldNotBeMeasured
        }
        var reportedCapacities = [Int64]()
        if let capacity = values.volumeAvailableCapacity {
            reportedCapacities.append(Int64(capacity))
        }
        if let capacity = values.volumeAvailableCapacityForImportantUsage {
            reportedCapacities.append(capacity)
        }
        guard let available = reportedCapacities.min(), available >= 0 else {
            throw ManagerError.diskSpaceCouldNotBeMeasured
        }
        guard available >= required else {
            throw ManagerError.insufficientDiskSpace(required: required, available: available)
        }
    }

    private func currentOwnedMediaByteCount() throws -> Int64 {
        let receiptURL = backupURL.appendingPathComponent("ownership.json")
        do {
            switch try Self.fileSystemEntry(at: receiptURL) {
            case .missing:
                return 0
            case .regularFile:
                break
            case .directory, .other:
                throw ManagerError.diskSpaceCouldNotBeMeasured
            }

            let receipt = try JSONDecoder().decode(
                NativeAerialDiskReceipt.self,
                from: Data(contentsOf: receiptURL, options: [.mappedIfSafe])
            )
            guard receipt.schemaVersion == 1,
                receipt.ownerIdentifier == NativeAerialIntegration.ownerIdentifier
            else {
                throw ManagerError.diskSpaceCouldNotBeMeasured
            }

            var mediaURLs = Set<URL>()
            for record in receipt.allMedia {
                guard record.isSafe else { throw ManagerError.diskSpaceCouldNotBeMeasured }
                mediaURLs.insert(
                    paths.mediaDirectoryURL.appendingPathComponent(record.videoFilename).standardizedFileURL)
                mediaURLs.insert(
                    paths.thumbnailDirectoryURL.appendingPathComponent(record.previewFilename).standardizedFileURL)
            }

            var total: Int64 = 0
            for mediaURL in mediaURLs {
                switch try Self.fileSystemEntry(at: mediaURL) {
                case .missing:
                    continue
                case .regularFile(let size):
                    total = Self.saturatedAdd(total, size)
                case .directory, .other:
                    throw ManagerError.diskSpaceCouldNotBeMeasured
                }
            }
            return total
        } catch is ManagerError {
            throw ManagerError.diskSpaceCouldNotBeMeasured
        } catch {
            throw ManagerError.diskSpaceCouldNotBeMeasured
        }
    }

    nonisolated private static func estimatedPreparedMediaBytes(for item: WallpaperItem) -> Int64 {
        guard let metadata = item.metadata,
            metadata.duration.isFinite,
            metadata.duration > 0
        else {
            // The ten-second procedural assets are normally well below this allowance.
            return 128 * 1_024 * 1_024
        }

        let sourceWidth = max(2, Double(metadata.width))
        let sourceHeight = max(2, Double(metadata.height))
        let scale = min(1, 3_840 / max(sourceWidth, sourceHeight))
        let outputWidth = max(2, floor(sourceWidth * scale / 2) * 2)
        let outputHeight = max(2, floor(sourceHeight * scale / 2) * 2)
        let framesPerSecond = min(60, max(1, metadata.nominalFrameRate))
        let bitsPerSecond = min(
            80_000_000,
            max(1_000_000, outputWidth * outputHeight * framesPerSecond * 0.22)
        )
        let estimatedMovieBytes = bitsPerSecond / 8 * metadata.duration * 1.25
        let safeMaximum = Int64.max / 4
        guard estimatedMovieBytes.isFinite,
            estimatedMovieBytes > 0,
            estimatedMovieBytes < Double(safeMaximum)
        else { return safeMaximum }
        return Int64(estimatedMovieBytes.rounded(.up))
    }

    nonisolated private static func installHeadroomBeforePreparation(
        estimatedPreparedMediaBytes: Int64,
        existingOwnedMediaBytes: Int64
    ) -> Int64 {
        // The prepared output remains present while the transaction snapshots old media and stages
        // its installed copy. A failed transaction can also need a second copy of every old file
        // while restoring snapshots over still-present originals.
        saturatedAdd(
            256 * 1_024 * 1_024,
            saturatedAdd(
                saturatedMultiply(estimatedPreparedMediaBytes, by: 2),
                saturatedMultiply(existingOwnedMediaBytes, by: 2)
            )
        )
    }

    nonisolated private static func installHeadroomAfterPreparation(
        preparedMediaBytes: Int64,
        existingOwnedMediaBytes: Int64
    ) -> Int64 {
        saturatedAdd(
            256 * 1_024 * 1_024,
            saturatedAdd(
                preparedMediaBytes,
                saturatedMultiply(existingOwnedMediaBytes, by: 2)
            )
        )
    }

    nonisolated private static func restoreHeadroom(existingOwnedMediaBytes: Int64) -> Int64 {
        saturatedAdd(
            256 * 1_024 * 1_024,
            saturatedMultiply(existingOwnedMediaBytes, by: 2)
        )
    }

    nonisolated private static func saturatedAdd(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (result, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? Int64.max : result
    }

    nonisolated private static func saturatedMultiply(_ value: Int64, by multiplier: Int64) -> Int64 {
        let (result, overflow) = value.multipliedReportingOverflow(by: multiplier)
        return overflow ? Int64.max : result
    }

    nonisolated private static func performWallpaperServiceTransaction<Result: Sendable>(
        coordinationDirectoryChain: [URL],
        verificationFailure: ManagerError,
        mutation: @escaping @Sendable () throws -> Result,
        verify:
            @escaping @Sendable (
                Result,
                Set<WallpaperServiceIdentity>
            ) async throws -> NativeAerialInstallationStatus?
    ) async throws -> (Result, NativeAerialInstallationStatus) {
        let lease = try await beginWallpaperServicePause(
            coordinationDirectoryChain: coordinationDirectoryChain)
        do {
            try assertWallpaperServicesRemainStopped(expectedIdentities: lease.targetIdentities)
            let result = try mutation()
            guard lease.watchdog.isRunning else {
                throw ManagerError.wallpaperServiceGuardFailed
            }
            try assertWallpaperServicesRemainStopped(expectedIdentities: lease.targetIdentities)
            let watchdogExitedCleanly = endWallpaperServicePause(lease)
            let replacedServiceIdentities = lease.targetIdentities
            // Once the live transaction commits, finish service convergence even if the
            // initiating UI task is canceled. Reporting cancellation with valid committed
            // state would leave the UI stale and can provoke an unnecessary retry.
            let verificationTask = Task.detached(priority: .userInitiated) {
                try await verify(result, replacedServiceIdentities)
            }
            guard let status = try await verificationTask.value else {
                throw watchdogExitedCleanly
                    ? verificationFailure
                    : ManagerError.wallpaperServiceGuardFailed
            }
            if !watchdogExitedCleanly {
                let reason =
                    lease.watchdog.terminationReason == .exit
                    ? "exit"
                    : "signal"
                DiagnosticsLog.shared.record(
                    "warning",
                    "Wallpaper watchdog reported \(reason) status \(lease.watchdog.terminationStatus), but a fresh trusted WallpaperAgent and the committed native state were independently verified."
                )
            }
            lease.releaseCoordinationLock()
            return (result, status)
        } catch {
            let watchdogExitedCleanly = endWallpaperServicePause(lease)
            let recovered = await recoverWallpaperAgentAfterFailure(
                excluding: lease.targetIdentities)
            lease.releaseCoordinationLock()
            guard watchdogExitedCleanly else {
                throw ManagerError.wallpaperServiceGuardFailed
            }
            guard recovered else { throw ManagerError.wallpaperServiceDidNotRestart }
            throw error
        }
    }

    nonisolated private static func beginWallpaperServicePause(
        coordinationDirectoryChain: [URL]
    ) async throws -> WallpaperServicePauseLease {
        guard
            let coordinationLock = try await acquireServiceCoordinationLock(
                directoryChain: coordinationDirectoryChain,
                waitForExistingOperation: true
            )
        else { throw ManagerError.operationInProgress }

        let initialAgents: [WallpaperServiceSnapshot]
        let initialExtensions: [WallpaperServiceSnapshot]
        do {
            initialAgents = try trustedWallpaperServiceSnapshots(named: "WallpaperAgent")
            initialExtensions = try trustedWallpaperServiceSnapshots(named: "WallpaperAerialsExtension")
            guard !initialAgents.isEmpty else {
                throw ManagerError.wallpaperServiceGuardFailed
            }
            try Task.checkCancellation()
        } catch {
            releaseServiceCoordinationLock(coordinationLock)
            throw error
        }

        let targetIdentities = Set((initialAgents + initialExtensions).map(\.identity))
        let agentProcessIdentifiers = initialAgents.map { String($0.identity.pid) }.joined(separator: " ")
        let extensionProcessIdentifiers = initialExtensions.map { String($0.identity.pid) }.joined(separator: " ")

        let controlPipe = Pipe()
        let watchdog = Process()
        watchdog.executableURL = URL(fileURLWithPath: "/bin/sh")
        watchdog.arguments = [
            "-c",
            wallpaperServiceWatchdogScript,
            "motionpaper-wallpaper-watchdog",
            agentProcessIdentifiers,
            extensionProcessIdentifiers,
            String(geteuid()),
        ]
        watchdog.standardInput = controlPipe
        // A duplicate of the already-locked descriptor survives in the watchdog as stdout. If the
        // app crashes, the helper therefore retains serialization until it has killed the frozen
        // processes and asked launchd for a fresh WallpaperAgent.
        watchdog.standardOutput = coordinationLock
        watchdog.standardError = FileHandle.nullDevice

        let lease = WallpaperServicePauseLease(
            coordinationLock: coordinationLock,
            watchdog: watchdog,
            controlPipe: controlPipe,
            targetIdentities: targetIdentities
        )
        do {
            try watchdog.run()
            lease.watchdogWasLaunched = true
            try? controlPipe.fileHandleForReading.close()
            try await waitForWallpaperServicesToBecomeFrozen(
                watchdog: watchdog,
                expectedIdentities: targetIdentities
            )
            return lease
        } catch {
            _ = endWallpaperServicePause(lease)
            lease.releaseCoordinationLock()
            throw error
        }
    }

    nonisolated private static func waitForWallpaperServicesToBecomeFrozen(
        watchdog: Process,
        expectedIdentities: Set<WallpaperServiceIdentity>
    ) async throws {
        var stableSamples = 0
        for _ in 0..<80 {
            try Task.checkCancellation()
            guard watchdog.isRunning else { throw ManagerError.wallpaperServiceGuardFailed }
            let agents = try trustedWallpaperServiceSnapshots(named: "WallpaperAgent")
            let extensions = try trustedWallpaperServiceSnapshots(named: "WallpaperAerialsExtension")
            let snapshots = agents + extensions
            let identities = Set(snapshots.map(\.identity))
            if !agents.isEmpty,
                snapshots.allSatisfy({ $0.status == UInt32(SSTOP) }),
                identities == expectedIdentities
            {
                stableSamples += 1
                if stableSamples >= 4 { return }
            } else {
                stableSamples = 0
            }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        throw ManagerError.wallpaperServiceDidNotExit(
            "WallpaperAgent and WallpaperAerialsExtension")
    }

    nonisolated private static func assertWallpaperServicesRemainStopped(
        expectedIdentities: Set<WallpaperServiceIdentity>
    ) throws {
        let agents = try trustedWallpaperServiceSnapshots(named: "WallpaperAgent")
        let extensions = try trustedWallpaperServiceSnapshots(named: "WallpaperAerialsExtension")
        let snapshots = agents + extensions
        guard !agents.isEmpty,
            snapshots.allSatisfy({ $0.status == UInt32(SSTOP) }),
            Set(snapshots.map(\.identity)) == expectedIdentities
        else { throw ManagerError.wallpaperServiceGuardFailed }
    }

    @discardableResult
    nonisolated private static func endWallpaperServicePause(
        _ lease: WallpaperServicePauseLease
    ) -> Bool {
        guard !lease.pauseHasEnded else { return lease.watchdogExitedCleanly }
        lease.pauseHasEnded = true
        try? lease.controlPipe.fileHandleForWriting.close()

        guard lease.watchdogWasLaunched else {
            lease.watchdogExitedCleanly = false
            return false
        }

        for _ in 0..<100 where lease.watchdog.isRunning {
            Thread.sleep(forTimeInterval: 0.02)
        }
        if lease.watchdog.isRunning {
            lease.watchdog.terminate()
            for _ in 0..<50 where lease.watchdog.isRunning {
                Thread.sleep(forTimeInterval: 0.02)
            }
        }
        if lease.watchdog.isRunning {
            kill(lease.watchdog.processIdentifier, SIGKILL)
            lease.watchdog.waitUntilExit()
        }

        let cleanExit =
            lease.watchdog.terminationReason == .exit
            && lease.watchdog.terminationStatus == 0
        lease.watchdogExitedCleanly = cleanExit
        if !cleanExit {
            emergencyRestartWallpaperServices(targetIdentities: lease.targetIdentities)
        }
        return cleanExit
    }

    nonisolated private static func acquireServiceCoordinationLock(
        directoryChain: [URL],
        waitForExistingOperation: Bool
    ) async throws -> FileHandle? {
        let directoryDescriptor = try openRealDirectoryChain(directoryChain, createMissing: false)
        defer { close(directoryDescriptor) }
        let descriptor = openat(
            directoryDescriptor,
            ".activation.lock",
            O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC,
            0o600
        )
        guard descriptor >= 0 else { throw ManagerError.wallpaperServiceGuardFailed }
        var descriptorOwnershipWasTransferred = false
        defer {
            if !descriptorOwnershipWasTransferred {
                close(descriptor)
            }
        }

        var information = stat()
        guard fstat(descriptor, &information) == 0,
            information.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
            information.st_uid == geteuid(),
            information.st_nlink == 1
        else {
            throw ManagerError.wallpaperServiceGuardFailed
        }

        let deadline = DispatchTime.now().uptimeNanoseconds &+ 12_000_000_000
        while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
            guard errno == EWOULDBLOCK || errno == EAGAIN else {
                throw ManagerError.wallpaperServiceGuardFailed
            }
            guard waitForExistingOperation else {
                return nil
            }
            guard DispatchTime.now().uptimeNanoseconds < deadline else {
                throw ManagerError.operationInProgress
            }
            try Task.checkCancellation()
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        descriptorOwnershipWasTransferred = true
        return handle
    }

    nonisolated private static func releaseServiceCoordinationLock(_ lock: FileHandle) {
        _ = flock(lock.fileDescriptor, LOCK_UN)
        try? lock.close()
    }

    nonisolated private static let wallpaperServiceWatchdogScript = #"""
        agent_pids="$1"
        extension_pids="$2"
        uid="$3"
        agent_path="/System/Library/CoreServices/WallpaperAgent.app/Contents/MacOS/WallpaperAgent"
        extension_path="/System/Library/ExtensionKit/Extensions/WallpaperAerialsExtension.appex/Contents/MacOS/WallpaperAerialsExtension"
        process_matches() {
            process_id="$1"
            expected_path="$2"
            actual_uid=$(/bin/ps -ww -p "$process_id" -o uid= 2>/dev/null | /usr/bin/tr -d '[:space:]')
            actual_command=$(/bin/ps -ww -p "$process_id" -o command= 2>/dev/null)
            [ "$actual_uid" = "$uid" ] || return 1
            case "$actual_command" in
                "$expected_path"|"$expected_path "*) return 0 ;;
                *) return 1 ;;
            esac
        }
        validate_processes() {
            process_ids="$1"
            expected_path="$2"
            for process_id in $process_ids; do
                case "$process_id" in
                    *[!0-9]*|'') return 72 ;;
                esac
                process_matches "$process_id" "$expected_path" || return 73
            done
        }
        stop_processes() {
            process_ids="$1"
            expected_path="$2"
            validate_processes "$process_ids" "$expected_path" || return $?
            for process_id in $process_ids; do
                /bin/kill -STOP "$process_id" >/dev/null 2>&1 || return 74
            done
        }
        kill_processes() {
            process_ids="$1"
            expected_path="$2"
            for process_id in $process_ids; do
                if process_matches "$process_id" "$expected_path"; then
                    /bin/kill -KILL "$process_id" >/dev/null 2>&1 || :
                fi
            done
            return 0
        }
        cleanup() {
            kill_processes "$extension_pids" "$extension_path"
            kill_processes "$agent_pids" "$agent_path"
            # The SIGKILL above can make this demand-managed service respawn before
            # kickstart runs. Do not kill that fresh replacement a second time.
            /bin/launchctl kickstart "gui/$uid/com.apple.wallpaper.agent" >/dev/null 2>&1 || {
                /bin/sleep 0.2
                /bin/launchctl kickstart "gui/$uid/com.apple.wallpaper.agent" >/dev/null 2>&1
            }
        }
        finish() {
            operation_status=$?
            trap - EXIT
            cleanup_status=0
            cleanup || cleanup_status=$?
            if [ "$operation_status" -ne 0 ]; then
                exit "$operation_status"
            fi
            if [ "$cleanup_status" -ne 0 ]; then
                exit 75
            fi
            exit 0
        }
        trap finish EXIT
        trap 'exit 0' HUP INT TERM

        case "$uid" in
            *[!0-9]*|'') exit 68 ;;
        esac
        [ -n "$agent_pids" ] || exit 69
        stop_processes "$agent_pids" "$agent_path" || exit 70
        stop_processes "$extension_pids" "$extension_path" || exit 71

        IFS= read -r _ || :
        exit 0
        """#

    nonisolated private static func emergencyRestartWallpaperServices(
        targetIdentities: Set<WallpaperServiceIdentity>
    ) {
        for identity in targetIdentities {
            guard let snapshot = try? trustedWallpaperServiceSnapshot(pid: identity.pid),
                snapshot.identity == identity
            else { continue }
            _ = Darwin.kill(identity.pid, SIGKILL)
        }
        try? kickstartWallpaperAgent()
    }

    nonisolated private static func kickstartWallpaperAgent() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = [
            "kickstart",
            "gui/\(geteuid())/com.apple.wallpaper.agent",
        ]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw ManagerError.wallpaperServiceReloadFailed(
                "WallpaperAgent", process.terminationStatus)
        }
    }

    nonisolated private static func waitForInstalledSelection(
        paths: NativeAerialIntegrationPaths,
        expectedAssetID: String,
        excluding replacedServiceIdentities: Set<WallpaperServiceIdentity>
    ) async throws -> NativeAerialInstallationStatus? {
        guard
            let stableAgent = try await waitForStableWallpaperAgent(
                excluding: replacedServiceIdentities,
                when: {
                    (try? NativeAerialIntegration(paths: paths).wallpaperStoreSelectsInstalledAsset())
                        ?? false
                })
        else { return nil }
        let status = try NativeAerialIntegration(paths: paths).currentInstallation()
        let liveAgent = try trustedWallpaperServiceSnapshot(pid: stableAgent.pid)
        guard status.state == .active,
            status.wallpaperStoreSelectsAsset,
            status.assetID == expectedAssetID,
            liveAgent?.identity == stableAgent,
            liveAgent?.status != UInt32(SSTOP)
        else { return nil }
        return status
    }

    nonisolated private static func waitForRestoredState(
        paths: NativeAerialIntegrationPaths,
        excluding replacedServiceIdentities: Set<WallpaperServiceIdentity>
    ) async throws -> NativeAerialInstallationStatus? {
        guard
            let stableAgent = try await waitForStableWallpaperAgent(
                excluding: replacedServiceIdentities,
                when: {
                    (try? NativeAerialIntegration(paths: paths).currentInstallation().state)
                        == .notInstalled
                })
        else { return nil }
        let status = try NativeAerialIntegration(paths: paths).currentInstallation()
        let liveAgent = try trustedWallpaperServiceSnapshot(pid: stableAgent.pid)
        guard status.state == .notInstalled,
            status.assetID == nil,
            !status.wallpaperStoreSelectsAsset,
            liveAgent?.identity == stableAgent,
            liveAgent?.status != UInt32(SSTOP)
        else { return nil }
        return status
    }

    nonisolated private static func waitForStableWallpaperAgent(
        excluding excludedIdentities: Set<WallpaperServiceIdentity> = [],
        when condition: @escaping @Sendable () -> Bool
    ) async throws -> WallpaperServiceIdentity? {
        var stableCandidates = Set<WallpaperServiceIdentity>()
        var consecutiveStableSamples = 0
        for _ in 0..<32 {
            try Task.checkCancellation()
            let agents = try trustedWallpaperServiceSnapshots(named: "WallpaperAgent")
            let extensions = try trustedWallpaperServiceSnapshots(named: "WallpaperAerialsExtension")
            let currentIdentities = Set((agents + extensions).map(\.identity))
            let candidates = Set(
                agents
                    .filter { $0.status != UInt32(SSTOP) }
                    .map(\.identity)
            ).subtracting(excludedIdentities)
            if currentIdentities.isDisjoint(with: excludedIdentities),
                condition(),
                !candidates.isEmpty
            {
                if consecutiveStableSamples == 0 {
                    stableCandidates = candidates
                    consecutiveStableSamples = 1
                } else {
                    stableCandidates.formIntersection(candidates)
                    if stableCandidates.isEmpty {
                        stableCandidates = candidates
                        consecutiveStableSamples = 1
                    } else {
                        consecutiveStableSamples += 1
                    }
                }
                if consecutiveStableSamples >= 4 {
                    return stableCandidates.first
                }
            } else {
                stableCandidates.removeAll()
                consecutiveStableSamples = 0
            }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        return nil
    }

    nonisolated private static func recoverWallpaperAgentAfterFailure(
        excluding replacedServiceIdentities: Set<WallpaperServiceIdentity>
    ) async -> Bool {
        let recovered = await Task.detached(priority: .utility) {
            (try? await waitForStableWallpaperAgent(
                excluding: replacedServiceIdentities,
                when: { true }
            )) != nil
        }.value
        if !recovered {
            DiagnosticsLog.shared.record(
                "error",
                "WallpaperAgent did not return to a stable running state after a native operation failed"
            )
        }
        return recovered
    }

    nonisolated private static func runningProcessIdentifiers(named name: String) throws -> Set<pid_t> {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        process.arguments = ["-u", String(geteuid()), "-x", name]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 || process.terminationStatus == 1 else {
            throw ManagerError.wallpaperServiceInspectionFailed(process.terminationStatus)
        }
        guard process.terminationStatus == 0 else { return [] }

        let values = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isWhitespace)
        guard !values.isEmpty else {
            throw ManagerError.wallpaperServiceInspectionFailed(process.terminationStatus)
        }
        var identifiers = Set<pid_t>()
        for value in values {
            guard let identifier = pid_t(String(value)), identifier > 0 else {
                throw ManagerError.wallpaperServiceInspectionFailed(process.terminationStatus)
            }
            identifiers.insert(identifier)
        }
        return identifiers
    }

    nonisolated private static func trustedWallpaperServiceSnapshots(
        named name: String
    ) throws -> [WallpaperServiceSnapshot] {
        let expectedPath: String
        switch name {
        case "WallpaperAgent":
            expectedPath =
                "/System/Library/CoreServices/WallpaperAgent.app/Contents/MacOS/WallpaperAgent"
        case "WallpaperAerialsExtension":
            expectedPath =
                "/System/Library/ExtensionKit/Extensions/WallpaperAerialsExtension.appex/Contents/MacOS/WallpaperAerialsExtension"
        default:
            throw ManagerError.wallpaperServiceGuardFailed
        }

        return try runningProcessIdentifiers(named: name).compactMap { identifier in
            guard let snapshot = try trustedWallpaperServiceSnapshot(pid: identifier) else {
                return nil
            }
            guard snapshot.identity.executablePath == expectedPath else {
                throw ManagerError.wallpaperServiceGuardFailed
            }
            return snapshot
        }
    }

    nonisolated private static func trustedWallpaperServiceSnapshot(
        pid: pid_t
    ) throws -> WallpaperServiceSnapshot? {
        var information = proc_bsdinfo()
        let bytesRead = withUnsafeMutablePointer(to: &information) { pointer in
            proc_pidinfo(
                pid,
                PROC_PIDTBSDINFO,
                0,
                pointer,
                Int32(MemoryLayout<proc_bsdinfo>.size)
            )
        }
        guard bytesRead == Int32(MemoryLayout<proc_bsdinfo>.size) else {
            if kill(pid, 0) != 0, errno == ESRCH { return nil }
            throw ManagerError.wallpaperServiceInspectionFailed(Int32(errno))
        }
        guard information.pbi_uid == geteuid() else {
            throw ManagerError.wallpaperServiceGuardFailed
        }

        var pathBuffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let pathLength = pathBuffer.withUnsafeMutableBufferPointer { buffer in
            proc_pidpath(pid, buffer.baseAddress, UInt32(buffer.count))
        }
        guard pathLength > 0 else {
            if kill(pid, 0) != 0, errno == ESRCH { return nil }
            throw ManagerError.wallpaperServiceInspectionFailed(Int32(errno))
        }
        let executablePath = pathBuffer.withUnsafeBufferPointer { buffer in
            String(cString: buffer.baseAddress!)
        }
        let allowedPaths: Set<String> = [
            "/System/Library/CoreServices/WallpaperAgent.app/Contents/MacOS/WallpaperAgent",
            "/System/Library/ExtensionKit/Extensions/WallpaperAerialsExtension.appex/Contents/MacOS/WallpaperAerialsExtension",
        ]
        guard allowedPaths.contains(executablePath) else {
            throw ManagerError.wallpaperServiceGuardFailed
        }

        return WallpaperServiceSnapshot(
            identity: WallpaperServiceIdentity(
                pid: pid,
                startSeconds: information.pbi_start_tvsec,
                startMicroseconds: information.pbi_start_tvusec,
                executablePath: executablePath
            ),
            status: information.pbi_status
        )
    }

    nonisolated private static func currentOperatingSystemBuild() -> String? {
        var requiredSize = 0
        guard sysctlbyname("kern.osversion", nil, &requiredSize, nil, 0) == 0,
            requiredSize > 1
        else { return nil }
        var buffer = [CChar](repeating: 0, count: requiredSize)
        guard
            sysctlbyname(
                "kern.osversion",
                &buffer,
                &requiredSize,
                nil,
                0
            ) == 0
        else { return nil }
        return String(cString: buffer).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    nonisolated private static func versionDescription(
        _ version: OperatingSystemVersion,
        build: String
    ) -> String {
        "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion) (build \(build))"
    }

    nonisolated private static func manifestDisplayName(for item: WallpaperItem) -> String {
        let cleaned = item.title
            .components(separatedBy: .controlCharacters)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Motionpaper" : String(cleaned.prefix(120))
    }

    nonisolated private static func sourceFingerprint(for item: WallpaperItem) throws -> String {
        let liveFileIdentity = try liveFileIdentity(for: item)
        let payload = NativeWallpaperSourceFingerprintPayload(
            mediaPreparationRevision: nativeMediaPreparationRevision,
            wallpaper: item,
            proceduralPixels: item.source.proceduralDefinition.map(ProceduralPixelContract.init),
            liveFileIdentity: liveFileIdentity
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(payload)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    nonisolated private static func liveFileIdentity(
        for item: WallpaperItem
    ) throws -> NativeWallpaperLiveFileIdentity? {
        guard case .video(let reference) = item.source else { return nil }

        let fileAccess: ResolvedFile
        if let bookmark = reference.bookmark {
            var stale = false
            guard
                let resolvedURL = try? URL(
                    resolvingBookmarkData: bookmark,
                    options: [.withSecurityScope, .withoutUI],
                    relativeTo: nil,
                    bookmarkDataIsStale: &stale
                )
            else { throw ManagerError.sourceIdentityUnavailable }
            fileAccess = ResolvedFile(url: resolvedURL.standardizedFileURL, isStale: stale)
        } else {
            fileAccess = ResolvedFile(
                url: URL(fileURLWithPath: reference.originalPath).standardizedFileURL,
                isStale: false
            )
        }

        let resolvedURL = fileAccess.url.resolvingSymlinksInPath().standardizedFileURL
        let descriptor = Darwin.open(resolvedURL.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
        guard descriptor >= 0 else { throw ManagerError.sourceIdentityUnavailable }
        defer { Darwin.close(descriptor) }

        var information = stat()
        guard fstat(descriptor, &information) == 0,
            information.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG)
        else { throw ManagerError.sourceIdentityUnavailable }
        return NativeWallpaperLiveFileIdentity(
            resolvedPath: resolvedURL.path,
            device: UInt64(information.st_dev),
            inode: UInt64(information.st_ino),
            size: information.st_size,
            modificationSeconds: information.st_mtimespec.tv_sec,
            modificationNanoseconds: Int64(information.st_mtimespec.tv_nsec),
            statusChangeSeconds: information.st_ctimespec.tv_sec,
            statusChangeNanoseconds: Int64(information.st_ctimespec.tv_nsec)
        )
    }

    /// Bump whenever the prepared native movie contract changes. Older ownership receipts have no
    /// source fingerprint, so the temporal-layer rollout naturally reconciles once on first launch.
    nonisolated private static let nativeMediaPreparationRevision = 3

    nonisolated private static func path(_ candidate: URL, isWithin root: URL) -> Bool {
        let candidatePath = candidate.standardizedFileURL.path
        let rootPath = root.standardizedFileURL.path
        return candidatePath == rootPath || candidatePath.hasPrefix(rootPath + "/")
    }

    /// Walks a known directory chain with no-follow, directory-relative operations. Holding each
    /// parent descriptor until its child is open prevents a path swap from redirecting creation or
    /// enumeration through a symbolic link.
    nonisolated private static func openRealDirectoryChain(
        _ directories: [URL],
        createMissing: Bool
    ) throws -> Int32 {
        guard let root = directories.first else {
            throw ManagerError.unsafePreparedMediaDirectory
        }
        var descriptor = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw ManagerError.unsafePreparedMediaDirectory }

        do {
            for (index, directory) in directories.enumerated() where index > 0 {
                let parent = directories[index - 1].standardizedFileURL
                guard directory.deletingLastPathComponent().standardizedFileURL == parent else {
                    throw ManagerError.unsafePreparedMediaDirectory
                }
                let component = directory.lastPathComponent
                guard !component.isEmpty, component != ".", component != "..", !component.contains("/")
                else { throw ManagerError.unsafePreparedMediaDirectory }

                var child = openat(
                    descriptor,
                    component,
                    O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
                )
                if child < 0, errno == ENOENT, createMissing {
                    if mkdirat(descriptor, component, 0o700) != 0, errno != EEXIST {
                        throw ManagerError.unsafePreparedMediaDirectory
                    }
                    child = openat(
                        descriptor,
                        component,
                        O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
                    )
                }
                guard child >= 0 else { throw ManagerError.unsafePreparedMediaDirectory }
                close(descriptor)
                descriptor = child
            }
            return descriptor
        } catch {
            close(descriptor)
            throw error
        }
    }

    nonisolated private static func fileSystemEntry(at url: URL) throws -> FileSystemEntry {
        var information = stat()
        guard lstat(url.path, &information) == 0 else {
            if errno == ENOENT { return .missing }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        let type = information.st_mode & mode_t(S_IFMT)
        if type == mode_t(S_IFDIR) { return .directory }
        if type == mode_t(S_IFREG) { return .regularFile(size: max(0, information.st_size)) }
        return .other
    }

    private enum FileSystemEntry {
        case missing
        case directory
        case regularFile(size: Int64)
        case other
    }
}

private struct WallpaperServiceIdentity: Hashable, Sendable {
    let pid: pid_t
    let startSeconds: UInt64
    let startMicroseconds: UInt64
    let executablePath: String
}

private struct WallpaperServiceSnapshot {
    let identity: WallpaperServiceIdentity
    let status: UInt32
}

private final class WallpaperServicePauseLease: @unchecked Sendable {
    private var coordinationLock: FileHandle?
    let watchdog: Process
    let controlPipe: Pipe
    let targetIdentities: Set<WallpaperServiceIdentity>
    var watchdogWasLaunched = false
    var pauseHasEnded = false
    var watchdogExitedCleanly = false

    init(
        coordinationLock: FileHandle,
        watchdog: Process,
        controlPipe: Pipe,
        targetIdentities: Set<WallpaperServiceIdentity>
    ) {
        self.coordinationLock = coordinationLock
        self.watchdog = watchdog
        self.controlPipe = controlPipe
        self.targetIdentities = targetIdentities
    }

    func releaseCoordinationLock() {
        guard let coordinationLock else { return }
        self.coordinationLock = nil
        _ = flock(coordinationLock.fileDescriptor, LOCK_UN)
        try? coordinationLock.close()
    }

    deinit {
        try? controlPipe.fileHandleForWriting.close()
        releaseCoordinationLock()
    }
}

private struct NativeAerialDiskReceipt: Decodable {
    let schemaVersion: Int
    let ownerIdentifier: String
    let assetID: String
    let videoFilename: String
    let previewFilename: String
    let pendingCleanup: [NativeAerialDiskMediaRecord]?

    var allMedia: [NativeAerialDiskMediaRecord] {
        [
            NativeAerialDiskMediaRecord(
                assetID: assetID,
                videoFilename: videoFilename,
                previewFilename: previewFilename
            )
        ] + (pendingCleanup ?? [])
    }
}

private struct NativeWallpaperSourceFingerprintPayload: Encodable {
    let mediaPreparationRevision: Int
    let wallpaper: WallpaperItem
    let proceduralPixels: ProceduralPixelContract?
    let liveFileIdentity: NativeWallpaperLiveFileIdentity?
}

private struct NativeWallpaperLiveFileIdentity: Encodable {
    let resolvedPath: String
    let device: UInt64
    let inode: UInt64
    let size: Int64
    let modificationSeconds: Int
    let modificationNanoseconds: Int64
    let statusChangeSeconds: Int
    let statusChangeNanoseconds: Int64
}

private struct NativeAerialDiskMediaRecord: Decodable {
    let assetID: String
    let videoFilename: String
    let previewFilename: String

    var isSafe: Bool {
        UUID(uuidString: assetID) != nil
            && videoFilename == "\(assetID).mov"
            && previewFilename == "\(assetID).png"
            && URL(fileURLWithPath: videoFilename).lastPathComponent == videoFilename
            && URL(fileURLWithPath: previewFilename).lastPathComponent == previewFilename
            && !videoFilename.hasPrefix(".")
            && !previewFilename.hasPrefix(".")
    }
}
