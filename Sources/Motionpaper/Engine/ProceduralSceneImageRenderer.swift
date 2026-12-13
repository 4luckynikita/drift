import CoreGraphics
import CoreImage
import Foundation
import MotionpaperCore

enum ProceduralSceneRenderingError: LocalizedError {
    case filterUnavailable(String)
    case filterProducedNoImage(String)
    case invalidViewport

    var errorDescription: String? {
        switch self {
        case .filterUnavailable(let name):
            "The required Core Image filter \(name) is unavailable."
        case .filterProducedNoImage(let name):
            "The Core Image filter \(name) produced no image."
        case .invalidViewport:
            "The procedural wallpaper viewport is invalid."
        }
    }
}

/// Per-consumer Core Image filter storage. Sharing a mutable filter across
/// displays or the background Aerial encoder would be unsafe, so each live view
/// and each encoder worker owns one workspace.
final class ProceduralSceneRenderWorkspace {
    private var upscale: CIFilter?

    func bicubicUpscale() throws -> CIFilter {
        if upscale == nil {
            upscale = CIFilter(name: "CIBicubicScaleTransform")
        }
        guard let upscale else {
            throw ProceduralSceneRenderingError.filterUnavailable("CIBicubicScaleTransform")
        }
        upscale.setDefaults()
        return upscale
    }
}

/// The single source of truth for built-in wallpaper pixels. Desktop windows
/// render this graph live, while the native Aerial integration samples the same
/// graph into its compatibility movie.
enum ProceduralSceneImageRenderer {
    static func aspectFilledImage(
        scene: ProceduralScene,
        phase: Double,
        viewport: CGSize,
        focalPoint: NormalizedPoint = .center,
        zoom: Double = 1
    ) throws -> CIImage {
        try aspectFilledImage(
            definition: scene.definition,
            phase: phase,
            viewport: viewport,
            focalPoint: focalPoint,
            zoom: zoom
        )
    }

    static func aspectFilledImage(
        definition proposedDefinition: ProceduralGradientDefinition,
        phase: Double,
        viewport: CGSize,
        focalPoint: NormalizedPoint = .center,
        zoom: Double = 1
    ) throws -> CIImage {
        try preparedImage(
            definition: proposedDefinition,
            phase: phase,
            viewport: viewport,
            scaleMode: .fill,
            focalPoint: focalPoint,
            zoom: zoom,
            fitBackground: CIColor(proposedDefinition.repaired().background)
        )
    }

    static func preparedImage(
        definition: ProceduralGradientDefinition,
        phase: Double,
        viewport: CGSize,
        scaleMode: WallpaperScaleMode,
        focalPoint: NormalizedPoint = .center,
        zoom: Double = 1,
        fitBackground: CIColor,
        workspace proposedWorkspace: ProceduralSceneRenderWorkspace? = nil
    ) throws -> CIImage {
        guard viewport.width > 0, viewport.height > 0 else {
            throw ProceduralSceneRenderingError.invalidViewport
        }

        let canonicalSize = ProceduralSceneGeometry.canonicalSize
        let canonicalBounds = CGRect(origin: .zero, size: canonicalSize)
        let workspace = proposedWorkspace ?? ProceduralSceneRenderWorkspace()
        let canonicalImage = try frame(
            definition: definition,
            phase: phase,
            bounds: canonicalBounds,
            workspace: workspace
        )
        return try placed(
            canonicalImage, sourceSize: canonicalSize, viewport: viewport, scaleMode: scaleMode,
            focalPoint: focalPoint, zoom: zoom, fitBackground: fitBackground)
    }

    /// Frames a source image into the viewport the same way the desktop does:
    /// fill or fit, focal point and zoom, with the fit background behind it.
    static func placed(
        _ image: CIImage,
        sourceSize: CGSize,
        viewport: CGSize,
        scaleMode: WallpaperScaleMode,
        focalPoint: NormalizedPoint,
        zoom: Double,
        fitBackground: CIColor
    ) throws -> CIImage {
        let plan = AspectGeometry.plan(
            sourceSize: sourceSize,
            viewportSize: viewport,
            mode: scaleMode,
            focalPoint: focalPoint,
            zoom: zoom
        )
        guard plan.sourceRect.width > 0, plan.sourceRect.height > 0,
            plan.destinationRect.width > 0, plan.destinationRect.height > 0
        else {
            throw ProceduralSceneRenderingError.invalidViewport
        }

        let placed =
            image
            .cropped(to: plan.sourceRect)
            .transformed(
                by: CGAffineTransform(
                    translationX: -plan.sourceRect.minX,
                    y: -plan.sourceRect.minY
                )
            )
            .transformed(
                by: CGAffineTransform(
                    scaleX: plan.destinationRect.width / plan.sourceRect.width,
                    y: plan.destinationRect.height / plan.sourceRect.height
                )
            )
            .transformed(
                by: CGAffineTransform(
                    translationX: plan.destinationRect.minX,
                    y: plan.destinationRect.minY
                )
            )
            .cropped(to: CGRect(origin: .zero, size: viewport))
        let background = CIImage(color: fitBackground)
            .cropped(to: CGRect(origin: .zero, size: viewport))
        return placed.composited(over: background)
    }

    static func frame(
        scene: ProceduralScene,
        phase: Double,
        bounds: CGRect,
        workspace: ProceduralSceneRenderWorkspace? = nil
    ) throws -> CIImage {
        try frame(
            definition: scene.definition,
            phase: phase,
            bounds: bounds,
            workspace: workspace
        )
    }

    static func frame(
        definition: ProceduralGradientDefinition,
        phase: Double,
        bounds: CGRect,
        workspace proposedWorkspace: ProceduralSceneRenderWorkspace? = nil
    ) throws -> CIImage {
        guard bounds.width > 0, bounds.height > 0 else {
            throw ProceduralSceneRenderingError.invalidViewport
        }
        let workspace = proposedWorkspace ?? ProceduralSceneRenderWorkspace()
        let width = ProceduralColorField.gridWidth
        let height = ProceduralColorField.gridHeight
        let grid = self.grid(definition: definition, phase: phase)

        let scaleY = bounds.height / CGFloat(height)
        let scaleX = bounds.width / CGFloat(width)
        let upscale = try workspace.bicubicUpscale()
        upscale.setValue(grid.clampedToExtent(), forKey: kCIInputImageKey)
        upscale.setValue(scaleY, forKey: kCIInputScaleKey)
        upscale.setValue(scaleX / scaleY, forKey: kCIInputAspectRatioKey)
        guard let scaled = upscale.outputImage else {
            throw ProceduralSceneRenderingError.filterProducedNoImage("CIBicubicScaleTransform")
        }
        return
            scaled
            .transformed(by: CGAffineTransform(translationX: bounds.minX, y: bounds.minY))
            .cropped(to: bounds)
    }

    /// The CPU-computed color grid for one phase. Displays showing the same
    /// gradient draw the same phase, so the last grid is kept and reused.
    private static func grid(definition: ProceduralGradientDefinition, phase: Double) -> CIImage {
        lastGridLock.lock()
        defer { lastGridLock.unlock() }
        if let last = lastGrid, last.phase == phase, last.definition == definition {
            return last.image
        }
        let width = ProceduralColorField.gridWidth
        let height = ProceduralColorField.gridHeight
        let bytesPerRow = width * 4 * MemoryLayout<Float>.size
        // A fresh buffer per grid: Core Image reads it lazily at render time.
        var pixels = Data(count: bytesPerRow * height)
        pixels.withUnsafeMutableBytes { raw in
            ProceduralColorField.render(
                phase: phase,
                repairedDefinition: definition,
                width: width,
                height: height,
                into: raw.bindMemory(to: Float.self)
            )
        }
        let image = CIImage(
            bitmapData: pixels,
            bytesPerRow: bytesPerRow,
            size: CGSize(width: width, height: height),
            format: .RGBAf,
            colorSpace: linearSRGB
        )
        lastGrid = (definition, phase, image)
        return image
    }

    private static let lastGridLock = NSLock()
    nonisolated(unsafe) private static var lastGrid:
        (definition: ProceduralGradientDefinition, phase: Double, image: CIImage)?
    private static let linearSRGB = CGColorSpace(name: CGColorSpace.linearSRGB)!
}

private extension CIColor {
    convenience init(_ color: ProceduralRGBA) {
        self.init(red: color.red, green: color.green, blue: color.blue, alpha: color.alpha)
    }
}
