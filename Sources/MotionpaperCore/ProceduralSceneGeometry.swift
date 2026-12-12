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

/// How a gradient's colors travel over one loop.
public enum ProceduralMotionStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Each color sways around its own spot. Calm; colors keep their territory.
    case drift
    /// The whole arrangement circles the canvas, so every color sweeps across
    /// the full screen once per loop.
    case orbit
    /// Each color follows its own looping path across the canvas, crossing the
    /// others.
    case wander

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .drift: "Drift"
        case .orbit: "Orbit"
        case .wander: "Wander"
        }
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
    public var motionStyle: ProceduralMotionStyle

    public init(
        background: ProceduralRGBA,
        fields: [ProceduralGradientField],
        motionSpeed: Double = 1,
        motionAmount: Double = 1,
        fieldScale: Double = 1,
        motionSeed: UInt64 = 0,
        motionStyle: ProceduralMotionStyle = .drift
    ) {
        self.motionStyle = motionStyle
        self.background = background.repaired()
        self.fields = Self.repairedFields(fields)
        self.motionSpeed = Self.clamped(motionSpeed, to: Self.motionSpeedRange, fallback: 1)
        self.motionAmount = Self.clamped(motionAmount, to: Self.motionAmountRange, fallback: 1)
        self.fieldScale = Self.clamped(fieldScale, to: Self.fieldScaleRange, fallback: 1)
        self.motionSeed = motionSeed
    }

    public func repaired() -> ProceduralGradientDefinition {
        ProceduralGradientDefinition(
            background: background,
            fields: fields,
            motionSpeed: motionSpeed,
            motionAmount: motionAmount,
            fieldScale: fieldScale,
            motionSeed: motionSeed,
            motionStyle: motionStyle
        )
    }

    private enum CodingKeys: String, CodingKey {
        case background, fields, motionSpeed, motionAmount, fieldScale, motionSeed, motionStyle
    }

    /// Gradients saved before movement styles existed decode as `drift`, the
    /// only motion they had. Values are stored as decoded; repair stays at the
    /// persistence and source boundaries, as before.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        background = try container.decode(ProceduralRGBA.self, forKey: .background)
        fields = try container.decode([ProceduralGradientField].self, forKey: .fields)
        motionSpeed = try container.decode(Double.self, forKey: .motionSpeed)
        motionAmount = try container.decode(Double.self, forKey: .motionAmount)
        fieldScale = try container.decode(Double.self, forKey: .fieldScale)
        motionSeed = try container.decode(UInt64.self, forKey: .motionSeed)
        motionStyle =
            try container.decodeIfPresent(ProceduralMotionStyle.self, forKey: .motionStyle) ?? .drift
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
        // Color presets travel the whole screen; dark presets let their pools
        // of light roam.
        let motionStyle: ProceduralMotionStyle = Self.colorCollection.contains(self) ? .orbit : .wander

        switch self {
        case .aurora:
            background = ProceduralRGBA(red: 0.008, green: 0.010, blue: 0.052, alpha: 1)
            fields = [
                (ProceduralRGBA(red: 0.36, green: 0.07, blue: 0.92, alpha: 1), 0.86, 1),
                (ProceduralRGBA(red: 0.02, green: 0.46, blue: 1.00, alpha: 1), 0.72, 1),
                (ProceduralRGBA(red: 0.96, green: 0.20, blue: 0.62, alpha: 1), 0.70, 1),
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
                (ProceduralRGBA(red: 0.012, green: 0.012, blue: 0.012, alpha: 1), 1.00, 1.10),
                (ProceduralRGBA(red: 0.300, green: 0.300, blue: 0.300, alpha: 1), 0.80, 0.80),
                (ProceduralRGBA(red: 0.070, green: 0.070, blue: 0.070, alpha: 1), 1.00, 1.00),
            ]
            fieldIDs = Self.obsidianFieldIDs
            motionSpeed = 0.70
            motionAmount = 0.78
            fieldScale = 1.00
            motionSeed = 0x4F42_5349_4449_414E
        case .graphite:
            background = ProceduralRGBA(red: 0.024, green: 0.031, blue: 0.043, alpha: 1)
            fields = [
                (ProceduralRGBA(red: 0.030, green: 0.040, blue: 0.050, alpha: 1), 1.00, 1.10),
                (ProceduralRGBA(red: 0.360, green: 0.400, blue: 0.450, alpha: 1), 0.85, 0.85),
                (ProceduralRGBA(red: 0.120, green: 0.140, blue: 0.180, alpha: 1), 1.00, 1.00),
                (ProceduralRGBA(red: 0.060, green: 0.070, blue: 0.090, alpha: 1), 1.00, 1.00),
            ]
            fieldIDs = Self.graphiteFieldIDs
            motionSpeed = 0.76
            motionAmount = 0.86
            fieldScale = 1.00
            motionSeed = 0x4752_4150_4849_5445
        case .noir:
            background = ProceduralRGBA(red: 0, green: 0, blue: 0, alpha: 1)
            fields = [
                (ProceduralRGBA(red: 0.000, green: 0.000, blue: 0.000, alpha: 1), 1.00, 1.00),
                (ProceduralRGBA(red: 0.620, green: 0.620, blue: 0.620, alpha: 1), 0.80, 0.95),
                (ProceduralRGBA(red: 0.020, green: 0.020, blue: 0.020, alpha: 1), 1.00, 1.00),
            ]
            fieldIDs = Self.noirFieldIDs
            motionSpeed = 0.68
            motionAmount = 0.60
            fieldScale = 1.00
            motionSeed = 0x4E4F_4952
        case .moonlight:
            background = ProceduralRGBA(red: 0.004, green: 0.016, blue: 0.051, alpha: 1)
            fields = [
                (ProceduralRGBA(red: 0.010, green: 0.020, blue: 0.060, alpha: 1), 1.00, 1.10),
                (ProceduralRGBA(red: 0.300, green: 0.400, blue: 0.580, alpha: 1), 0.85, 0.80),
                (ProceduralRGBA(red: 0.050, green: 0.120, blue: 0.260, alpha: 1), 1.00, 1.00),
                (ProceduralRGBA(red: 0.020, green: 0.040, blue: 0.120, alpha: 1), 1.00, 1.00),
            ]
            fieldIDs = Self.moonlightFieldIDs
            motionSpeed = 0.72
            motionAmount = 0.82
            fieldScale = 1.00
            motionSeed = 0x4D4F_4F4E_4C49_5445
        case .ember:
            background = ProceduralRGBA(red: 0.039, green: 0.008, blue: 0.004, alpha: 1)
            fields = [
                (ProceduralRGBA(red: 0.030, green: 0.006, blue: 0.004, alpha: 1), 1.00, 1.10),
                (ProceduralRGBA(red: 0.620, green: 0.160, blue: 0.040, alpha: 1), 0.85, 0.75),
                (ProceduralRGBA(red: 0.220, green: 0.040, blue: 0.020, alpha: 1), 1.00, 1.00),
                (ProceduralRGBA(red: 0.080, green: 0.015, blue: 0.010, alpha: 1), 1.00, 1.00),
            ]
            fieldIDs = Self.emberFieldIDs
            motionSpeed = 0.76
            motionAmount = 0.88
            fieldScale = 1.00
            motionSeed = 0x454D_4245_52
        case .blackGlass:
            background = ProceduralRGBA(red: 0.004, green: 0.008, blue: 0.016, alpha: 1)
            fields = [
                (ProceduralRGBA(red: 0.004, green: 0.008, blue: 0.016, alpha: 1), 1.00, 1.10),
                (ProceduralRGBA(red: 0.220, green: 0.300, blue: 0.420, alpha: 1), 0.80, 0.70),
                (ProceduralRGBA(red: 0.030, green: 0.060, blue: 0.100, alpha: 1), 1.00, 1.00),
                (ProceduralRGBA(red: 0.100, green: 0.140, blue: 0.200, alpha: 1), 0.90, 0.90),
            ]
            fieldIDs = Self.blackGlassFieldIDs
            motionSpeed = 0.68
            motionAmount = 0.48
            fieldScale = 1.00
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
            motionSeed: motionSeed,
            motionStyle: motionStyle
        )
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
