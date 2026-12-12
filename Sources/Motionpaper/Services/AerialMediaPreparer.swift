import AVFoundation
import CoreImage
import CoreMedia
import CoreVideo
import CryptoKit
import Darwin
import Foundation
import ImageIO
import MotionpaperCore
import UniformTypeIdentifiers
import VideoToolbox

struct PreparedAerialMedia: Sendable {
    let itemID: UUID
    let videoURL: URL
    let previewURL: URL
    let duration: Double
    let pixelWidth: Int
    let pixelHeight: Int
    let nominalFrameRate: Double
}

enum AerialMediaPreparationPhase: String, Sendable {
    case inspecting
    case encoding
    case generatingPreview
    case validating
    case finishing
}

struct AerialMediaPreparationProgress: Sendable {
    let phase: AerialMediaPreparationPhase
    let phaseFraction: Double
    let overallFraction: Double
}

typealias AerialMediaProgressHandler = @Sendable (AerialMediaPreparationProgress) -> Void

struct AerialMediaPreparationConfiguration: Sendable {
    var maximumLongEdge = 3_840
    var proceduralWidth = Int(ProceduralSceneGeometry.canonicalSize.width)
    var proceduralHeight = Int(ProceduralSceneGeometry.canonicalSize.height)
    var proceduralFrameRate = 30
    var proceduralDuration = ProceduralSceneGeometry.loopDuration
    var previewMaximumLongEdge = 1_280

    static let production = AerialMediaPreparationConfiguration()

    /// A small-output seam intended for integration tests and codec capability checks.
    static func validation(
        width: Int = 320,
        height: Int = 180,
        frameRate: Int = 6,
        duration: Double = 0.5
    ) -> AerialMediaPreparationConfiguration {
        AerialMediaPreparationConfiguration(
            maximumLongEdge: max(width, height),
            proceduralWidth: width,
            proceduralHeight: height,
            proceduralFrameRate: frameRate,
            proceduralDuration: duration,
            previewMaximumLongEdge: max(width, height)
        )
    }
}

enum AerialMediaPreparationError: LocalizedError {
    case invalidConfiguration(String)
    case invalidWorkingDirectory
    case bookmarkResolutionFailed
    case sourceIsNotRegularFile
    case encoderUnsupported
    case readerSetupFailed(String)
    case writerSetupFailed(String)
    case encodingFailed(String)
    case renderingFailed(String)
    case previewGenerationFailed(String)
    case outputCommitFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidConfiguration(let reason):
            "The native-wallpaper preparation settings are invalid: \(reason)"
        case .invalidWorkingDirectory:
            "The selected native-wallpaper working directory is not writable."
        case .bookmarkResolutionFailed:
            "Motionpaper could not securely resolve the imported video's saved file access."
        case .sourceIsNotRegularFile:
            "The imported video is missing, unreadable, or is not a regular file."
        case .encoderUnsupported:
            "This Mac cannot create the required hvc1 HEVC Main10 native-wallpaper movie."
        case .readerSetupFailed(let reason):
            "The imported video decoder could not start: \(reason)"
        case .writerSetupFailed(let reason):
            "The native-wallpaper encoder could not start: \(reason)"
        case .encodingFailed(let reason):
            "Native-wallpaper video encoding failed: \(reason)"
        case .renderingFailed(let reason):
            "The built-in native-wallpaper animation could not be rendered: \(reason)"
        case .previewGenerationFailed(let reason):
            "The native-wallpaper preview could not be generated: \(reason)"
        case .outputCommitFailed(let reason):
            "The prepared native-wallpaper files could not be committed: \(reason)"
        }
    }
}

/// Creates self-contained media suitable for Motionpaper's opt-in native Aerial
/// integration. All decoding, rendering, encoding, and validation work runs away
/// from the main actor. Progress callbacks are delivered on that worker task.
enum AerialMediaPreparer {
    private static let proceduralGate = ProceduralAerialPreparationGate()
    private static let proceduralCache = ProceduralAerialDerivativeCache()
    private static let proceduralRendererRevision = 3

    static func prepare(
        item: WallpaperItem,
        in workingDirectory: URL,
        configuration: AerialMediaPreparationConfiguration = .production,
        progress: @escaping AerialMediaProgressHandler = { _ in }
    ) async throws -> PreparedAerialMedia {
        guard item.source.proceduralDefinition != nil else {
            return try await prepareWithoutSerialization(
                item: item,
                in: workingDirectory,
                configuration: configuration,
                progress: progress
            )
        }

        // The legacy companion and native Aerial integration can both request
        // the same procedural wallpaper during startup. VideoToolbox is already
        // internally parallel; running two complete 10-bit renders at once only
        // doubles GPU/encoder pressure and makes both transactions slower.
        let waiterID = UUID()
        let acquired = await withTaskCancellationHandler {
            await proceduralGate.acquire(waiterID: waiterID)
        } onCancel: {
            Task { await proceduralGate.cancel(waiterID: waiterID) }
        }
        guard acquired else { throw CancellationError() }

        do {
            try Task.checkCancellation()
            let cacheKey = proceduralDerivativeKey(item: item, configuration: configuration)
            if let cacheKey,
                let cached = try await proceduralCache.materialize(
                    key: cacheKey,
                    itemID: item.id,
                    in: workingDirectory,
                    maximumLongEdge: configuration.maximumLongEdge
                )
            {
                progress(
                    AerialMediaPreparationProgress(
                        phase: .finishing,
                        phaseFraction: 1,
                        overallFraction: 1
                    )
                )
                await proceduralGate.release()
                return cached
            }

            let prepared = try await prepareWithoutSerialization(
                item: item,
                in: workingDirectory,
                configuration: configuration,
                progress: progress
            )
            if let cacheKey {
                await proceduralCache.store(key: cacheKey, prepared: prepared)
            }
            await proceduralGate.release()
            return prepared
        } catch {
            await proceduralGate.release()
            throw error
        }
    }

    private static func proceduralDerivativeKey(
        item: WallpaperItem,
        configuration: AerialMediaPreparationConfiguration
    ) -> String? {
        guard let definition = item.source.proceduralDefinition else { return nil }
        let payload = ProceduralDerivativeFingerprintPayload(
            rendererRevision: proceduralRendererRevision,
            definition: ProceduralPixelContract(definition),
            maximumLongEdge: configuration.maximumLongEdge,
            proceduralWidth: configuration.proceduralWidth,
            proceduralHeight: configuration.proceduralHeight,
            proceduralFrameRate: configuration.proceduralFrameRate,
            proceduralDuration: configuration.proceduralDuration,
            previewMaximumLongEdge: configuration.previewMaximumLongEdge
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(payload) else { return nil }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func prepareWithoutSerialization(
        item: WallpaperItem,
        in workingDirectory: URL,
        configuration: AerialMediaPreparationConfiguration,
        progress: @escaping AerialMediaProgressHandler
    ) async throws -> PreparedAerialMedia {
        let preparationTask = Task.detached(priority: .userInitiated) {
            let worker = AerialMediaPreparationWorker(
                item: item,
                workingDirectory: workingDirectory,
                configuration: configuration,
                progress: progress
            )
            return try await worker.prepare()
        }
        return try await withTaskCancellationHandler {
            try await preparationTask.value
        } onCancel: {
            preparationTask.cancel()
        }
    }
}

private struct ProceduralDerivativeFingerprintPayload: Encodable {
    let rendererRevision: Int
    let definition: ProceduralPixelContract
    let maximumLongEdge: Int
    let proceduralWidth: Int
    let proceduralHeight: Int
    let proceduralFrameRate: Int
    let proceduralDuration: Double
    let previewMaximumLongEdge: Int
}

/// Canonical media pixels deliberately exclude editor-only field UUIDs and
/// wallpaper library metadata. Equivalent definitions can therefore share one
/// movie even after duplicate/rename operations.
struct ProceduralPixelContract: Encodable {
    struct Field: Encodable {
        let color: ProceduralRGBA
        let spread: Double
    }

    let background: ProceduralRGBA
    let fields: [Field]
    let motionSpeed: Double
    let motionAmount: Double
    let fieldScale: Double
    let motionSeed: UInt64
    let motionStyle: ProceduralMotionStyle

    init(_ proposedDefinition: ProceduralGradientDefinition) {
        let definition = proposedDefinition.repaired()
        background = definition.background
        fields = definition.fields.map {
            Field(color: $0.effectiveColor, spread: $0.spread)
        }
        motionSpeed = definition.motionSpeed
        motionAmount = definition.motionAmount
        fieldScale = definition.fieldScale
        motionSeed = definition.motionSeed
        motionStyle = definition.motionStyle
    }
}

/// A cancellation-aware FIFO used only for procedural encodes. An actor method
/// that simply awaited the encoder would be reentrant, so it would not actually
/// serialize competing native and compatibility renders.
private actor ProceduralAerialPreparationGate {
    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<Bool, Never>
    }

    private var isOccupied = false
    private var activeWaiterID: UUID?
    private var waiters: [Waiter] = []
    private var cancelledBeforeRegistration: Set<UUID> = []

    func acquire(waiterID: UUID) async -> Bool {
        guard cancelledBeforeRegistration.remove(waiterID) == nil,
            !Task.isCancelled
        else { return false }
        if !isOccupied {
            isOccupied = true
            activeWaiterID = waiterID
            return true
        }
        return await withCheckedContinuation { continuation in
            guard !Task.isCancelled else {
                continuation.resume(returning: false)
                return
            }
            waiters.append(Waiter(id: waiterID, continuation: continuation))
        }
    }

    func cancel(waiterID: UUID) {
        if let index = waiters.firstIndex(where: { $0.id == waiterID }) {
            let waiter = waiters.remove(at: index)
            waiter.continuation.resume(returning: false)
        } else if activeWaiterID != waiterID {
            // Cancellation handlers can reach this actor just before the
            // operation registers its continuation. Remember that exact ID so
            // acquire cannot subsequently enqueue a canceled task for the
            // duration of the current long encode.
            cancelledBeforeRegistration.insert(waiterID)
        }
    }

    func release() {
        if waiters.isEmpty {
            isOccupied = false
            activeWaiterID = nil
        } else {
            let waiter = waiters.removeFirst()
            activeWaiterID = waiter.id
            waiter.continuation.resume(returning: true)
        }
    }
}

/// Keeps the most recently rendered procedural movie alive for this process so
/// native Aerial and the legacy screen-saver companion consume one validated
/// derivative. Materialization uses hard links on the normal APFS layout and a
/// copy fallback across volumes; callers still receive private paths in their
/// own already-validated working directories.
private actor ProceduralAerialDerivativeCache {
    private struct Entry {
        let videoURL: URL
        let previewURL: URL
    }

    private static let ownershipMarkerName = ".motionpaper-procedural-cache-v1"
    private static let ownershipMarkerContents = Data(
        "io.github.fourluckynikita.motionpaper.procedural-cache-v1".utf8
    )
    private static let directoryPrefix = "Motionpaper-Procedural-"

    private let rootURL: URL?
    private var entries: [String: Entry] = [:]
    private let fileManager = FileManager.default

    init() {
        let temporaryDirectory = FileManager.default.temporaryDirectory
        Self.reclaimDeadOwnerCaches(in: temporaryDirectory)
        let proposedRoot = FileManager.default.temporaryDirectory.appendingPathComponent(
            "\(Self.directoryPrefix)\(ProcessInfo.processInfo.processIdentifier)-\(UUID().uuidString)",
            isDirectory: true
        )
        do {
            try FileManager.default.createDirectory(
                at: proposedRoot,
                withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700]
            )
            let marker = proposedRoot.appendingPathComponent(Self.ownershipMarkerName)
            try Self.ownershipMarkerContents.write(to: marker, options: .atomic)
            rootURL = proposedRoot
        } catch {
            rootURL = nil
        }
    }

    deinit {
        guard let rootURL else { return }
        guard Self.isOwnedCacheDirectory(rootURL) else { return }
        try? FileManager.default.removeItem(at: rootURL)
    }

    func materialize(
        key: String,
        itemID: UUID,
        in workingDirectory: URL,
        maximumLongEdge: Int
    ) async throws -> PreparedAerialMedia? {
        try Task.checkCancellation()
        guard let entry = entries[key] else { return nil }
        guard entryIsUsable(entry) else {
            try? fileManager.removeItem(at: entry.videoURL)
            try? fileManager.removeItem(at: entry.previewURL)
            entries.removeValue(forKey: key)
            return nil
        }

        do {
            try prepareWorkingDirectory(workingDirectory)
        } catch {
            // Let the regular worker produce the public invalid-directory error.
            return nil
        }

        let token = UUID().uuidString.lowercased()
        let videoURL = workingDirectory.appendingPathComponent(
            "Motionpaper-Aerial-\(token).mov"
        )
        let previewURL = workingDirectory.appendingPathComponent(
            "Motionpaper-Aerial-\(token).png"
        )
        do {
            try linkOrCopy(entry.videoURL, to: videoURL)
            try linkOrCopy(entry.previewURL, to: previewURL)
            try Task.checkCancellation()
            let validation = try await AerialMediaValidator.validate(
                videoURL: videoURL,
                previewURL: previewURL,
                maximumLongEdge: maximumLongEdge
            )
            return PreparedAerialMedia(
                itemID: itemID,
                videoURL: videoURL,
                previewURL: previewURL,
                duration: validation.duration,
                pixelWidth: validation.pixelWidth,
                pixelHeight: validation.pixelHeight,
                nominalFrameRate: validation.nominalFrameRate
            )
        } catch {
            try? fileManager.removeItem(at: videoURL)
            try? fileManager.removeItem(at: previewURL)
            if error is CancellationError { throw error }
            try? fileManager.removeItem(at: entry.videoURL)
            try? fileManager.removeItem(at: entry.previewURL)
            entries.removeValue(forKey: key)
            return nil
        }
    }

    func store(key: String, prepared: PreparedAerialMedia) {
        guard let rootURL else { return }
        let cachedVideo = rootURL.appendingPathComponent("\(key).mov")
        let cachedPreview = rootURL.appendingPathComponent("\(key).png")
        do {
            // A previous interrupted store may have left only one sibling and
            // no dictionary entry. These exact paths live beneath our random,
            // mode-0700 root and are safe to replace.
            try? fileManager.removeItem(at: cachedVideo)
            try? fileManager.removeItem(at: cachedPreview)
            entries.removeValue(forKey: key)
            try linkOrCopy(prepared.videoURL, to: cachedVideo)
            try linkOrCopy(prepared.previewURL, to: cachedPreview)
            let entry = Entry(
                videoURL: cachedVideo,
                previewURL: cachedPreview
            )
            guard entryIsUsable(entry) else { throw CocoaError(.fileReadCorruptFile) }

            let oldEntries = entries
            entries = [key: entry]
            for (oldKey, oldEntry) in oldEntries where oldKey != key {
                try? fileManager.removeItem(at: oldEntry.videoURL)
                try? fileManager.removeItem(at: oldEntry.previewURL)
            }
        } catch {
            try? fileManager.removeItem(at: cachedVideo)
            try? fileManager.removeItem(at: cachedPreview)
        }
    }

    private func prepareWorkingDirectory(_ url: URL) throws {
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        let values = try url.resourceValues(forKeys: [
            .isDirectoryKey, .isSymbolicLinkKey, .isWritableKey,
        ])
        guard values.isDirectory == true,
            values.isSymbolicLink != true,
            values.isWritable != false
        else { throw AerialMediaPreparationError.invalidWorkingDirectory }
    }

    private func entryIsUsable(_ entry: Entry) -> Bool {
        [entry.videoURL, entry.previewURL].allSatisfy { url in
            guard
                let values = try? url.resourceValues(forKeys: [
                    .isRegularFileKey, .isSymbolicLinkKey, .isReadableKey, .fileSizeKey,
                ])
            else { return false }
            return values.isRegularFile == true
                && values.isSymbolicLink != true
                && values.isReadable != false
                && (values.fileSize ?? 0) > 0
        }
    }

    private func linkOrCopy(_ source: URL, to destination: URL) throws {
        do {
            try fileManager.linkItem(at: source, to: destination)
        } catch {
            try fileManager.copyItem(at: source, to: destination)
        }
    }

    /// Static actors are not guaranteed to deinitialize at normal process
    /// exit. Reclaim only an exact marker-owned directory whose recorded PID no
    /// longer exists; PID reuse intentionally leaves an old directory alone.
    private static func reclaimDeadOwnerCaches(in temporaryDirectory: URL) {
        let fileManager = FileManager.default
        guard
            let contents = try? fileManager.contentsOfDirectory(
                at: temporaryDirectory,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles]
            )
        else { return }

        for url in contents {
            let name = url.lastPathComponent
            guard name.hasPrefix(directoryPrefix) else { continue }
            let suffix = name.dropFirst(directoryPrefix.count)
            let parts = suffix.split(separator: "-", maxSplits: 1)
            guard parts.count == 2,
                let ownerPID = Int32(parts[0]),
                UUID(uuidString: String(parts[1])) != nil,
                ownerPID != getpid()
            else { continue }

            errno = 0
            let processIsAlive = Darwin.kill(ownerPID, 0) == 0 || errno == EPERM
            guard !processIsAlive, errno == ESRCH,
                isOwnedCacheDirectory(url)
            else { continue }
            try? fileManager.removeItem(at: url)
        }
    }

    private static func isOwnedCacheDirectory(_ url: URL) -> Bool {
        let fileManager = FileManager.default
        guard
            let directoryValues = try? url.resourceValues(forKeys: [
                .isDirectoryKey, .isSymbolicLinkKey,
            ]),
            directoryValues.isDirectory == true,
            directoryValues.isSymbolicLink != true,
            let attributes = try? fileManager.attributesOfItem(atPath: url.path),
            let owner = attributes[.ownerAccountID] as? NSNumber,
            owner.uint32Value == getuid()
        else { return false }

        let marker = url.appendingPathComponent(ownershipMarkerName)
        guard
            let markerValues = try? marker.resourceValues(forKeys: [
                .isRegularFileKey, .isSymbolicLinkKey,
            ]),
            markerValues.isRegularFile == true,
            markerValues.isSymbolicLink != true,
            let contents = try? Data(contentsOf: marker)
        else { return false }
        return contents == ownershipMarkerContents
    }
}

private final class AerialMediaPreparationWorker {
    private let item: WallpaperItem
    private let workingDirectory: URL
    private let configuration: AerialMediaPreparationConfiguration
    private let progress: AerialMediaProgressHandler
    private let fileManager = FileManager.default
    private let proceduralWorkspace = ProceduralSceneRenderWorkspace()
    private var lastReportedOverallProgress = -1.0

    init(
        item: WallpaperItem,
        workingDirectory: URL,
        configuration: AerialMediaPreparationConfiguration,
        progress: @escaping AerialMediaProgressHandler
    ) {
        self.item = item
        self.workingDirectory = workingDirectory
        self.configuration = configuration
        self.progress = progress
    }

    func prepare() async throws -> PreparedAerialMedia {
        try validateConfiguration()
        try prepareWorkingDirectory()
        try Task.checkCancellation()

        let token = UUID().uuidString.lowercased()
        let temporaryVideoURL = workingDirectory.appendingPathComponent(".motionpaper-\(token).encoding.mov")
        let temporaryPreviewURL = workingDirectory.appendingPathComponent(".motionpaper-\(token).preview.png")
        let finalVideoURL = workingDirectory.appendingPathComponent("Motionpaper-Aerial-\(token).mov")
        let finalPreviewURL = workingDirectory.appendingPathComponent("Motionpaper-Aerial-\(token).png")
        var committed = false
        defer {
            if !committed {
                try? fileManager.removeItem(at: temporaryVideoURL)
                try? fileManager.removeItem(at: temporaryPreviewURL)
                try? fileManager.removeItem(at: finalVideoURL)
                try? fileManager.removeItem(at: finalPreviewURL)
            }
        }

        report(.inspecting, phaseFraction: 0, overallFraction: 0, force: true)
        switch item.source {
        case .video(let reference):
            try await transcodeImportedVideo(reference, to: temporaryVideoURL)
        case .procedural(let scene):
            report(.inspecting, phaseFraction: 1, overallFraction: 0.05, force: true)
            try await renderProceduralGradient(scene.definition, to: temporaryVideoURL)
        case .customGradient(let definition):
            report(.inspecting, phaseFraction: 1, overallFraction: 0.05, force: true)
            try await renderProceduralGradient(definition, to: temporaryVideoURL)
        }

        try Task.checkCancellation()
        report(.generatingPreview, phaseFraction: 0, overallFraction: 0.88, force: true)
        try await generatePreview(from: temporaryVideoURL, to: temporaryPreviewURL)
        report(.generatingPreview, phaseFraction: 1, overallFraction: 0.94, force: true)

        try Task.checkCancellation()
        report(.validating, phaseFraction: 0, overallFraction: 0.94, force: true)
        let validation: AerialMediaValidationReport
        do {
            validation = try await AerialMediaValidator.validate(
                videoURL: temporaryVideoURL,
                previewURL: temporaryPreviewURL,
                maximumLongEdge: configuration.maximumLongEdge
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw AerialMediaPreparationError.encodingFailed(error.localizedDescription)
        }
        report(.validating, phaseFraction: 1, overallFraction: 0.99, force: true)

        try Task.checkCancellation()
        report(.finishing, phaseFraction: 0, overallFraction: 0.99, force: true)
        do {
            try fileManager.moveItem(at: temporaryVideoURL, to: finalVideoURL)
            try fileManager.moveItem(at: temporaryPreviewURL, to: finalPreviewURL)
        } catch {
            throw AerialMediaPreparationError.outputCommitFailed(error.localizedDescription)
        }
        committed = true
        report(.finishing, phaseFraction: 1, overallFraction: 1, force: true)

        return PreparedAerialMedia(
            itemID: item.id,
            videoURL: finalVideoURL,
            previewURL: finalPreviewURL,
            duration: validation.duration,
            pixelWidth: validation.pixelWidth,
            pixelHeight: validation.pixelHeight,
            nominalFrameRate: validation.nominalFrameRate
        )
    }

    private func transcodeImportedVideo(_ reference: VideoReference, to destination: URL) async throws {
        let access = try resolve(reference)
        defer { withExtendedLifetime(access) {} }
        let sourceURL = access.url
        let values = try? sourceURL.resourceValues(forKeys: [.isRegularFileKey, .isReadableKey])
        guard values?.isRegularFile == true, values?.isReadable != false else {
            throw AerialMediaPreparationError.sourceIsNotRegularFile
        }

        let inspected = try await VideoInspector.inspect(sourceURL)
        try Task.checkCancellation()
        report(.inspecting, phaseFraction: 1, overallFraction: 0.05, force: true)

        let asset = AVURLAsset(
            url: sourceURL,
            options: [AVURLAssetPreferPreciseDurationAndTimingKey: true]
        )
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard let track = tracks.first else { throw VideoInspectionError.noVideoTrack }
        let (naturalSize, preferredTransform, nominalFrameRate, minimumFrameDuration) = try await track.load(
            .naturalSize,
            .preferredTransform,
            .nominalFrameRate,
            .minFrameDuration
        )
        let duration = CMTime(seconds: inspected.metadata.duration, preferredTimescale: 600)
        let displayBounds = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform).standardized
        let targetSize = try targetPixelSize(for: displayBounds.size)
        let frameDuration = normalizedFrameDuration(
            nominalFrameRate: Double(nominalFrameRate),
            minimumFrameDuration: minimumFrameDuration
        )
        let frameRate = max(1, Int((1 / frameDuration.seconds).rounded()))
        let videoComposition = try makeVideoComposition(
            track: track,
            naturalSize: naturalSize,
            preferredTransform: preferredTransform,
            displayBounds: displayBounds,
            targetSize: targetSize,
            duration: duration,
            frameDuration: frameDuration
        )

        let reader: AVAssetReader
        do {
            reader = try AVAssetReader(asset: asset)
        } catch {
            throw AerialMediaPreparationError.readerSetupFailed(error.localizedDescription)
        }
        let readerOutput = AVAssetReaderVideoCompositionOutput(
            videoTracks: [track],
            videoSettings: [
                kCVPixelBufferPixelFormatTypeKey as String:
                    kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
            ]
        )
        readerOutput.videoComposition = videoComposition
        readerOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(readerOutput) else {
            throw AerialMediaPreparationError.readerSetupFailed("the transformed video output is unsupported")
        }
        reader.add(readerOutput)

        let writerContext = try makeWriter(
            destination: destination,
            width: Int(targetSize.width),
            height: Int(targetSize.height),
            frameRate: frameRate
        )
        guard writerContext.writer.startWriting() else {
            throw AerialMediaPreparationError.writerSetupFailed(writerFailureReason(writerContext.writer))
        }
        guard reader.startReading() else {
            writerContext.writer.cancelWriting()
            throw AerialMediaPreparationError.readerSetupFailed(reader.error?.localizedDescription ?? "unknown error")
        }
        defer {
            if reader.status == .reading {
                reader.cancelReading()
            }
            if writerContext.writer.status == .writing {
                writerContext.writer.cancelWriting()
            }
        }

        var didStartSession = false
        var sourceStartTime = CMTime.zero
        var lastSampleEndTime = CMTime.zero
        var appendedSamples = 0
        while let sample = readerOutput.copyNextSampleBuffer() {
            try Task.checkCancellation()
            let presentationTime = CMSampleBufferGetPresentationTimeStamp(sample)
            guard presentationTime.isNumeric else {
                throw AerialMediaPreparationError.encodingFailed("a decoded frame has no presentation timestamp")
            }
            if !didStartSession {
                sourceStartTime = presentationTime
                writerContext.writer.startSession(atSourceTime: sourceStartTime)
                didStartSession = true
            }
            try waitUntilReady(writerContext.input, writer: writerContext.writer)
            guard writerContext.input.append(sample) else {
                throw AerialMediaPreparationError.encodingFailed(writerFailureReason(writerContext.writer))
            }
            appendedSamples += 1
            let sampleDuration = CMSampleBufferGetDuration(sample)
            // Video-composition outputs can omit duration. Ending exactly at the final PTS
            // makes AVAssetWriter mark that frame as discard, so infer one output-frame span.
            let effectiveSampleDuration =
                sampleDuration.isNumeric && CMTimeCompare(sampleDuration, .zero) > 0
                ? sampleDuration
                : frameDuration
            lastSampleEndTime = CMTimeAdd(presentationTime, effectiveSampleDuration)
            let elapsed = max(0, CMTimeSubtract(presentationTime, sourceStartTime).seconds)
            let fraction = min(1, elapsed / max(duration.seconds, 0.001))
            report(
                .encoding,
                phaseFraction: fraction,
                overallFraction: 0.05 + fraction * 0.83
            )
        }

        guard reader.status == .completed else {
            throw AerialMediaPreparationError.encodingFailed(
                reader.error?.localizedDescription ?? "the source reader stopped before completion"
            )
        }
        guard didStartSession, appendedSamples > 0 else {
            throw AerialMediaPreparationError.encodingFailed("the source contains no decodable frames")
        }
        if CMTimeCompare(lastSampleEndTime, sourceStartTime) > 0 {
            writerContext.writer.endSession(atSourceTime: lastSampleEndTime)
        }
        try finish(writerContext)
        report(.encoding, phaseFraction: 1, overallFraction: 0.88, force: true)
    }

    private func renderProceduralGradient(
        _ proposedDefinition: ProceduralGradientDefinition,
        to destination: URL
    ) async throws {
        let definition = proposedDefinition.repaired()
        let width = evenFloor(configuration.proceduralWidth)
        let height = evenFloor(configuration.proceduralHeight)
        let frameRate = configuration.proceduralFrameRate
        // Encode one mathematically complete loop. Apple owns playback rate on
        // the native surface, so changing the movie duration is the only way to
        // preserve the definition's tempo and a seamless endpoint there.
        let renderedDuration = configuration.proceduralDuration / definition.motionSpeed
        guard renderedDuration.isFinite,
            renderedDuration >= 2 / Double(frameRate),
            renderedDuration <= 300
        else {
            throw AerialMediaPreparationError.invalidConfiguration(
                "the speed-adjusted loop duration is out of range"
            )
        }
        let frameCount = max(2, Int((renderedDuration * Double(frameRate)).rounded()))
        let writerContext = try makeWriter(
            destination: destination,
            width: width,
            height: height,
            frameRate: frameRate
        )
        let pixelBufferAttributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: writerContext.input,
            sourcePixelBufferAttributes: pixelBufferAttributes
        )
        guard writerContext.writer.startWriting() else {
            throw AerialMediaPreparationError.writerSetupFailed(writerFailureReason(writerContext.writer))
        }
        writerContext.writer.startSession(atSourceTime: .zero)
        defer {
            if writerContext.writer.status == .writing {
                writerContext.writer.cancelWriting()
            }
        }
        guard let pool = adaptor.pixelBufferPool else {
            throw AerialMediaPreparationError.encoderUnsupported
        }

        let context = CIContext(
            options: [
                .cacheIntermediates: false,
                .useSoftwareRenderer: false,
            ]
        )
        guard let colorSpace = CGColorSpace(name: CGColorSpace.itur_709) else {
            throw AerialMediaPreparationError.renderingFailed("the ITU-R BT.709 color space is unavailable")
        }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)

        for frameIndex in 0..<frameCount {
            try Task.checkCancellation()
            try waitUntilReady(writerContext.input, writer: writerContext.writer)
            var pixelBuffer: CVPixelBuffer?
            let allocationStatus = CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBuffer)
            guard allocationStatus == kCVReturnSuccess, let pixelBuffer else {
                throw AerialMediaPreparationError.renderingFailed(
                    "the encoder pixel-buffer pool returned \(allocationStatus)"
                )
            }

            let phase = Double(frameIndex) / Double(frameCount) * 2 * Double.pi
            let image: CIImage
            do {
                image = try ProceduralSceneImageRenderer.frame(
                    definition: definition,
                    phase: phase,
                    bounds: bounds,
                    workspace: proceduralWorkspace
                )
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw AerialMediaPreparationError.renderingFailed(error.localizedDescription)
            }
            context.render(image, to: pixelBuffer, bounds: bounds, colorSpace: colorSpace)
            let presentationTime = CMTime(value: Int64(frameIndex), timescale: Int32(frameRate))
            guard adaptor.append(pixelBuffer, withPresentationTime: presentationTime) else {
                throw AerialMediaPreparationError.encodingFailed(writerFailureReason(writerContext.writer))
            }

            let fraction = Double(frameIndex + 1) / Double(frameCount)
            report(
                .encoding,
                phaseFraction: fraction,
                overallFraction: 0.05 + fraction * 0.83
            )
        }

        let duration = CMTime(value: Int64(frameCount), timescale: Int32(frameRate))
        writerContext.writer.endSession(atSourceTime: duration)
        try finish(writerContext)
        report(.encoding, phaseFraction: 1, overallFraction: 0.88, force: true)
    }

    private func makeVideoComposition(
        track: AVAssetTrack,
        naturalSize: CGSize,
        preferredTransform: CGAffineTransform,
        displayBounds: CGRect,
        targetSize: CGSize,
        duration: CMTime,
        frameDuration: CMTime
    ) throws -> AVMutableVideoComposition {
        guard displayBounds.width > 0, displayBounds.height > 0 else {
            throw AerialMediaPreparationError.readerSetupFailed("the transformed video dimensions are empty")
        }
        let composition = AVMutableVideoComposition()
        composition.renderSize = targetSize
        composition.frameDuration = frameDuration

        let normalize = CGAffineTransform(
            translationX: -displayBounds.minX,
            y: -displayBounds.minY
        )
        let availableScale = min(
            targetSize.width / displayBounds.width,
            targetSize.height / displayBounds.height
        )
        var transform =
            preferredTransform
            .concatenating(normalize)
            .concatenating(CGAffineTransform(scaleX: availableScale, y: availableScale))
        let transformedBounds = CGRect(origin: .zero, size: naturalSize).applying(transform).standardized
        transform = transform.concatenating(
            CGAffineTransform(
                translationX: (targetSize.width - transformedBounds.width) / 2 - transformedBounds.minX,
                y: (targetSize.height - transformedBounds.height) / 2 - transformedBounds.minY
            )
        )

        let layerInstruction = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        layerInstruction.setTransform(transform, at: .zero)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: duration)
        instruction.backgroundColor = CGColor(red: 0, green: 0, blue: 0, alpha: 1)
        instruction.layerInstructions = [layerInstruction]
        composition.instructions = [instruction]
        return composition
    }

    private func makeWriter(
        destination: URL,
        width: Int,
        height: Int,
        frameRate: Int
    ) throws -> VideoWriterContext {
        let writer: AVAssetWriter
        do {
            writer = try AVAssetWriter(outputURL: destination, fileType: .mov)
        } catch {
            throw AerialMediaPreparationError.writerSetupFailed(error.localizedDescription)
        }

        let bitsPerSecond = max(
            1_000_000,
            min(80_000_000, Int(Double(width * height * frameRate) * 0.22))
        )
        let outputSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main10_AutoLevel as String,
                AVVideoAverageBitRateKey: bitsPerSecond,
                AVVideoExpectedSourceFrameRateKey: frameRate,
                kVTCompressionPropertyKey_AllowTemporalCompression as String: true,
                kVTCompressionPropertyKey_BaseLayerFrameRate as String: max(
                    1.0,
                    Double(frameRate) / 2.0
                ),
                AVVideoMaxKeyFrameIntervalKey: frameRate,
                AVVideoMaxKeyFrameIntervalDurationKey: 1.0,
                AVVideoAllowFrameReorderingKey: false,
            ],
        ]
        guard writer.canApply(outputSettings: outputSettings, forMediaType: .video) else {
            throw AerialMediaPreparationError.encoderUnsupported
        }

        let input = AVAssetWriterInput(mediaType: .video, outputSettings: outputSettings)
        input.expectsMediaDataInRealTime = false
        input.transform = .identity
        guard writer.canAdd(input) else {
            throw AerialMediaPreparationError.encoderUnsupported
        }
        writer.add(input)
        writer.movieFragmentInterval = .invalid
        writer.movieTimeScale = 600
        return VideoWriterContext(writer: writer, input: input)
    }

    private func finish(_ context: VideoWriterContext) throws {
        context.input.markAsFinished()
        let completion = DispatchSemaphore(value: 0)
        context.writer.finishWriting {
            completion.signal()
        }
        while completion.wait(timeout: .now() + 0.05) == .timedOut {
            if Task.isCancelled {
                context.writer.cancelWriting()
                throw CancellationError()
            }
        }
        guard context.writer.status == .completed else {
            throw AerialMediaPreparationError.encodingFailed(writerFailureReason(context.writer))
        }
    }

    private func waitUntilReady(_ input: AVAssetWriterInput, writer: AVAssetWriter) throws {
        while !input.isReadyForMoreMediaData {
            try Task.checkCancellation()
            guard writer.status == .writing else {
                throw AerialMediaPreparationError.encodingFailed(writerFailureReason(writer))
            }
            Thread.sleep(forTimeInterval: 0.002)
        }
    }

    private func generatePreview(from videoURL: URL, to previewURL: URL) async throws {
        let asset = AVURLAsset(url: videoURL)
        let duration: CMTime
        do {
            duration = try await asset.load(.duration)
        } catch {
            throw AerialMediaPreparationError.previewGenerationFailed(error.localizedDescription)
        }
        try Task.checkCancellation()

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(
            width: configuration.previewMaximumLongEdge,
            height: configuration.previewMaximumLongEdge
        )
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.1, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.1, preferredTimescale: 600)
        let requestedSeconds = min(1, max(0, duration.seconds * 0.12))
        let cancellationBox = UncheckedSendableBox(generator)
        let image: CGImage
        do {
            image = try await withTaskCancellationHandler {
                try await generator.image(
                    at: CMTime(seconds: requestedSeconds, preferredTimescale: 600)
                ).image
            } onCancel: {
                cancellationBox.value.cancelAllCGImageGeneration()
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw AerialMediaPreparationError.previewGenerationFailed(error.localizedDescription)
        }

        guard
            let destination = CGImageDestinationCreateWithURL(
                previewURL as CFURL,
                UTType.png.identifier as CFString,
                1,
                nil
            )
        else {
            throw AerialMediaPreparationError.previewGenerationFailed("a PNG destination could not be created")
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw AerialMediaPreparationError.previewGenerationFailed("the PNG encoder did not finish")
        }
    }

    private func resolve(_ reference: VideoReference) throws -> ResolvedFile {
        guard let bookmark = reference.bookmark else {
            return ResolvedFile(
                url: URL(fileURLWithPath: reference.originalPath).standardizedFileURL,
                isStale: false
            )
        }
        var stale = false
        do {
            let url = try URL(
                resolvingBookmarkData: bookmark,
                options: [.withSecurityScope, .withoutUI],
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            )
            return ResolvedFile(url: url.standardizedFileURL, isStale: stale)
        } catch {
            throw AerialMediaPreparationError.bookmarkResolutionFailed
        }
    }

    private func targetPixelSize(for displaySize: CGSize) throws -> CGSize {
        let width = abs(displaySize.width)
        let height = abs(displaySize.height)
        guard width >= 2, height >= 2, width.isFinite, height.isFinite else {
            throw AerialMediaPreparationError.readerSetupFailed("the transformed video dimensions are invalid")
        }
        let scale = min(1, CGFloat(configuration.maximumLongEdge) / max(width, height))
        let targetWidth = evenFloor(Int(floor(width * scale)))
        let targetHeight = evenFloor(Int(floor(height * scale)))
        guard targetWidth >= 2, targetHeight >= 2 else {
            throw AerialMediaPreparationError.readerSetupFailed("the transformed video is too small")
        }
        return CGSize(width: targetWidth, height: targetHeight)
    }

    private func normalizedFrameDuration(
        nominalFrameRate: Double,
        minimumFrameDuration: CMTime
    ) -> CMTime {
        if minimumFrameDuration.isNumeric {
            let seconds = minimumFrameDuration.seconds
            if seconds >= 1 / 60.0, seconds <= 0.5 {
                return minimumFrameDuration
            }
        }
        let frameRate = min(60, max(2, nominalFrameRate.isFinite ? nominalFrameRate : 30))
        return CMTime(seconds: 1 / frameRate, preferredTimescale: 60_000)
    }

    private func prepareWorkingDirectory() throws {
        do {
            try fileManager.createDirectory(
                at: workingDirectory,
                withIntermediateDirectories: true,
                attributes: nil
            )
            let values = try workingDirectory.resourceValues(forKeys: [.isDirectoryKey, .isWritableKey])
            guard values.isDirectory == true, values.isWritable != false else {
                throw AerialMediaPreparationError.invalidWorkingDirectory
            }
        } catch let error as AerialMediaPreparationError {
            throw error
        } catch {
            throw AerialMediaPreparationError.invalidWorkingDirectory
        }
    }

    private func validateConfiguration() throws {
        guard configuration.maximumLongEdge >= 2,
            configuration.maximumLongEdge <= 7_680,
            configuration.proceduralWidth >= 2,
            configuration.proceduralHeight >= 2,
            configuration.proceduralWidth <= configuration.maximumLongEdge,
            configuration.proceduralHeight <= configuration.maximumLongEdge
        else {
            throw AerialMediaPreparationError.invalidConfiguration("the pixel dimensions are out of range")
        }
        guard (2...60).contains(configuration.proceduralFrameRate) else {
            throw AerialMediaPreparationError.invalidConfiguration("the frame rate must be between 2 and 60 fps")
        }
        guard configuration.proceduralDuration.isFinite,
            configuration.proceduralDuration >= 2 / Double(configuration.proceduralFrameRate),
            configuration.proceduralDuration <= 300
        else {
            throw AerialMediaPreparationError.invalidConfiguration("the loop duration is out of range")
        }
        guard configuration.previewMaximumLongEdge >= 64,
            configuration.previewMaximumLongEdge <= configuration.maximumLongEdge
        else {
            throw AerialMediaPreparationError.invalidConfiguration("the preview dimensions are out of range")
        }
    }

    private func report(
        _ phase: AerialMediaPreparationPhase,
        phaseFraction: Double,
        overallFraction: Double,
        force: Bool = false
    ) {
        let clampedOverall = min(1, max(0, overallFraction))
        guard force || clampedOverall - lastReportedOverallProgress >= 0.005 else { return }
        lastReportedOverallProgress = clampedOverall
        progress(
            AerialMediaPreparationProgress(
                phase: phase,
                phaseFraction: min(1, max(0, phaseFraction)),
                overallFraction: clampedOverall
            )
        )
    }

    private func writerFailureReason(_ writer: AVAssetWriter) -> String {
        writer.error?.localizedDescription ?? "the HEVC writer entered state \(writer.status.rawValue)"
    }

    private func evenFloor(_ value: Int) -> Int {
        value - value % 2
    }

}

private struct VideoWriterContext {
    let writer: AVAssetWriter
    let input: AVAssetWriterInput
}

private final class UncheckedSendableBox<Value>: @unchecked Sendable {
    let value: Value

    init(_ value: Value) {
        self.value = value
    }
}
