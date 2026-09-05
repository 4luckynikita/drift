import CoreGraphics
import CoreImage
import Foundation
import MotionpaperCore

enum ProceduralSceneRenderingError: LocalizedError {
    case filterUnavailable(String)
    case filterProducedNoImage(String)
    case invalidViewport
    case invalidVignetteContract

    var errorDescription: String? {
        switch self {
        case .filterUnavailable(let name):
            "The required Core Image filter \(name) is unavailable."
        case .filterProducedNoImage(let name):
            "The Core Image filter \(name) produced no image."
        case .invalidViewport:
            "The procedural wallpaper viewport is invalid."
        case .invalidVignetteContract:
            "The procedural wallpaper vignette settings are outside Core Image's supported range."
        }
    }
}

/// Per-consumer Core Image filter storage. CIFilter construction is expensive
/// enough to matter at 120 Hz with eight fields, while sharing mutable filters
/// across displays or the background Aerial encoder would be unsafe. Each live
/// view and each encoder worker owns one workspace and reuses its 35 maximum
/// filter instances after `setDefaults()` resets retained input graphs.
final class ProceduralSceneRenderWorkspace {
    private var linearGradients: [CIFilter] = []
    private var radialGradients: [CIFilter] = []
    private var screenBlends: [CIFilter] = []
    private var colorControls: CIFilter?
    private var vignette: CIFilter?

    /// Exposed internally for the developer performance gate. A warm workspace
    /// must reach a stable count instead of constructing filters every frame.
    var allocatedFilterCount: Int {
        linearGradients.count + radialGradients.count + screenBlends.count
            + (colorControls == nil ? 0 : 1)
            + (vignette == nil ? 0 : 1)
    }

    func linearGradient(at index: Int) throws -> CIFilter {
        try Self.filter(named: "CILinearGradient", at: index, in: &linearGradients)
    }

    func radialGradient(at index: Int) throws -> CIFilter {
        try Self.filter(named: "CIRadialGradient", at: index, in: &radialGradients)
    }

    func screenBlend(at index: Int) throws -> CIFilter {
        try Self.filter(named: "CIScreenBlendMode", at: index, in: &screenBlends)
    }

    func finishingColorControls() throws -> CIFilter {
        try Self.filter(named: "CIColorControls", storage: &colorControls)
    }

    func finishingVignette() throws -> CIFilter {
        try Self.filter(named: "CIVignette", storage: &vignette)
    }

    private static func filter(
        named name: String,
        at index: Int,
        in storage: inout [CIFilter]
    ) throws -> CIFilter {
        while storage.count <= index {
            guard let filter = CIFilter(name: name) else {
                throw ProceduralSceneRenderingError.filterUnavailable(name)
            }
            storage.append(filter)
        }
        let filter = storage[index]
        filter.setDefaults()
        return filter
    }

    private static func filter(
        named name: String,
        storage: inout CIFilter?
    ) throws -> CIFilter {
        if storage == nil {
            storage = CIFilter(name: name)
        }
        guard let filter = storage else {
            throw ProceduralSceneRenderingError.filterUnavailable(name)
        }
        filter.setDefaults()
        return filter
    }
}

/// The single source of truth for built-in wallpaper pixels. Desktop windows
/// render this graph live, while the native Aerial integration samples the same
/// graph into its compatibility movie.
enum ProceduralSceneImageRenderer {
    /// `CIVignette.inputRadius` is a unitless Core Image scalar in the `0...2`
    /// range. Keep this contract explicit: deriving it from pixel dimensions
    /// creates a hard circular mask on large displays.
    static let vignetteRadius = 2.0
    static let vignetteIntensity = 0.38
    private static let falloffExpansion = 1.12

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
        let plan = AspectGeometry.plan(
            sourceSize: canonicalSize,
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
            canonicalImage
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
        guard (0...2).contains(vignetteRadius), (0...1).contains(vignetteIntensity) else {
            throw ProceduralSceneRenderingError.invalidVignetteContract
        }

        let workspace = proposedWorkspace ?? ProceduralSceneRenderWorkspace()
        let background = CIColor(definition.background)
        let longEdge = max(bounds.width, bounds.height)
        let backgroundEnd = CIColor(
            red: max(0, definition.background.red * 0.34),
            green: max(0, definition.background.green * 0.34),
            blue: max(0, definition.background.blue * 0.34),
            alpha: 1
        )
        var image = try linearGradient(
            filter: workspace.linearGradient(at: 0),
            point0: CGPoint(x: bounds.minX, y: bounds.maxY),
            point1: CGPoint(x: bounds.maxX, y: bounds.minY),
            color0: background,
            color1: backgroundEnd,
            bounds: bounds
        )

        let sample = ProceduralSceneGeometry.sample(
            phase: phase,
            repairedDefinition: definition
        )
        for (index, pair) in zip(sample.glows, definition.fields).enumerated() {
            let (geometry, field) = pair
            let glowColor = CIColor(
                red: field.color.red,
                green: field.color.green,
                blue: field.color.blue,
                alpha: field.color.alpha * field.strength
            )
            guard glowColor.alpha > 0.000_1 else { continue }
            let center = CGPoint(
                x: bounds.minX + bounds.width * geometry.center.x,
                y: bounds.minY + bounds.height * geometry.center.y
            )
            let glow = try radialGradient(
                filter: workspace.radialGradient(at: index),
                center: center,
                // Push the zero-alpha edge beyond the legacy radius so its
                // derivative is less likely to read as a moving circle. Field
                // spread and the definition's field scale remain multiplicative
                // in the shared geometry model.
                radius: longEdge * geometry.radiusFraction * falloffExpansion,
                innerColor: glowColor,
                outerColor: CIColor(
                    red: glowColor.red,
                    green: glowColor.green,
                    blue: glowColor.blue,
                    alpha: 0
                ),
                bounds: bounds
            )
            image = try screenBlend(
                filter: workspace.screenBlend(at: index * 2),
                glow,
                over: image,
                bounds: bounds
            )

            let ribbonCenter = CGPoint(
                x: bounds.minX + bounds.width * geometry.ribbonCenter.x,
                y: bounds.minY + bounds.height * geometry.ribbonCenter.y
            )
            let ribbonHalfWidth = longEdge * geometry.ribbonHalfWidthFraction
            let ribbon = try linearGradient(
                filter: workspace.linearGradient(at: index + 1),
                point0: CGPoint(
                    x: ribbonCenter.x - geometry.ribbonDirection.dx * ribbonHalfWidth,
                    y: ribbonCenter.y - geometry.ribbonDirection.dy * ribbonHalfWidth
                ),
                point1: CGPoint(
                    x: ribbonCenter.x + geometry.ribbonDirection.dx * ribbonHalfWidth,
                    y: ribbonCenter.y + geometry.ribbonDirection.dy * ribbonHalfWidth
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
            image = try screenBlend(
                filter: workspace.screenBlend(at: index * 2 + 1),
                ribbon,
                over: image,
                bounds: bounds
            )
        }

        let colorControls = try workspace.finishingColorControls()
        colorControls.setValue(image, forKey: kCIInputImageKey)
        colorControls.setValue(1.08, forKey: kCIInputSaturationKey)
        colorControls.setValue(1.025, forKey: kCIInputContrastKey)
        guard let finishedImage = colorControls.outputImage else {
            throw ProceduralSceneRenderingError.filterProducedNoImage("CIColorControls")
        }

        let vignette = try workspace.finishingVignette()
        vignette.setValue(finishedImage, forKey: kCIInputImageKey)
        vignette.setValue(vignetteIntensity, forKey: kCIInputIntensityKey)
        vignette.setValue(vignetteRadius, forKey: kCIInputRadiusKey)
        guard let result = vignette.outputImage else {
            throw ProceduralSceneRenderingError.filterProducedNoImage("CIVignette")
        }
        return result.cropped(to: bounds)
    }

    private static func linearGradient(
        filter gradient: CIFilter,
        point0: CGPoint,
        point1: CGPoint,
        color0: CIColor,
        color1: CIColor,
        bounds: CGRect
    ) throws -> CIImage {
        gradient.setValue(CIVector(cgPoint: point0), forKey: "inputPoint0")
        gradient.setValue(CIVector(cgPoint: point1), forKey: "inputPoint1")
        gradient.setValue(color0, forKey: "inputColor0")
        gradient.setValue(color1, forKey: "inputColor1")
        guard let output = gradient.outputImage else {
            throw ProceduralSceneRenderingError.filterProducedNoImage("CILinearGradient")
        }
        return output.cropped(to: bounds)
    }

    private static func radialGradient(
        filter gradient: CIFilter,
        center: CGPoint,
        radius: CGFloat,
        innerColor: CIColor,
        outerColor: CIColor,
        bounds: CGRect
    ) throws -> CIImage {
        gradient.setValue(CIVector(cgPoint: center), forKey: kCIInputCenterKey)
        gradient.setValue(0, forKey: "inputRadius0")
        gradient.setValue(radius, forKey: "inputRadius1")
        gradient.setValue(innerColor, forKey: "inputColor0")
        gradient.setValue(outerColor, forKey: "inputColor1")
        guard let output = gradient.outputImage else {
            throw ProceduralSceneRenderingError.filterProducedNoImage("CIRadialGradient")
        }
        return output.cropped(to: bounds)
    }

    private static func screenBlend(
        filter blend: CIFilter,
        _ foreground: CIImage,
        over background: CIImage,
        bounds: CGRect
    ) throws -> CIImage {
        blend.setValue(foreground, forKey: kCIInputImageKey)
        blend.setValue(background, forKey: kCIInputBackgroundImageKey)
        guard let output = blend.outputImage else {
            throw ProceduralSceneRenderingError.filterProducedNoImage("CIScreenBlendMode")
        }
        return output.cropped(to: bounds)
    }

}

private extension CIColor {
    convenience init(_ color: ProceduralRGBA) {
        self.init(red: color.red, green: color.green, blue: color.blue, alpha: color.alpha)
    }
}
