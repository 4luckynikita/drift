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
        case wallpaperServiceInspectionFailed(Int32)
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
                "macOS did not accept the request to start \(name) after updating the wallpaper files (status \(status)). The owned files remain recoverable; refresh this page before retrying or restoring."
            case .wallpaperServiceInspectionFailed(let status):
                "Motionpaper could not safely inspect the current user's wallpaper processes (status \(status)). Any owned files remain recoverable; refresh this page before retrying or restoring."
            case .insufficientDiskSpace(let required, let available):
                "Native Lock Screen needs about \(Self.formattedBytes(required)) free to prepare and install the wallpaper; this volume currently reports \(Self.formattedBytes(available)). No Apple wallpaper files were changed."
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
                backupDirectoryChain, createMissing: false)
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
        // The prepared movie and its installed copy exist side by side until the install finishes.
        try requireFreeSpace(
            Self.estimatedPreparedMediaBytes(for: item) * 2 + Self.freeSpaceReserve,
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
            partialResult + Int64(try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
        }
        try requireFreeSpace(preparedBytes + Self.freeSpaceReserve, onVolumeContaining: wallpaperRootURL)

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
        let installation: NativeAerialInstallation
        let verifiedStatus: NativeAerialInstallationStatus
        do {
            let transactionTask = Task.detached(priority: .userInitiated) {
                try await Self.performWallpaperServiceTransaction(
                    verificationFailure: ManagerError.activationCouldNotBeVerified
                ) {
                    try Task.checkCancellation()
                    return try NativeAerialIntegration(paths: paths).install(
                        asset,
                        selectionPolicy: selectionPolicy,
                        deferringCleanup: true
                    )
                } verify: { installation in
                    try await Self.waitForInstalledSelection(
                        paths: paths,
                        expectedAssetID: installation.assetID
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

        progress = 0.1
        preparationPhase = nil

        let paths = paths
        let result: NativeAerialUninstallResult
        let verifiedStatus: NativeAerialInstallationStatus
        do {
            let transactionTask = Task.detached(priority: .userInitiated) {
                try await Self.performWallpaperServiceTransaction(
                    verificationFailure: ManagerError.restorationCouldNotBeVerified
                ) {
                    try Task.checkCancellation()
                    return try NativeAerialIntegration(paths: paths).uninstall(keepingRecoveryRecords: true)
                } verify: { _ in
                    try await Self.waitForRestoredState(paths: paths)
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

    private var backupDirectoryChain: [URL] {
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

    private static let freeSpaceReserve: Int64 = 256 * 1_024 * 1_024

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

    nonisolated private static func performWallpaperServiceTransaction<Result: Sendable>(
        verificationFailure: ManagerError,
        mutation: @escaping @Sendable () throws -> Result,
        verify: @escaping @Sendable (Result) async throws -> NativeAerialInstallationStatus?
    ) async throws -> (Result, NativeAerialInstallationStatus) {
        let result = try mutation()
        try restartWallpaperServices()
        // Once the files are committed, finish verifying even if the caller is cancelled.
        let status = try await Task.detached(priority: .userInitiated) {
            try await verify(result)
        }.value
        guard let status else { throw verificationFailure }
        return (result, status)
    }

    /// SIGKILL rather than a polite quit: a quitting agent can save its in-memory selection over
    /// the one just written.
    nonisolated private static func restartWallpaperServices() throws {
        for name in ["WallpaperAerialsExtension", "WallpaperAgent"] {
            for processIdentifier in try runningProcessIdentifiers(named: name) {
                kill(processIdentifier, SIGKILL)
            }
        }
        // launchd can still be tearing the old agent down; one retry covers that.
        if (try? kickstartWallpaperAgent()) == nil {
            Thread.sleep(forTimeInterval: 0.2)
            try kickstartWallpaperAgent()
        }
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
        expectedAssetID: String
    ) async throws -> NativeAerialInstallationStatus? {
        guard
            try await waitForWallpaperAgent(until: {
                (try? NativeAerialIntegration(paths: paths).wallpaperStoreSelectsInstalledAsset()) ?? false
            })
        else { return nil }
        // Only now, with the restarted agent holding the new selection, let go of the old asset.
        try NativeAerialIntegration(paths: paths).finishInstall()
        let status = try NativeAerialIntegration(paths: paths).currentInstallation()
        guard status.state == .active,
            status.wallpaperStoreSelectsAsset,
            status.assetID == expectedAssetID
        else { return nil }
        return status
    }

    nonisolated private static func waitForRestoredState(
        paths: NativeAerialIntegrationPaths
    ) async throws -> NativeAerialInstallationStatus? {
        guard
            try await waitForWallpaperAgent(until: {
                (try? NativeAerialIntegration(paths: paths).liveStateIsCleared()) ?? false
            })
        else { return nil }
        // Only now, with the restarted agent off Motionpaper's asset, drop the backups and receipt.
        try NativeAerialIntegration(paths: paths).finishUninstall()
        let status = try NativeAerialIntegration(paths: paths).currentInstallation()
        guard status.state == .notInstalled, !status.wallpaperStoreSelectsAsset else { return nil }
        return status
    }

    /// Waits up to eight seconds for a running WallpaperAgent and `condition` to hold across five
    /// samples a quarter second apart (one second), long enough for a restarted agent to have
    /// rewritten its store if it was going to.
    nonisolated private static func waitForWallpaperAgent(
        until condition: @escaping @Sendable () -> Bool
    ) async throws -> Bool {
        var consecutiveSamples = 0
        for _ in 0..<32 {
            if try !runningProcessIdentifiers(named: "WallpaperAgent").isEmpty, condition() {
                consecutiveSamples += 1
                if consecutiveSamples >= 5 { return true }
            } else {
                consecutiveSamples = 0
            }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        return false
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
