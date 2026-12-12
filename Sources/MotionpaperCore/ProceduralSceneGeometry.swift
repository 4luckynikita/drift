import CoreGraphics
import Foundation

/// A renderer-independent sRGB color shared by every procedural scene path.
public struct ProceduralRGBA: Codable, Equatable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double) {
        self.red = Self.repairedChannel(red, fallback: 0)
        self.green = Self.repairedChannel(green, fallback: 0)
        self.blue = Self.repairedChannel(blue, fallback: 0)
        self.alpha = Self.repairedChannel(alpha, fallback: 1)
    }

    public func repaired() -> ProceduralRGBA {
        ProceduralRGBA(red: red, green: green, blue: blue, alpha: alpha)
    }

    private static func repairedChannel(_ value: Double, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return min(max(value, 0), 1)
    }
}

/// One independently animated color field in a custom procedural wallpaper.
public struct ProceduralGradientField: Identifiable, Codable, Equatable, Sendable {
    public static let strengthRange = 0.0...1.0
    public static let spreadRange = 0.5...1.8

    public var id: UUID
    public var color: ProceduralRGBA
    public var strength: Double
    public var spread: Double

    public init(
        id: UUID = UUID(),
        color: ProceduralRGBA,
        strength: Double = 1,
        spread: Double = 1
    ) {
        self.id = id
        self.color = color.repaired()
        self.strength = Self.repairedStrength(strength)
        self.spread = Self.repairedSpread(spread)
    }

    /// The color consumed by renderers after the field's independent strength
    /// has been folded into its alpha channel.
    public var effectiveColor: ProceduralRGBA {
        let color = color.repaired()
        return ProceduralRGBA(
            red: color.red,
            green: color.green,
            blue: color.blue,
            alpha: color.alpha * Self.repairedStrength(strength)
        )
    }

    public func repaired() -> ProceduralGradientField {
        ProceduralGradientField(
            id: id,
            color: color,
            strength: strength,
            spread: spread
        )
    }

    private static func repairedStrength(_ value: Double) -> Double {
        Self.clamped(value, to: strengthRange, fallback: 1)
    }

    private static func repairedSpread(_ value: Double) -> Double {
        Self.clamped(value, to: spreadRange, fallback: 1)
    }

    private static func clamped(
        _ value: Double,
        to range: ClosedRange<Double>,
        fallback: Double
    ) -> Double {
        guard value.isFinite else { return fallback }
        return min(max(value, range.lowerBound), range.upperBound)
    }
}

/// A complete, portable description of a procedural gradient wallpaper.
///
/// The definition is embedded in `WallpaperSource.customGradient`, so custom
/// wallpapers need no auxiliary files and can be fingerprinted atomically by
/// the native lock-screen integration.
public struct ProceduralGradientDefinition: Codable, Equatable, Sendable {
    public static let fieldCountRange = 1...8
    public static let motionSpeedRange = 0.25...3.0
    public static let motionAmountRange = 0.0...1.25
    public static let fieldScaleRange = 0.65...1.8

    public var background: ProceduralRGBA
    public var fields: [ProceduralGradientField]
    public var motionSpeed: Double
    public var motionAmount: Double
    public var fieldScale: Double
    public var motionSeed: UInt64

    public init(
        background: ProceduralRGBA,
        fields: [ProceduralGradientField],
        motionSpeed: Double = 1,
        motionAmount: Double = 1,
        fieldScale: Double = 1,
        motionSeed: UInt64 = 0
    ) {
        self.background = background.repaired()
        self.fields = Self.repairedFields(fields)
        self.motionSpeed = Self.clamped(motionSpeed, to: Self.motionSpeedRange, fallback: 1)
        self.motionAmount = Self.clamped(motionAmount, to: Self.motionAmountRange, fallback: 1)
        self.fieldScale = Self.clamped(fieldScale, to: Self.fieldScaleRange, fallback: 1)
        self.motionSeed = motionSeed
    }

    public var palette: ProceduralScenePalette {
        ProceduralScenePalette(
            background: background.repaired(),
            glows: fields.map(\.effectiveColor)
        )
    }

    public func repaired() -> ProceduralGradientDefinition {
        ProceduralGradientDefinition(
            background: background,
            fields: fields,
            motionSpeed: motionSpeed,
            motionAmount: motionAmount,
            fieldScale: fieldScale,
            motionSeed: motionSeed
        )
    }

    private static func repairedFields(
        _ proposedFields: [ProceduralGradientField]
    ) -> [ProceduralGradientField] {
        var seen = Set<UUID>()
        var result: [ProceduralGradientField] = []
        result.reserveCapacity(min(proposedFields.count, fieldCountRange.upperBound))

        for (ordinal, proposed) in proposedFields.prefix(fieldCountRange.upperBound).enumerated() {
            var field = proposed.repaired()
            var repairAttempt = 0
            while seen.contains(field.id) {
                field.id = deterministicRepairID(ordinal: ordinal, attempt: repairAttempt)
                repairAttempt += 1
            }
            seen.insert(field.id)
            result.append(field)
        }

        if result.isEmpty {
            result.append(
                ProceduralGradientField(
                    id: deterministicRepairID(ordinal: 0, attempt: 0),
                    color: ProceduralRGBA(red: 0.36, green: 0.07, blue: 0.92, alpha: 1),
                    strength: 0.86
                ))
        }
        return result
    }

    /// A stable, private namespace for repairing malformed duplicate identifiers.
    /// Persisted-state repair intentionally does not rewrite the user's only
    /// readable file during load, so random replacement IDs would change source
    /// fingerprints and rebuild compatibility media on every launch.
    private static func deterministicRepairID(ordinal: Int, attempt: Int) -> UUID {
        UUID(
            uuid: (
                0x4D, 0x50, 0x52, 0x47, 0x52, 0x45, 0x50,
                UInt8(truncatingIfNeeded: ordinal),
                0x80, 0x00, 0x00, 0x00, 0x00, 0x00,
                UInt8(truncatingIfNeeded: attempt >> 8),
                UInt8(truncatingIfNeeded: attempt)
            )
        )
    }

    private static func clamped(
        _ value: Double,
        to range: ClosedRange<Double>,
        fallback: Double
    ) -> Double {
        guard value.isFinite else { return fallback }
        return min(max(value, range.lowerBound), range.upperBound)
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

    /// Converts elapsed wall time into the phase for a particular definition.
    /// Motion speed changes loop duration rather than multiplying the sampled
    /// phase, so every supported speed remains perfectly periodic.
    public static func phase(
        elapsed: Double,
        definition: ProceduralGradientDefinition
    ) -> Double {
        let speed = definition.repaired().motionSpeed
        return phase(elapsed: elapsed * speed)
    }

    public static func loopDuration(
        for definition: ProceduralGradientDefinition
    ) -> Double {
        loopDuration / definition.repaired().motionSpeed
    }

    /// Plans a centered aspect-fill crop from the canonical canvas into one display.
    public static func canvasPlan(
        viewportSize: CGSize,
        focalPoint: NormalizedPoint = .center,
        zoom: Double = 1
    ) -> RenderPlan {
        AspectGeometry.plan(
            sourceSize: canonicalSize,
            viewportSize: viewportSize,
            mode: .fill,
            focalPoint: focalPoint,
            zoom: zoom
        )
    }

    /// Samples the original native-Aerial motion equations in normalized canvas space.
    public static func sample(phase: Double) -> ProceduralSceneSample {
        sample(phase: phase, definition: ProceduralScene.aurora.definition)
    }

    /// Samples an arbitrary custom definition. Frequencies remain integral so
    /// the frame at `2π` is exactly the frame at zero for every field count and
    /// motion seed.
    public static func sample(
        phase: Double,
        definition proposedDefinition: ProceduralGradientDefinition
    ) -> ProceduralSceneSample {
        sample(phase: phase, repairedDefinition: proposedDefinition.repaired())
    }

    /// Allocation-free sampling for render loops that already repaired the
    /// definition at their source boundary. Callers must not pass raw decoded
    /// state here; use `sample(phase:definition:)` for untrusted values.
    public static func sample(
        phase: Double,
        repairedDefinition definition: ProceduralGradientDefinition
    ) -> ProceduralSceneSample {
        let phase = normalizedPhase(phase)
        let glows = definition.fields.enumerated().map { index, field in
            let legacyField = index < 3
            let seedOffset = seededPhase(seed: definition.motionSeed, index: index)
            let indexPhase =
                (legacyField
                    ? Double(index) * 2.094_395_102_39
                    : Double(index) * 2.399_963_229_728_653)
                + seedOffset
            let frequency = Double(legacyField ? index + 1 : index % 4 + 1)
            let motionAmount = definition.motionAmount
            let center = NormalizedPoint(
                x: 0.5 + 0.38 * motionAmount * sin(phase * frequency + indexPhase),
                y: 0.5 + 0.40 * motionAmount * cos(phase * (frequency + 1) + indexPhase * 0.7)
            )
            let pulseFrequency = Double(legacyField ? index + 2 : index % 4 + 2)
            let pulse =
                0.5 + 0.5 * motionAmount
                * sin(phase * pulseFrequency + indexPhase)
            let sizeIndex = legacyField ? index : index % 3
            let baseRadius = 0.52 + Double(sizeIndex) * 0.08 + pulse * 0.08
            let fieldSize = definition.fieldScale * field.spread
            let radiusFraction = min(max(baseRadius * fieldSize, 0.18), 1.5)

            let ribbonFrequency = Double(legacyField ? index + 1 : index % 4 + 1)
            let ribbonAngle = phase * ribbonFrequency + indexPhase
            let ribbonCenter = NormalizedPoint(
                x: 0.5 + cos(ribbonAngle) * 0.16 * motionAmount,
                y: 0.5 + sin(ribbonAngle) * 0.16 * motionAmount
            )
            let ribbonDirection = interpolatedRibbonDirection(
                restingAngle: indexPhase + .pi / 2,
                movingAngle: ribbonAngle + .pi / 2,
                phase: phase,
                frequency: ribbonFrequency,
                motionAmount: motionAmount
            )

            return ProceduralGlowSample(
                center: center,
                radiusFraction: radiusFraction,
                ribbonCenter: ribbonCenter,
                ribbonDirection: ribbonDirection,
                ribbonHalfWidthFraction: min(
                    max((0.18 + Double(sizeIndex) * 0.025) * fieldSize, 0.06),
                    0.60
                )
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

    private static func seededPhase(seed: UInt64, index: Int) -> Double {
        guard seed != 0 else { return 0 }
        var value = seed &+ UInt64(index) &* 0x9E37_79B9_7F4A_7C15
        value &+= 0x9E37_79B9_7F4A_7C15
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        value ^= value >> 31
        let unit = Double(value >> 11) / 9_007_199_254_740_992.0
        return unit * 2 * Double.pi
    }

    private static func interpolatedRibbonDirection(
        restingAngle: Double,
        movingAngle: Double,
        phase: Double,
        frequency: Double,
        motionAmount: Double
    ) -> CGVector {
        if motionAmount <= 0 {
            return CGVector(dx: cos(restingAngle), dy: sin(restingAngle))
        }
        if motionAmount >= 1 {
            // Preserve the original built-in calculation bit-for-bit.
            return CGVector(dx: cos(movingAngle), dy: sin(movingAngle))
        }

        // Unit-vector interpolation becomes singular when two directions are
        // opposite at 50% motion. A bounded angular oscillation gives reduced
        // motion a continuous, normalized and still perfectly looping path.
        let reducedAngle =
            restingAngle + sin(phase * frequency) * Double.pi * motionAmount
        return CGVector(dx: cos(reducedAngle), dy: sin(reducedAngle))
    }
}

extension ProceduralScene {
    public var definition: ProceduralGradientDefinition {
        let background: ProceduralRGBA
        let fields: [(color: ProceduralRGBA, strength: Double, spread: Double)]
        let fieldIDs: [UUID]
        let motionSpeed: Double
        let motionAmount: Double
        let fieldScale: Double
        let motionSeed: UInt64

        switch self {
        case .aurora:
            background = ProceduralRGBA(red: 0.008, green: 0.010, blue: 0.052, alpha: 1)
            fields = [
                (ProceduralRGBA(red: 0.36, green: 0.07, blue: 0.92, alpha: 1), 0.86, 1),
                (ProceduralRGBA(red: 0.02, green: 0.46, blue: 1.00, alpha: 1), 0.72, 1),
                (ProceduralRGBA(red: 1.00, green: 0.17, blue: 0.32, alpha: 1), 0.56, 1),
            ]
            fieldIDs = Self.auroraFieldIDs
            motionSpeed = 1
            motionAmount = 1
            fieldScale = 1
            motionSeed = 0
        case .horizon:
            background = ProceduralRGBA(red: 0.020, green: 0.006, blue: 0.025, alpha: 1)
            fields = [
                (ProceduralRGBA(red: 1.00, green: 0.13, blue: 0.07, alpha: 1), 0.78, 1),
                (ProceduralRGBA(red: 1.00, green: 0.50, blue: 0.06, alpha: 1), 0.66, 1),
                (ProceduralRGBA(red: 0.43, green: 0.07, blue: 0.78, alpha: 1), 0.58, 1),
            ]
            fieldIDs = Self.horizonFieldIDs
            motionSpeed = 1
            motionAmount = 1
            fieldScale = 1
            motionSeed = 0
        case .tide:
            background = ProceduralRGBA(red: 0.002, green: 0.012, blue: 0.035, alpha: 1)
            fields = [
                (ProceduralRGBA(red: 0.00, green: 0.34, blue: 0.70, alpha: 1), 0.74, 1),
                (ProceduralRGBA(red: 0.05, green: 0.72, blue: 0.82, alpha: 1), 0.52, 1),
                (ProceduralRGBA(red: 0.17, green: 0.10, blue: 0.68, alpha: 1), 0.66, 1),
            ]
            fieldIDs = Self.tideFieldIDs
            motionSpeed = 1
            motionAmount = 1
            fieldScale = 1
            motionSeed = 0
        case .obsidian:
            background = ProceduralRGBA(red: 0.008, green: 0.008, blue: 0.008, alpha: 1)
            fields = [
                (ProceduralRGBA(red: 0.20, green: 0.20, blue: 0.20, alpha: 1), 0.72, 1.40),
                (ProceduralRGBA(red: 0.10, green: 0.10, blue: 0.10, alpha: 1), 0.80, 1.22),
                (ProceduralRGBA(red: 0.32, green: 0.32, blue: 0.32, alpha: 1), 0.40, 1.10),
            ]
            fieldIDs = Self.obsidianFieldIDs
            motionSpeed = 0.70
            motionAmount = 0.78
            fieldScale = 1.30
            motionSeed = 0x4F42_5349_4449_414E
        case .graphite:
            background = ProceduralRGBA(red: 0.024, green: 0.031, blue: 0.043, alpha: 1)
            fields = [
                (ProceduralRGBA(red: 0.34, green: 0.38, blue: 0.42, alpha: 1), 0.70, 1.40),
                (ProceduralRGBA(red: 0.16, green: 0.19, blue: 0.24, alpha: 1), 0.85, 1.22),
                (ProceduralRGBA(red: 0.08, green: 0.10, blue: 0.13, alpha: 1), 0.95, 1.10),
                (ProceduralRGBA(red: 0.48, green: 0.50, blue: 0.53, alpha: 1), 0.40, 1.42),
            ]
            fieldIDs = Self.graphiteFieldIDs
            motionSpeed = 0.76
            motionAmount = 0.86
            fieldScale = 1.28
            motionSeed = 0x4752_4150_4849_5445
        case .noir:
            background = ProceduralRGBA(red: 0, green: 0, blue: 0, alpha: 1)
            fields = [
                (ProceduralRGBA(red: 0.48, green: 0.48, blue: 0.48, alpha: 1), 0.70, 1.38),
                (ProceduralRGBA(red: 0.18, green: 0.18, blue: 0.18, alpha: 1), 0.75, 1.22),
                (ProceduralRGBA(red: 0.08, green: 0.08, blue: 0.08, alpha: 1), 0.90, 1.10),
            ]
            fieldIDs = Self.noirFieldIDs
            motionSpeed = 0.68
            motionAmount = 0.60
            fieldScale = 1.32
            motionSeed = 0x4E4F_4952
        case .moonlight:
            background = ProceduralRGBA(red: 0.004, green: 0.016, blue: 0.051, alpha: 1)
            fields = [
                (ProceduralRGBA(red: 0.24, green: 0.32, blue: 0.46, alpha: 1), 0.72, 1.40),
                (ProceduralRGBA(red: 0.06, green: 0.16, blue: 0.32, alpha: 1), 0.85, 1.22),
                (ProceduralRGBA(red: 0.03, green: 0.07, blue: 0.18, alpha: 1), 0.95, 1.10),
                (ProceduralRGBA(red: 0.38, green: 0.46, blue: 0.58, alpha: 1), 0.40, 1.42),
            ]
            fieldIDs = Self.moonlightFieldIDs
            motionSpeed = 0.72
            motionAmount = 0.82
            fieldScale = 1.30
            motionSeed = 0x4D4F_4F4E_4C49_5445
        case .ember:
            background = ProceduralRGBA(red: 0.039, green: 0.008, blue: 0.004, alpha: 1)
            fields = [
                (ProceduralRGBA(red: 0.50, green: 0.10, blue: 0.07, alpha: 1), 0.72, 1.40),
                (ProceduralRGBA(red: 0.42, green: 0.16, blue: 0.03, alpha: 1), 0.82, 1.22),
                (ProceduralRGBA(red: 0.20, green: 0.03, blue: 0.02, alpha: 1), 0.95, 1.10),
                (ProceduralRGBA(red: 0.60, green: 0.32, blue: 0.05, alpha: 1), 0.38, 1.42),
            ]
            fieldIDs = Self.emberFieldIDs
            motionSpeed = 0.76
            motionAmount = 0.88
            fieldScale = 1.28
            motionSeed = 0x454D_4245_52
        case .blackGlass:
            background = ProceduralRGBA(red: 0.004, green: 0.008, blue: 0.016, alpha: 1)
            fields = [
                (ProceduralRGBA(red: 0.34, green: 0.38, blue: 0.44, alpha: 1), 0.68, 1.40),
                (ProceduralRGBA(red: 0.12, green: 0.20, blue: 0.32, alpha: 1), 0.82, 1.22),
                (ProceduralRGBA(red: 0.05, green: 0.07, blue: 0.10, alpha: 1), 0.95, 1.10),
                (ProceduralRGBA(red: 0.46, green: 0.50, blue: 0.56, alpha: 1), 0.36, 1.42),
            ]
            fieldIDs = Self.blackGlassFieldIDs
            motionSpeed = 0.68
            motionAmount = 0.48
            fieldScale = 1.32
            motionSeed = 0x424C_4B47_4C41_5353
        }

        precondition(fieldIDs.count == fields.count)
        return ProceduralGradientDefinition(
            background: background,
            fields: zip(fieldIDs, fields).map { id, field in
                ProceduralGradientField(
                    id: id,
                    color: field.color,
                    strength: field.strength,
                    spread: field.spread
                )
            },
            motionSpeed: motionSpeed,
            motionAmount: motionAmount,
            fieldScale: fieldScale,
            motionSeed: motionSeed
        )
    }

    public var palette: ProceduralScenePalette {
        definition.palette
    }

    private static let auroraFieldIDs = fixedFieldIDs(namespace: 0xA0, count: 3)
    private static let horizonFieldIDs = fixedFieldIDs(namespace: 0xB0, count: 3)
    private static let tideFieldIDs = fixedFieldIDs(namespace: 0xC0, count: 3)
    private static let obsidianFieldIDs = fixedFieldIDs(namespace: 0xD0, count: 3)
    private static let graphiteFieldIDs = fixedFieldIDs(namespace: 0xE0, count: 4)
    private static let noirFieldIDs = fixedFieldIDs(namespace: 0xF0, count: 3)
    private static let moonlightFieldIDs = fixedFieldIDs(namespace: 0x10, count: 4)
    private static let emberFieldIDs = fixedFieldIDs(namespace: 0x20, count: 4)
    private static let blackGlassFieldIDs = fixedFieldIDs(namespace: 0x30, count: 4)

    private static func fixedFieldIDs(namespace: UInt8, count: Int) -> [UUID] {
        precondition((1...Int(UInt8.max)).contains(count))
        return (1...count).map { index in
            UUID(
                uuid: (
                    namespace, 0x00, 0x00, 0x00,
                    0x00, 0x00,
                    0x40, 0x00,
                    0x80, 0x00,
                    0x00, 0x00, 0x00, 0x00, 0x00, UInt8(index)
                )
            )
        }
    }
}
