import AVFoundation
import CoreImage
import CoreMedia
import CoreVideo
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
    var proceduralWidth = 1_920
    var proceduralHeight = 1_080
    var proceduralFrameRate = 30
    var proceduralDuration = 10.0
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
    static func prepare(
        item: WallpaperItem,
        in workingDirectory: URL,
        configuration: AerialMediaPreparationConfiguration = .production,
        progress: @escaping AerialMediaProgressHandler = { _ in }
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

private final class AerialMediaPreparationWorker {
    private let item: WallpaperItem
    private let workingDirectory: URL
    private let configuration: AerialMediaPreparationConfiguration
    private let progress: AerialMediaProgressHandler
    private let fileManager = FileManager.default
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
            try await renderProceduralScene(scene, to: temporaryVideoURL)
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

    private func renderProceduralScene(_ scene: ProceduralScene, to destination: URL) async throws {
        let width = evenFloor(configuration.proceduralWidth)
        let height = evenFloor(configuration.proceduralHeight)
        let frameRate = configuration.proceduralFrameRate
        let frameCount = max(2, Int((configuration.proceduralDuration * Double(frameRate)).rounded()))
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
            let image = try proceduralFrame(scene: scene, phase: phase, bounds: bounds)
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

    private func proceduralFrame(
        scene: ProceduralScene,
        phase: Double,
        bounds: CGRect
    ) throws -> CIImage {
        let palette = palette(for: scene)
        var image = CIImage(color: palette.background).cropped(to: bounds)
        let longEdge = max(bounds.width, bounds.height)

        let backgroundEnd = CIColor(
            red: max(0, palette.background.red * 0.34),
            green: max(0, palette.background.green * 0.34),
            blue: max(0, palette.background.blue * 0.34),
            alpha: 1
        )
        image = try linearGradient(
            point0: CGPoint(x: bounds.minX, y: bounds.maxY),
            point1: CGPoint(x: bounds.maxX, y: bounds.minY),
            color0: palette.background,
            color1: backgroundEnd,
            bounds: bounds
        )

        for (index, glowColor) in palette.glows.enumerated() {
            let indexPhase = Double(index) * 2.094_395_102_39
            let frequency = Double(index + 1)
            let center = CGPoint(
                x: bounds.midX + bounds.width * 0.38 * sin(phase * frequency + indexPhase),
                y: bounds.midY + bounds.height * 0.40 * cos(phase * (frequency + 1) + indexPhase * 0.7)
            )
            let pulse = 0.5 + 0.5 * sin(phase * Double(index + 2) + indexPhase)
            let radius = longEdge * (0.52 + Double(index) * 0.08 + pulse * 0.08)
            let glow = try radialGradient(
                center: center,
                radius: radius,
                innerColor: glowColor,
                outerColor: CIColor(
                    red: glowColor.red,
                    green: glowColor.green,
                    blue: glowColor.blue,
                    alpha: 0
                ),
                bounds: bounds
            )
            image = try screenBlend(glow, over: image, bounds: bounds)

            let ribbonDirection = phase * Double(index + 1) + indexPhase
            let ribbonCenter = CGPoint(
                x: bounds.midX + cos(ribbonDirection) * bounds.width * 0.16,
                y: bounds.midY + sin(ribbonDirection) * bounds.height * 0.16
            )
            let normal = CGVector(dx: cos(ribbonDirection + .pi / 2), dy: sin(ribbonDirection + .pi / 2))
            let ribbonHalfWidth = longEdge * (0.18 + Double(index) * 0.025)
            let ribbon = try linearGradient(
                point0: CGPoint(
                    x: ribbonCenter.x - normal.dx * ribbonHalfWidth,
                    y: ribbonCenter.y - normal.dy * ribbonHalfWidth
                ),
                point1: CGPoint(
                    x: ribbonCenter.x + normal.dx * ribbonHalfWidth,
                    y: ribbonCenter.y + normal.dy * ribbonHalfWidth
                ),
                color0: CIColor(
                    red: glowColor.red,
                    green: glowColor.green,
                    blue: glowColor.blue,
                    alpha: 0
                ),
                color1: CIColor(
                    red: glowColor.red,
                    green: glowColor.green,
                    blue: glowColor.blue,
                    alpha: glowColor.alpha * 0.16
                ),
                bounds: bounds
            )
            image = try screenBlend(ribbon, over: image, bounds: bounds)
        }

        guard let finishFilter = CIFilter(name: "CIColorControls") else {
            throw AerialMediaPreparationError.renderingFailed("CIColorControls is unavailable")
        }
        finishFilter.setValue(image, forKey: kCIInputImageKey)
        finishFilter.setValue(1.08, forKey: kCIInputSaturationKey)
        finishFilter.setValue(1.025, forKey: kCIInputContrastKey)
        guard let finishedImage = finishFilter.outputImage else {
            throw AerialMediaPreparationError.renderingFailed("the color-finishing filter produced no image")
        }

        guard let vignette = CIFilter(name: "CIVignette") else {
            throw AerialMediaPreparationError.renderingFailed("CIVignette is unavailable")
        }
        vignette.setValue(finishedImage, forKey: kCIInputImageKey)
        vignette.setValue(0.66, forKey: kCIInputIntensityKey)
        vignette.setValue(longEdge * 0.76, forKey: kCIInputRadiusKey)
        guard let result = vignette.outputImage else {
            throw AerialMediaPreparationError.renderingFailed("the vignette filter produced no image")
        }
        return result.cropped(to: bounds)
    }

    private func linearGradient(
        point0: CGPoint,
        point1: CGPoint,
        color0: CIColor,
        color1: CIColor,
        bounds: CGRect
    ) throws -> CIImage {
        guard let filter = CIFilter(name: "CILinearGradient") else {
            throw AerialMediaPreparationError.renderingFailed("CILinearGradient is unavailable")
        }
        filter.setValue(CIVector(cgPoint: point0), forKey: "inputPoint0")
        filter.setValue(CIVector(cgPoint: point1), forKey: "inputPoint1")
        filter.setValue(color0, forKey: "inputColor0")
        filter.setValue(color1, forKey: "inputColor1")
        guard let output = filter.outputImage else {
            throw AerialMediaPreparationError.renderingFailed("a linear gradient produced no image")
        }
        return output.cropped(to: bounds)
    }

    private func radialGradient(
        center: CGPoint,
        radius: CGFloat,
        innerColor: CIColor,
        outerColor: CIColor,
        bounds: CGRect
    ) throws -> CIImage {
        guard let filter = CIFilter(name: "CIRadialGradient") else {
            throw AerialMediaPreparationError.renderingFailed("CIRadialGradient is unavailable")
        }
        filter.setValue(CIVector(cgPoint: center), forKey: kCIInputCenterKey)
        filter.setValue(0, forKey: "inputRadius0")
        filter.setValue(radius, forKey: "inputRadius1")
        filter.setValue(innerColor, forKey: "inputColor0")
        filter.setValue(outerColor, forKey: "inputColor1")
        guard let output = filter.outputImage else {
            throw AerialMediaPreparationError.renderingFailed("a radial gradient produced no image")
        }
        return output.cropped(to: bounds)
    }

    private func screenBlend(_ foreground: CIImage, over background: CIImage, bounds: CGRect) throws -> CIImage {
        guard let filter = CIFilter(name: "CIScreenBlendMode") else {
            throw AerialMediaPreparationError.renderingFailed("CIScreenBlendMode is unavailable")
        }
        filter.setValue(foreground, forKey: kCIInputImageKey)
        filter.setValue(background, forKey: kCIInputBackgroundImageKey)
        guard let output = filter.outputImage else {
            throw AerialMediaPreparationError.renderingFailed("gradient compositing produced no image")
        }
        return output.cropped(to: bounds)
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

    private func palette(for scene: ProceduralScene) -> AerialScenePalette {
        switch scene {
        case .aurora:
            return AerialScenePalette(
                background: CIColor(red: 0.008, green: 0.010, blue: 0.052, alpha: 1),
                glows: [
                    CIColor(red: 0.36, green: 0.07, blue: 0.92, alpha: 0.86),
                    CIColor(red: 0.02, green: 0.46, blue: 1.00, alpha: 0.72),
                    CIColor(red: 1.00, green: 0.17, blue: 0.32, alpha: 0.56),
                ]
            )
        case .horizon:
            return AerialScenePalette(
                background: CIColor(red: 0.020, green: 0.006, blue: 0.025, alpha: 1),
                glows: [
                    CIColor(red: 1.00, green: 0.13, blue: 0.07, alpha: 0.78),
                    CIColor(red: 1.00, green: 0.50, blue: 0.06, alpha: 0.66),
                    CIColor(red: 0.43, green: 0.07, blue: 0.78, alpha: 0.58),
                ]
            )
        case .tide:
            return AerialScenePalette(
                background: CIColor(red: 0.002, green: 0.012, blue: 0.035, alpha: 1),
                glows: [
                    CIColor(red: 0.00, green: 0.34, blue: 0.70, alpha: 0.74),
                    CIColor(red: 0.05, green: 0.72, blue: 0.82, alpha: 0.52),
                    CIColor(red: 0.17, green: 0.10, blue: 0.68, alpha: 0.66),
                ]
            )
        }
    }
}

private struct VideoWriterContext {
    let writer: AVAssetWriter
    let input: AVAssetWriterInput
}

private struct AerialScenePalette {
    let background: CIColor
    let glows: [CIColor]
}

private final class UncheckedSendableBox<Value>: @unchecked Sendable {
    let value: Value

    init(_ value: Value) {
        self.value = value
    }
}
