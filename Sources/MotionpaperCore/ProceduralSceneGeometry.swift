import CoreGraphics
import Foundation

/// A renderer-independent color value shared by every procedural scene path.
public struct ProceduralRGBA: Equatable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }
}

/// The canonical colors for a built-in procedural scene.
public struct ProceduralScenePalette: Equatable, Sendable {
    public let background: ProceduralRGBA
    public let glows: [ProceduralRGBA]

    public init(background: ProceduralRGBA, glows: [ProceduralRGBA]) {
        self.background = background
        self.glows = glows
    }
}

/// Geometry for one glow and its accompanying ribbon in canonical scene space.
public struct ProceduralGlowSample: Equatable, Sendable {
    /// Unit-space center, relative to the canonical scene bounds.
    public let center: NormalizedPoint
    /// Radius divided by the canonical scene's long edge.
    public let radiusFraction: Double
    /// Unit-space ribbon center, relative to the canonical scene bounds.
    public let ribbonCenter: NormalizedPoint
    /// Unit vector along the ribbon gradient's normal.
    public let ribbonDirection: CGVector
    /// Ribbon half-width divided by the canonical scene's long edge.
    public let ribbonHalfWidthFraction: Double

    public init(
        center: NormalizedPoint,
        radiusFraction: Double,
        ribbonCenter: NormalizedPoint,
        ribbonDirection: CGVector,
        ribbonHalfWidthFraction: Double
    ) {
        self.center = center
        self.radiusFraction = radiusFraction
        self.ribbonCenter = ribbonCenter
        self.ribbonDirection = ribbonDirection
        self.ribbonHalfWidthFraction = ribbonHalfWidthFraction
    }
}

/// One renderer-independent sample of the canonical procedural animation.
public struct ProceduralSceneSample: Equatable, Sendable {
    public let glows: [ProceduralGlowSample]

    public init(glows: [ProceduralGlowSample]) {
        self.glows = glows
    }
}

/// Shared layout and timing for the desktop, previews, and native Aerial movie.
///
/// The scene is always composed in a fixed 16:9 canvas and then aspect-filled
/// into each display. This prevents animation geometry from reflowing when a
/// MacBook, landscape display, and portrait display are used together.
public enum ProceduralSceneGeometry {
    public static let canonicalSize = CGSize(width: 1920, height: 1080)
    public static let loopDuration = 10.0

    /// Converts elapsed seconds into a finite phase in the half-open `[0, 2π)` range.
    public static func phase(elapsed: Double) -> Double {
        guard elapsed.isFinite else { return 0 }
        var wrapped = elapsed.truncatingRemainder(dividingBy: loopDuration)
        if wrapped < 0 { wrapped += loopDuration }
        guard wrapped != 0 else { return 0 }
        return wrapped / loopDuration * 2 * Double.pi
    }

    /// Plans a centered aspect-fill crop from the canonical canvas into one display.
    public static func canvasPlan(
        viewportSize: CGSize,
        focalPoint: NormalizedPoint = .center
    ) -> RenderPlan {
        AspectGeometry.plan(
            sourceSize: canonicalSize,
            viewportSize: viewportSize,
            mode: .fill,
            focalPoint: focalPoint
        )
    }

    /// Samples the original native-Aerial motion equations in normalized canvas space.
    public static func sample(phase: Double) -> ProceduralSceneSample {
        let phase = normalizedPhase(phase)
        let glows = (0..<3).map { index in
            let indexPhase = Double(index) * 2.094_395_102_39
            let frequency = Double(index + 1)
            let center = NormalizedPoint(
                x: 0.5 + 0.38 * sin(phase * frequency + indexPhase),
                y: 0.5 + 0.40 * cos(phase * (frequency + 1) + indexPhase * 0.7)
            )
            let pulse = 0.5 + 0.5 * sin(phase * Double(index + 2) + indexPhase)
            let radiusFraction = 0.52 + Double(index) * 0.08 + pulse * 0.08

            let ribbonAngle = phase * Double(index + 1) + indexPhase
            let ribbonCenter = NormalizedPoint(
                x: 0.5 + cos(ribbonAngle) * 0.16,
                y: 0.5 + sin(ribbonAngle) * 0.16
            )
            let ribbonDirection = CGVector(
                dx: cos(ribbonAngle + .pi / 2),
                dy: sin(ribbonAngle + .pi / 2)
            )

            return ProceduralGlowSample(
                center: center,
                radiusFraction: radiusFraction,
                ribbonCenter: ribbonCenter,
                ribbonDirection: ribbonDirection,
                ribbonHalfWidthFraction: 0.18 + Double(index) * 0.025
            )
        }
        return ProceduralSceneSample(glows: glows)
    }

    private static func normalizedPhase(_ phase: Double) -> Double {
        guard phase.isFinite else { return 0 }
        let fullTurn = 2 * Double.pi
        var wrapped = phase.truncatingRemainder(dividingBy: fullTurn)
        if wrapped < 0 { wrapped += fullTurn }
        return wrapped == 0 ? 0 : wrapped
    }
}

extension ProceduralScene {
    public var palette: ProceduralScenePalette {
        switch self {
        case .aurora:
            return ProceduralScenePalette(
                background: ProceduralRGBA(red: 0.008, green: 0.010, blue: 0.052, alpha: 1),
                glows: [
                    ProceduralRGBA(red: 0.36, green: 0.07, blue: 0.92, alpha: 0.86),
                    ProceduralRGBA(red: 0.02, green: 0.46, blue: 1.00, alpha: 0.72),
                    ProceduralRGBA(red: 1.00, green: 0.17, blue: 0.32, alpha: 0.56),
                ]
            )
        case .horizon:
            return ProceduralScenePalette(
                background: ProceduralRGBA(red: 0.020, green: 0.006, blue: 0.025, alpha: 1),
                glows: [
                    ProceduralRGBA(red: 1.00, green: 0.13, blue: 0.07, alpha: 0.78),
                    ProceduralRGBA(red: 1.00, green: 0.50, blue: 0.06, alpha: 0.66),
                    ProceduralRGBA(red: 0.43, green: 0.07, blue: 0.78, alpha: 0.58),
                ]
            )
        case .tide:
            return ProceduralScenePalette(
                background: ProceduralRGBA(red: 0.002, green: 0.012, blue: 0.035, alpha: 1),
                glows: [
                    ProceduralRGBA(red: 0.00, green: 0.34, blue: 0.70, alpha: 0.74),
                    ProceduralRGBA(red: 0.05, green: 0.72, blue: 0.82, alpha: 0.52),
                    ProceduralRGBA(red: 0.17, green: 0.10, blue: 0.68, alpha: 0.66),
                ]
            )
        }
    }
}
