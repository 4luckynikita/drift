import AVFoundation
import CoreMedia
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct AerialMediaValidationReport: Sendable {
    let duration: Double
    let pixelWidth: Int
    let pixelHeight: Int
    let nominalFrameRate: Double
    let maximumKeyFrameInterval: Double
    let videoSampleCount: Int
    let maximumTemporalLevel: Int
    let hasTemporalSubLayerAccess: Bool
}

enum AerialMediaValidationError: LocalizedError {
    case missingFile(String)
    case invalidMovie(String)
    case invalidPreview(String)

    var errorDescription: String? {
        switch self {
        case .missingFile(let name):
            "The prepared Aerial \(name) is missing or is not a regular file."
        case .invalidMovie(let reason):
            "The prepared Aerial movie failed validation: \(reason)"
        case .invalidPreview(let reason):
            "The prepared Aerial preview failed validation: \(reason)"
        }
    }
}

/// Performs a second, compressed-sample-level inspection of media before any
/// native-wallpaper integration is allowed to consume it.
enum AerialMediaValidator {
    static func validate(
        videoURL: URL,
        previewURL: URL,
        maximumLongEdge: Int,
        permittedKeyFrameInterval: Double = 1.55
    ) async throws -> AerialMediaValidationReport {
        let validationTask = Task.detached(priority: .utility) {
            try await validateOffMainActor(
                videoURL: videoURL,
                previewURL: previewURL,
                maximumLongEdge: maximumLongEdge,
                permittedKeyFrameInterval: permittedKeyFrameInterval
            )
        }
        return try await withTaskCancellationHandler {
            try await validationTask.value
        } onCancel: {
            validationTask.cancel()
        }
    }

    private static func validateOffMainActor(
        videoURL: URL,
        previewURL: URL,
        maximumLongEdge: Int,
        permittedKeyFrameInterval: Double
    ) async throws -> AerialMediaValidationReport {
        try Task.checkCancellation()
        try requireRegularFile(at: videoURL, name: "movie")
        try requireRegularFile(at: previewURL, name: "preview")

        let asset = AVURLAsset(
            url: videoURL,
            options: [AVURLAssetPreferPreciseDurationAndTimingKey: true]
        )
        let (isPlayable, hasProtectedContent, duration) = try await asset.load(
            .isPlayable,
            .hasProtectedContent,
            .duration
        )
        guard isPlayable, !hasProtectedContent, duration.isNumeric, duration.seconds > 0 else {
            throw AerialMediaValidationError.invalidMovie("the asset is not an unprotected, playable movie")
        }

        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        guard videoTracks.count == 1, let videoTrack = videoTracks.first else {
            throw AerialMediaValidationError.invalidMovie("exactly one video track is required")
        }
        guard audioTracks.isEmpty else {
            throw AerialMediaValidationError.invalidMovie("audio tracks are not permitted")
        }

        let (naturalSize, preferredTransform, nominalFrameRate, formatDescriptions) = try await videoTrack.load(
            .naturalSize,
            .preferredTransform,
            .nominalFrameRate,
            .formatDescriptions
        )
        let displayBounds = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform).standardized
        let width = Int(abs(displayBounds.width).rounded())
        let height = Int(abs(displayBounds.height).rounded())
        guard width >= 2, height >= 2, max(width, height) <= maximumLongEdge else {
            throw AerialMediaValidationError.invalidMovie(
                "the display dimensions \(width)×\(height) exceed the preparation limits"
            )
        }
        guard let formatDescription = formatDescriptions.first else {
            throw AerialMediaValidationError.invalidMovie("the video track has no format description")
        }
        guard CMFormatDescriptionGetMediaSubType(formatDescription) == kCMVideoCodecType_HEVC else {
            throw AerialMediaValidationError.invalidMovie("the video sample entry is not hvc1 HEVC")
        }
        guard isMain10HEVC(formatDescription) else {
            throw AerialMediaValidationError.invalidMovie("the HEVC track is not Main10 10-bit video")
        }

        let sampleReport = try inspectSamples(
            asset: asset,
            track: videoTrack,
            permittedKeyFrameInterval: permittedKeyFrameInterval
        )
        try validatePreview(at: previewURL)

        return AerialMediaValidationReport(
            duration: duration.seconds,
            pixelWidth: width,
            pixelHeight: height,
            nominalFrameRate: Double(nominalFrameRate),
            maximumKeyFrameInterval: sampleReport.maximumKeyFrameInterval,
            videoSampleCount: sampleReport.sampleCount,
            maximumTemporalLevel: sampleReport.maximumTemporalLevel,
            hasTemporalSubLayerAccess: sampleReport.hasTemporalSubLayerAccess
        )
    }

    private static func inspectSamples(
        asset: AVAsset,
        track: AVAssetTrack,
        permittedKeyFrameInterval: Double
    ) throws -> SampleReport {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else {
            throw AerialMediaValidationError.invalidMovie("compressed samples cannot be inspected")
        }
        reader.add(output)
        guard reader.startReading() else {
            throw AerialMediaValidationError.invalidMovie(
                reader.error?.localizedDescription ?? "compressed sample inspection could not start"
            )
        }
        defer {
            if reader.status == .reading {
                reader.cancelReading()
            }
        }

        var sampleCount = 0
        var previousPresentationTime: CMTime?
        var previousKeyFrameTime: CMTime?
        var lastSampleEndTime: CMTime?
        var maximumKeyFrameInterval = 0.0
        var sawBaseTemporalLayer = false
        var maximumTemporalLevel = -1
        var sawTemporalSubLayerAccess = false

        while let sample = output.copyNextSampleBuffer() {
            if Task.isCancelled {
                reader.cancelReading()
                throw CancellationError()
            }
            // AVAssetReader may emit zero-sample format-change markers for
            // compressed tracks. They contain no media timing to validate.
            guard CMSampleBufferGetNumSamples(sample) > 0 else { continue }
            sampleCount += 1
            let samplePresentationTime = CMSampleBufferGetPresentationTimeStamp(sample)
            let outputPresentationTime = CMSampleBufferGetOutputPresentationTimeStamp(sample)
            let presentationTime =
                samplePresentationTime.isNumeric ? samplePresentationTime : outputPresentationTime
            guard presentationTime.isNumeric else {
                throw AerialMediaValidationError.invalidMovie(
                    "a video sample has neither a presentation nor an output presentation timestamp"
                )
            }

            guard
                let attachments = CMSampleBufferGetSampleAttachmentsArray(
                    sample,
                    createIfNecessary: false
                ) as? [[CFString: Any]],
                let sampleAttachments = attachments.first,
                let temporalInfo = sampleAttachments[
                    kCMSampleAttachmentKey_HEVCTemporalLevelInfo
                ] as? [CFString: Any],
                let temporalLevelNumber = temporalInfo[
                    kCMHEVCTemporalLevelInfoKey_TemporalLevel
                ] as? NSNumber
            else {
                throw AerialMediaValidationError.invalidMovie(
                    "a video sample is missing HEVC temporal-layer metadata"
                )
            }
            let temporalLevel = temporalLevelNumber.intValue
            guard temporalLevel >= 0 else {
                throw AerialMediaValidationError.invalidMovie(
                    "a video sample has an invalid HEVC temporal level"
                )
            }
            sawBaseTemporalLayer = sawBaseTemporalLayer || temporalLevel == 0
            maximumTemporalLevel = max(maximumTemporalLevel, temporalLevel)
            if temporalLevel > 0,
                sampleAttachments[kCMSampleAttachmentKey_HEVCTemporalSubLayerAccess] as? Bool == true
            {
                sawTemporalSubLayerAccess = true
            }
            if let previousPresentationTime,
                CMTimeCompare(presentationTime, previousPresentationTime) < 0
            {
                throw AerialMediaValidationError.invalidMovie("video samples are not in presentation order")
            }
            previousPresentationTime = presentationTime
            let sampleDuration = CMSampleBufferGetDuration(sample)
            lastSampleEndTime =
                sampleDuration.isNumeric && CMTimeCompare(sampleDuration, .zero) > 0
                ? CMTimeAdd(presentationTime, sampleDuration)
                : presentationTime

            let decodeTime = CMSampleBufferGetDecodeTimeStamp(sample)
            if decodeTime.isNumeric,
                abs(CMTimeSubtract(decodeTime, presentationTime).seconds) > 0.000_5
            {
                throw AerialMediaValidationError.invalidMovie("the video contains reordered B-frames")
            }

            let isKeyFrame = isSyncSample(sample)
            if sampleCount == 1, !isKeyFrame {
                throw AerialMediaValidationError.invalidMovie("the first video sample is not a keyframe")
            }
            if isKeyFrame {
                if let previousKeyFrameTime {
                    let interval = CMTimeSubtract(presentationTime, previousKeyFrameTime).seconds
                    maximumKeyFrameInterval = max(maximumKeyFrameInterval, interval)
                    guard interval <= permittedKeyFrameInterval else {
                        throw AerialMediaValidationError.invalidMovie(
                            String(format: "keyframes are %.2f seconds apart", interval)
                        )
                    }
                }
                previousKeyFrameTime = presentationTime
            }
        }

        guard reader.status == .completed else {
            throw AerialMediaValidationError.invalidMovie(
                reader.error?.localizedDescription ?? "compressed sample inspection did not complete"
            )
        }
        guard sampleCount > 0, previousKeyFrameTime != nil else {
            throw AerialMediaValidationError.invalidMovie("the video track contains no decodable keyframe")
        }
        guard sawBaseTemporalLayer, maximumTemporalLevel > 0, sawTemporalSubLayerAccess else {
            throw AerialMediaValidationError.invalidMovie(
                "the video track does not contain a complete HEVC temporal-layer hierarchy"
            )
        }
        if let previousKeyFrameTime, let lastSampleEndTime {
            let trailingInterval = CMTimeSubtract(lastSampleEndTime, previousKeyFrameTime).seconds
            guard trailingInterval.isFinite, trailingInterval >= 0 else {
                throw AerialMediaValidationError.invalidMovie(
                    "the final video sample has invalid timing"
                )
            }
            maximumKeyFrameInterval = max(maximumKeyFrameInterval, trailingInterval)
            guard trailingInterval <= permittedKeyFrameInterval else {
                throw AerialMediaValidationError.invalidMovie(
                    String(format: "the final keyframe is %.2f seconds from the movie end", trailingInterval)
                )
            }
        }
        return SampleReport(
            sampleCount: sampleCount,
            maximumKeyFrameInterval: maximumKeyFrameInterval,
            maximumTemporalLevel: maximumTemporalLevel,
            hasTemporalSubLayerAccess: sawTemporalSubLayerAccess
        )
    }

    private struct SampleReport {
        let sampleCount: Int
        let maximumKeyFrameInterval: Double
        let maximumTemporalLevel: Int
        let hasTemporalSubLayerAccess: Bool
    }

    private static func isSyncSample(_ sample: CMSampleBuffer) -> Bool {
        guard
            let attachments = CMSampleBufferGetSampleAttachmentsArray(
                sample,
                createIfNecessary: false
            ) as? [[CFString: Any]],
            let first = attachments.first
        else {
            return true
        }
        return (first[kCMSampleAttachmentKey_NotSync] as? Bool) != true
    }

    private static func isMain10HEVC(_ description: CMFormatDescription) -> Bool {
        guard let rawExtensions = CMFormatDescriptionGetExtensions(description) else { return false }
        let extensions = rawExtensions as NSDictionary
        guard
            let atoms = extensions[kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms] as? NSDictionary,
            let configuration = atoms["hvcC"] as? Data,
            configuration.count > 18
        else {
            return false
        }

        return configuration.withUnsafeBytes { rawBytes in
            guard let bytes = rawBytes.bindMemory(to: UInt8.self).baseAddress else { return false }
            let profileIdentifier = bytes[1] & 0x1f
            let lumaBitDepth = 8 + Int(bytes[17] & 0x07)
            let chromaBitDepth = 8 + Int(bytes[18] & 0x07)
            return profileIdentifier == 2 && lumaBitDepth >= 10 && chromaBitDepth >= 10
        }
    }

    private static func validatePreview(at url: URL) throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw AerialMediaValidationError.invalidPreview("the PNG cannot be decoded")
        }
        guard CGImageSourceGetCount(source) == 1,
            CGImageSourceGetType(source) as String? == UTType.png.identifier,
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
            image.width > 0,
            image.height > 0
        else {
            throw AerialMediaValidationError.invalidPreview("a single non-empty PNG image is required")
        }
    }

    private static func requireRegularFile(at url: URL, name: String) throws {
        let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values?.isRegularFile == true, (values?.fileSize ?? 0) > 0 else {
            throw AerialMediaValidationError.missingFile(name)
        }
    }
}
