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

/// The single source of truth for built-in wallpaper pixels. Desktop windows
/// render this graph live, while the native Aerial integration samples the same
/// graph into its compatibility movie.
enum ProceduralSceneImageRenderer {
    static func aspectFilledImage(
        scene: ProceduralScene,
        phase: Double,
        viewport: CGSize
    ) throws -> CIImage {
        guard viewport.width > 0, viewport.height > 0 else {
            throw ProceduralSceneRenderingError.invalidViewport
        }

        let canonicalSize = ProceduralSceneGeometry.canonicalSize
        let canonicalBounds = CGRect(origin: .zero, size: canonicalSize)
        let canonicalImage = try frame(scene: scene, phase: phase, bounds: canonicalBounds)
        let plan = ProceduralSceneGeometry.canvasPlan(viewportSize: viewport)
        guard plan.sourceRect.width > 0, plan.sourceRect.height > 0,
            plan.destinationRect.width > 0, plan.destinationRect.height > 0
        else {
            throw ProceduralSceneRenderingError.invalidViewport
        }

        return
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
    }

    static func frame(
        scene: ProceduralScene,
        phase: Double,
        bounds: CGRect
    ) throws -> CIImage {
        guard bounds.width > 0, bounds.height > 0 else {
            throw ProceduralSceneRenderingError.invalidViewport
        }

        let palette = scene.palette
        let background = CIColor(palette.background)
        let longEdge = max(bounds.width, bounds.height)
        let backgroundEnd = CIColor(
            red: max(0, palette.background.red * 0.34),
            green: max(0, palette.background.green * 0.34),
            blue: max(0, palette.background.blue * 0.34),
            alpha: 1
        )
        var image = try linearGradient(
            point0: CGPoint(x: bounds.minX, y: bounds.maxY),
            point1: CGPoint(x: bounds.maxX, y: bounds.minY),
            color0: background,
            color1: backgroundEnd,
            bounds: bounds
        )

        let sample = ProceduralSceneGeometry.sample(phase: phase)
        for (geometry, proceduralColor) in zip(sample.glows, palette.glows) {
            let glowColor = CIColor(proceduralColor)
            let center = CGPoint(
                x: bounds.minX + bounds.width * geometry.center.x,
                y: bounds.minY + bounds.height * geometry.center.y
            )
            let glow = try radialGradient(
                center: center,
                radius: longEdge * geometry.radiusFraction,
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

            let ribbonCenter = CGPoint(
                x: bounds.minX + bounds.width * geometry.ribbonCenter.x,
                y: bounds.minY + bounds.height * geometry.ribbonCenter.y
            )
            let ribbonHalfWidth = longEdge * geometry.ribbonHalfWidthFraction
            let ribbon = try linearGradient(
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
            image = try screenBlend(ribbon, over: image, bounds: bounds)
        }

        let colorControls = try filter(named: "CIColorControls")
        colorControls.setValue(image, forKey: kCIInputImageKey)
        colorControls.setValue(1.08, forKey: kCIInputSaturationKey)
        colorControls.setValue(1.025, forKey: kCIInputContrastKey)
        guard let finishedImage = colorControls.outputImage else {
            throw ProceduralSceneRenderingError.filterProducedNoImage("CIColorControls")
        }

        let vignette = try filter(named: "CIVignette")
        vignette.setValue(finishedImage, forKey: kCIInputImageKey)
        vignette.setValue(0.66, forKey: kCIInputIntensityKey)
        vignette.setValue(longEdge * 0.76, forKey: kCIInputRadiusKey)
        guard let result = vignette.outputImage else {
            throw ProceduralSceneRenderingError.filterProducedNoImage("CIVignette")
        }
        return result.cropped(to: bounds)
    }

    private static func linearGradient(
        point0: CGPoint,
        point1: CGPoint,
        color0: CIColor,
        color1: CIColor,
        bounds: CGRect
    ) throws -> CIImage {
        let gradient = try filter(named: "CILinearGradient")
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
        center: CGPoint,
        radius: CGFloat,
        innerColor: CIColor,
        outerColor: CIColor,
        bounds: CGRect
    ) throws -> CIImage {
        let gradient = try filter(named: "CIRadialGradient")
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
        _ foreground: CIImage,
        over background: CIImage,
        bounds: CGRect
    ) throws -> CIImage {
        let blend = try filter(named: "CIScreenBlendMode")
        blend.setValue(foreground, forKey: kCIInputImageKey)
        blend.setValue(background, forKey: kCIInputBackgroundImageKey)
        guard let output = blend.outputImage else {
            throw ProceduralSceneRenderingError.filterProducedNoImage("CIScreenBlendMode")
        }
        return output.cropped(to: bounds)
    }

    private static func filter(named name: String) throws -> CIFilter {
        guard let filter = CIFilter(name: name) else {
            throw ProceduralSceneRenderingError.filterUnavailable(name)
        }
        return filter
    }
}

private extension CIColor {
    convenience init(_ color: ProceduralRGBA) {
        self.init(red: color.red, green: color.green, blue: color.blue, alpha: color.alpha)
    }
}
