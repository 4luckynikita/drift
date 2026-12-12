import Foundation

/// The pixel model for procedural gradients.
///
/// Every pixel is a weighted average of the definition's colors, mixed in
/// OKLab. Because the result is always a blend of colors the user picked, any
/// palette stays vivid: nothing drifts toward white the way additive glows do,
/// and complementary colors meet through a clean perceptual midpoint instead of
/// gray mud. Field strength sets a color's relative weight and spread sets its
/// reach. With two or more fields the colors share the whole canvas, so the
/// background never leaks through as dark blobs; a single-field gradient
/// fades from its color into the background instead.
///
/// The field is smooth by construction, so callers evaluate it on a small grid
/// and let the GPU upscale it.
public enum ProceduralColorField {
    /// Grid used for live and encoded rendering. The gradient carries no detail
    /// finer than a few percent of the canvas, so a bicubic upscale from this
    /// size is visually identical to evaluating every display pixel.
    public static let gridWidth = 192
    public static let gridHeight = 108

    /// Background weight relative to a full-strength field at its center, used
    /// only for single-field gradients.
    static let backgroundWeight = 0.02
    /// Gaussian reach of a field with spread 1 and field scale 1, in units of
    /// the canvas height.
    static let baseReach = 0.46
    static let canvasAspect = 16.0 / 9.0
    static let maximumChromaBoost = 1.8
    /// Motion amounts at or below this are treated as still, both here and by
    /// the live renderer's decision to keep drawing frames.
    public static let stillMotionThreshold = 0.000_1

    public struct Node: Equatable, Sendable {
        /// Normalized canvas position, origin bottom-left.
        public var x: Double
        public var y: Double
        /// Gaussian sigma in canvas-height units.
        public var reach: Double
        public var weight: Double
        public var lab: SIMD3<Double>
        /// OKLab chroma of `lab`, cached for the per-pixel mix.
        public var chroma: Double
    }

    /// Field positions for a phase. Every path uses whole-number frequencies
    /// or whole turns, so `phase` 0 and 2π are the same frame.
    public static func nodes(
        phase: Double,
        repairedDefinition definition: ProceduralGradientDefinition
    ) -> [Node] {
        let count = definition.fields.count
        let motion = definition.motionAmount
        let seedAngle = seededUnit(definition.motionSeed, salt: 0x51) * 2 * .pi
        // Orbit direction varies with the seed.
        let turn: Double = seededUnit(definition.motionSeed, salt: 0x52) < 0.5 ? 1 : -1
        return definition.fields.enumerated().map { index, field in
            // Home offset from the canvas center: a ring for small palettes, a
            // sunflower spiral for larger ones so the middle is covered too.
            let homeRadius: Double
            let homeAngle: Double
            if count == 1 {
                (homeRadius, homeAngle) = (0, 0)
            } else if count <= 4 {
                homeRadius = 0.34
                homeAngle = seedAngle + Double(index) / Double(count) * 2 * .pi
            } else {
                homeRadius = 0.4 * ((Double(index) + 0.5) / Double(count)).squareRoot()
                homeAngle = seedAngle + Double(index) * 2.399_963_229_728_653
            }
            let offset = seededUnit(definition.motionSeed, salt: UInt64(index)) * 2 * .pi
            let frequency = Double(1 + index % 3)

            let x: Double
            let y: Double
            switch definition.motionStyle {
            case .drift:
                // Each color sways around its home and keeps its territory.
                let drift = 0.13 * motion
                x =
                    0.5 + homeRadius * cos(homeAngle)
                    + drift * sin(phase * frequency + offset) / canvasAspect * 1.4
                y =
                    0.5 + homeRadius * sin(homeAngle)
                    + drift * cos(phase * (frequency + 1) + offset * 1.7)
            case .orbit:
                // The arrangement turns once per loop, so every color passes
                // over every side of the screen. The ring breathes in and out
                // so colors also cross the middle. A single color circles.
                let spin = motion > stillMotionThreshold ? turn * phase : 0
                let base = count == 1 ? 0.28 : homeRadius
                let breathe = 1 + 0.45 * min(motion, 1) * sin(2 * phase + offset)
                let angle = homeAngle + spin
                x = 0.5 + base * breathe * cos(angle)
                y = 0.5 + base * breathe * sin(angle)
            case .wander:
                // Independent Lissajous paths spanning the canvas. Distinct
                // frequency pairs keep colors from moving in lockstep.
                let pairs: [(Double, Double)] = [
                    (1, 2), (2, 1), (1, 1), (2, 3), (3, 2), (1, 3), (3, 1), (2, 1),
                ]
                let (fx, fy) = pairs[index % pairs.count]
                let amplitude = 0.36 * min(motion, 1.25)
                let rest = (
                    x: 0.5 + homeRadius * cos(homeAngle) * (1 - min(motion, 1)),
                    y: 0.5 + homeRadius * sin(homeAngle) * (1 - min(motion, 1))
                )
                x = rest.x + amplitude * sin(fx * phase + homeAngle + offset)
                y = rest.y + amplitude * sin(fy * phase + offset * 1.3)
            }
            let pulse = 1 + 0.14 * motion * sin(phase * Double(1 + (index + 1) % 3) + offset)
            // Fields sit closer together as the palette grows; shrinking the
            // reach with them keeps every color its own territory.
            let crowding = pow(3 / Double(max(count, 3)), 0.6)
            let reach = baseReach * crowding * field.spread * definition.fieldScale * pulse
            let lab = OKLab.fromSRGB(field.color)
            return Node(
                x: x,
                y: y,
                reach: reach,
                weight: field.strength * field.color.alpha,
                lab: lab,
                chroma: (lab.y * lab.y + lab.z * lab.z).squareRoot()
            )
        }
    }

    /// Linear-sRGB color at a normalized canvas point.
    public static func linearColor(
        x: Double,
        y: Double,
        nodes: [Node],
        backgroundLab: SIMD3<Double>
    ) -> SIMD3<Double> {
        let falloffs = nodes.map { node in
            let dx = (x - node.x) * canvasAspect
            let dy = y - node.y
            return exp(-(dx * dx + dy * dy) / (2 * node.reach * node.reach))
        }
        return mixedColor(nodes: nodes, falloffs: falloffs, backgroundLab: backgroundLab)
    }

    /// Fills `buffer` with `width * height` premultiplied RGBA float pixels in
    /// linear sRGB, rows ordered bottom to top to match Core Image.
    ///
    /// The Gaussian falloff separates into a column factor times a row factor,
    /// so each frame needs only `fields * (width + height)` exponentials.
    public static func render(
        phase: Double,
        repairedDefinition definition: ProceduralGradientDefinition,
        width: Int = gridWidth,
        height: Int = gridHeight,
        into buffer: UnsafeMutableBufferPointer<Float>
    ) {
        precondition(width > 0 && height > 0 && buffer.count >= width * height * 4)
        let nodes = nodes(phase: phase, repairedDefinition: definition)
        let backgroundLab = OKLab.fromSRGB(definition.background)
        let count = nodes.count
        // Node-major tables: falloff for node `n` at column `c` is
        // `columns[n * width + c]`.
        var columns = [Double](repeating: 0, count: count * width)
        var rows = [Double](repeating: 0, count: count * height)
        for (n, node) in nodes.enumerated() {
            let scale = 1 / (2 * node.reach * node.reach)
            for column in 0..<width {
                let dx = ((Double(column) + 0.5) / Double(width) - node.x) * canvasAspect
                columns[n * width + column] = exp(-dx * dx * scale)
            }
            for row in 0..<height {
                let dy = (Double(row) + 0.5) / Double(height) - node.y
                rows[n * height + row] = exp(-dy * dy * scale)
            }
        }
        var falloffs = [Double](repeating: 0, count: count)
        var offset = 0
        for row in 0..<height {
            for column in 0..<width {
                for n in 0..<count {
                    falloffs[n] = columns[n * width + column] * rows[n * height + row]
                }
                let color = mixedColor(nodes: nodes, falloffs: falloffs, backgroundLab: backgroundLab)
                buffer[offset] = Float(min(max(color.x, 0), 1))
                buffer[offset + 1] = Float(min(max(color.y, 0), 1))
                buffer[offset + 2] = Float(min(max(color.z, 0), 1))
                buffer[offset + 3] = 1
                offset += 4
            }
        }
    }

    /// Weighted OKLab mix for one pixel.
    ///
    /// With two or more fields only the fields take part, so the background
    /// cannot show through however narrow they are. Falloffs stay far above
    /// Double's underflow range for every allowed spread, scale and canvas
    /// distance (the smallest is near 1e-195).
    @inline(__always)
    private static func mixedColor(
        nodes: [Node],
        falloffs: [Double],
        backgroundLab: SIMD3<Double>
    ) -> SIMD3<Double> {
        var sum = SIMD3<Double>.zero
        var chroma = 0.0
        var total = 0.0
        if nodes.count == 1 {
            // A single color fades into the background.
            sum = backgroundLab * backgroundWeight
            chroma =
                (backgroundLab.y * backgroundLab.y + backgroundLab.z * backgroundLab.z)
                .squareRoot() * backgroundWeight
            total = backgroundWeight
        }
        for n in 0..<nodes.count where nodes[n].weight > 0 {
            let weight = nodes[n].weight * falloffs[n]
            sum += nodes[n].lab * weight
            chroma += nodes[n].chroma * weight
            total += weight
        }
        // Only reachable when every field has zero strength.
        guard total > 0 else { return OKLab.toLinearSRGB(backgroundLab) }
        var mixed = sum / total
        // Averaging opposite hues cancels their chroma, so blue and orange
        // would meet through gray. Restore part of the lost chroma. The cap
        // keeps the result continuous where the average passes through zero.
        let mixedChroma = (mixed.y * mixed.y + mixed.z * mixed.z).squareRoot()
        if mixedChroma > 1e-6 {
            let boost = min((chroma / total) / mixedChroma, maximumChromaBoost)
            mixed.y *= boost
            mixed.z *= boost
        }
        return OKLab.toLinearSRGB(mixed)
    }

    private static func seededUnit(_ seed: UInt64, salt: UInt64) -> Double {
        var value = seed &+ salt &* 0x9E37_79B9_7F4A_7C15 &+ 0x9E37_79B9_7F4A_7C15
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        value ^= value >> 31
        return Double(value >> 11) / 9_007_199_254_740_992.0
    }
}

/// Björn Ottosson's OKLab, a perceptual space where averaging two colors gives
/// the midpoint a viewer expects.
public enum OKLab {
    public static func fromSRGB(_ color: ProceduralRGBA) -> SIMD3<Double> {
        fromLinearSRGB(
            SIMD3(decode(color.red), decode(color.green), decode(color.blue))
        )
    }

    public static func fromLinearSRGB(_ c: SIMD3<Double>) -> SIMD3<Double> {
        let l = cbrt(0.412_221_470_8 * c.x + 0.536_332_536_3 * c.y + 0.051_445_992_9 * c.z)
        let m = cbrt(0.211_903_498_2 * c.x + 0.680_699_545_1 * c.y + 0.107_396_956_6 * c.z)
        let s = cbrt(0.088_302_461_9 * c.x + 0.281_718_837_6 * c.y + 0.629_978_700_5 * c.z)
        return SIMD3(
            0.210_454_255_3 * l + 0.793_617_785_0 * m - 0.004_072_046_8 * s,
            1.977_998_495_1 * l - 2.428_592_205_0 * m + 0.450_593_709_9 * s,
            0.025_904_037_1 * l + 0.782_771_766_2 * m - 0.808_675_766_0 * s
        )
    }

    public static func toLinearSRGB(_ lab: SIMD3<Double>) -> SIMD3<Double> {
        let l = lab.x + 0.396_337_777_4 * lab.y + 0.215_803_757_3 * lab.z
        let m = lab.x - 0.105_561_345_8 * lab.y - 0.063_854_172_8 * lab.z
        let s = lab.x - 0.089_484_177_5 * lab.y - 1.291_485_548_0 * lab.z
        let l3 = l * l * l, m3 = m * m * m, s3 = s * s * s
        return SIMD3(
            4.076_741_662_1 * l3 - 3.307_711_591_3 * m3 + 0.230_969_929_2 * s3,
            -1.268_438_004_6 * l3 + 2.609_757_401_1 * m3 - 0.341_319_396_5 * s3,
            -0.004_196_086_3 * l3 - 0.703_418_614_7 * m3 + 1.707_614_701_0 * s3
        )
    }

    static func decode(_ value: Double) -> Double {
        value <= 0.040_45 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }
}
