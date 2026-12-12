import XCTest
import simd

@testable import MotionpaperCore

final class ProceduralColorFieldTests: XCTestCase {
    private func rgba(_ r: Double, _ g: Double, _ b: Double) -> ProceduralRGBA {
        ProceduralRGBA(red: r, green: g, blue: b, alpha: 1)
    }

    private func definition(
        _ colors: [ProceduralRGBA],
        background: ProceduralRGBA = ProceduralRGBA(red: 0, green: 0, blue: 0, alpha: 1),
        seed: UInt64 = 7
    ) -> ProceduralGradientDefinition {
        ProceduralGradientDefinition(
            background: background,
            fields: colors.map { ProceduralGradientField(color: $0) },
            motionSeed: seed
        ).repaired()
    }

    private func encode(_ linear: Double) -> Double {
        linear <= 0.003_130_8 ? linear * 12.92 : 1.055 * pow(linear, 1 / 2.4) - 0.055
    }

    func testOKLabRoundTripsSRGBColors() {
        for color in [rgba(1, 0, 0), rgba(0.2, 0.6, 0.9), rgba(0.02, 0.02, 0.02), rgba(1, 1, 1)] {
            let linear = OKLab.toLinearSRGB(OKLab.fromSRGB(color))
            XCTAssertEqual(encode(linear.x), color.red, accuracy: 1e-6)
            XCTAssertEqual(encode(linear.y), color.green, accuracy: 1e-6)
            XCTAssertEqual(encode(linear.z), color.blue, accuracy: 1e-6)
        }
    }

    func testLoopIsSeamlessAndPhaseIsFinite() {
        let gradient = definition([rgba(1, 0.2, 0.5), rgba(0.2, 0.4, 1), rgba(1, 0.6, 0.1), rgba(0, 1, 0.5)])
        let start = ProceduralColorField.nodes(phase: 0, repairedDefinition: gradient)
        let end = ProceduralColorField.nodes(phase: 2 * .pi, repairedDefinition: gradient)
        XCTAssertEqual(start.map(\.x), end.map(\.x), accuracy: 1e-9)
        XCTAssertEqual(start.map(\.y), end.map(\.y), accuracy: 1e-9)
        XCTAssertEqual(start.map(\.reach), end.map(\.reach), accuracy: 1e-9)
        XCTAssertNotEqual(
            ProceduralColorField.nodes(phase: 0, repairedDefinition: gradient),
            ProceduralColorField.nodes(phase: 1, repairedDefinition: gradient)
        )
    }

    func testZeroMotionFreezesTheField() {
        var gradient = definition([rgba(1, 0, 0), rgba(0, 0, 1)])
        gradient.motionAmount = 0
        XCTAssertEqual(
            ProceduralColorField.nodes(phase: 0, repairedDefinition: gradient),
            ProceduralColorField.nodes(phase: 2.4, repairedDefinition: gradient)
        )
    }

    /// The core promise: any palette renders as a blend of its own colors.
    /// Pure white and pure black backgrounds must not wash out or dim it.
    func testPixelsStayWithinTheChosenColorsAndOffWhite() {
        let colors = [rgba(1, 0.24, 0.5), rgba(0.18, 0.42, 1), rgba(1, 0.62, 0.11)]
        for background in [rgba(1, 1, 1), rgba(0, 0, 0)] {
            let gradient = definition(colors, background: background)
            let count = 32 * 18 * 4
            var pixels = [Float](repeating: -1, count: count)
            pixels.withUnsafeMutableBufferPointer {
                ProceduralColorField.render(
                    phase: 1.3, repairedDefinition: gradient, width: 32, height: 18, into: $0)
            }
            var maxChroma = 0.0
            var minChroma = 1.0
            for index in stride(from: 0, to: count, by: 4) {
                let linear = (0..<3).map { Double(pixels[index + $0]) }
                XCTAssertTrue(linear.allSatisfy { (0...1).contains($0) })
                XCTAssertEqual(pixels[index + 3], 1)
                let rgb = linear.map(encode)
                let chroma = (rgb.max() ?? 0) - (rgb.min() ?? 0)
                maxChroma = max(maxChroma, chroma)
                // Every pixel is a saturated blend: no white wash from a white
                // background and no dark blob from a black one.
                minChroma = min(minChroma, chroma)
                XCTAssertGreaterThan(rgb.max() ?? 0, 0.6)
            }
            // Even where blue meets orange the blend keeps visible color
            // (measured 0.15); a gray wash would be near zero.
            XCTAssertGreaterThan(minChroma, 0.12)
            XCTAssertGreaterThan(maxChroma, 0.6)
        }
    }

    /// Each color must stay recognizable: at its own field center the
    /// rendered pixel is closer to it than to any other palette color. Six or
    /// more saturated hues can absorb a neighbor, so this covers typical
    /// two-to-four color palettes.
    func testEachChosenColorRemainsRecognizable() {
        for colors in [
            [rgba(1, 0.24, 0.5), rgba(0.18, 0.42, 1), rgba(1, 0.62, 0.11)],
            [rgba(1, 0.82, 0.86), rgba(0.71, 0.92, 0.84), rgba(0.78, 0.81, 0.92), rgba(1, 0.85, 0.76)],
        ] {
            let gradient = definition(colors)
            let nodes = ProceduralColorField.nodes(phase: 0.5, repairedDefinition: gradient)
            let background = OKLab.fromSRGB(gradient.background)
            let palette = colors.map(OKLab.fromSRGB)
            for (index, node) in nodes.enumerated() {
                let rendered = OKLab.fromLinearSRGB(
                    ProceduralColorField.linearColor(
                        x: node.x, y: node.y, nodes: nodes, backgroundLab: background))
                let distances = palette.map { simd_length($0 - rendered) }
                XCTAssertEqual(distances.firstIndex(of: distances.min()!), index, "\(colors[index]) is lost")
            }
        }
    }

    /// Narrow fields must not underflow and let the background show through
    /// in a multi-color gradient (found in review: 96% background in corners).
    func testNarrowFieldsNeverRevealTheBackground() {
        for background in [rgba(1, 1, 1), rgba(0, 0, 0)] {
            var gradient = definition([rgba(1, 0, 0), rgba(0, 0, 1)], background: background)
            gradient.motionAmount = 0
            gradient.fieldScale = ProceduralGradientDefinition.fieldScaleRange.lowerBound
            gradient.fields = gradient.fields.map {
                var field = $0
                field.spread = ProceduralGradientField.spreadRange.lowerBound
                return field
            }
            gradient = gradient.repaired()
            var pixels = [Float](repeating: 0, count: 192 * 108 * 4)
            pixels.withUnsafeMutableBufferPointer {
                ProceduralColorField.render(phase: 0, repairedDefinition: gradient, into: $0)
            }
            for index in stride(from: 0, to: pixels.count, by: 4) {
                // Every pixel is a red-blue blend: green stays near zero, which
                // neither a white nor a black background would allow alongside
                // a visible red or blue.
                XCTAssertLessThan(pixels[index + 1], 0.05)
                XCTAssertGreaterThan(max(pixels[index], pixels[index + 2]), 0.2)
            }
        }
    }

    func testZeroStrengthPaletteFallsBackToBackground() {
        let background = rgba(0.2, 0.4, 0.6)
        let gradient = ProceduralGradientDefinition(
            background: background,
            fields: [
                ProceduralGradientField(color: rgba(1, 0, 0), strength: 0),
                ProceduralGradientField(color: rgba(0, 1, 0), strength: 0),
            ]
        ).repaired()
        let nodes = ProceduralColorField.nodes(phase: 0, repairedDefinition: gradient)
        let linear = ProceduralColorField.linearColor(
            x: 0.1, y: 0.9, nodes: nodes, backgroundLab: OKLab.fromSRGB(background))
        XCTAssertEqual(encode(linear.x), 0.2, accuracy: 1e-6)
        XCTAssertEqual(encode(linear.z), 0.6, accuracy: 1e-6)
    }

    func testEveryMovementStyleLoopsSeamlesslyAndFreezesWithoutMotion() {
        for style in ProceduralMotionStyle.allCases {
            for count in [1, 3, 6] {
                var gradient = definition(Array(repeating: rgba(1, 0.3, 0.5), count: count))
                gradient.motionStyle = style
                let start = ProceduralColorField.nodes(phase: 0, repairedDefinition: gradient)
                let end = ProceduralColorField.nodes(phase: 2 * .pi, repairedDefinition: gradient)
                XCTAssertEqual(start.map(\.x), end.map(\.x), accuracy: 1e-9)
                XCTAssertEqual(start.map(\.y), end.map(\.y), accuracy: 1e-9)
                gradient.motionAmount = 0
                XCTAssertEqual(
                    ProceduralColorField.nodes(phase: 0, repairedDefinition: gradient),
                    ProceduralColorField.nodes(phase: 2.2, repairedDefinition: gradient),
                    "\(style) moves at zero motion"
                )
            }
        }
    }

    /// The reason Orbit and Wander exist: with Drift a color keeps its side of
    /// the screen, while the traveling styles carry every color across both
    /// halves during one loop.
    func testTravelingStylesCarryEveryColorAcrossTheScreen() {
        for style in ProceduralMotionStyle.allCases {
            var gradient = definition([rgba(1, 0, 0), rgba(0, 0, 1), rgba(0, 1, 0)])
            gradient.motionStyle = style
            let samples = (0..<120).map {
                ProceduralColorField.nodes(phase: Double($0) / 120 * 2 * .pi, repairedDefinition: gradient)
            }
            for index in 0..<3 {
                let xs = samples.map { $0[index].x }
                let crossesMiddle = xs.min()! < 0.4 && xs.max()! > 0.6
                if style == .drift {
                    XCTAssertFalse(crossesMiddle, "drift should keep color \(index) in place")
                } else {
                    XCTAssertTrue(crossesMiddle, "\(style) leaves color \(index) on one side")
                }
            }
        }
    }

    func testGradientsSavedBeforeMovementStylesDecodeAsDrift() throws {
        var gradient = definition([rgba(1, 0, 0), rgba(0, 0, 1)])
        gradient.motionStyle = .wander
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(gradient)) as! [String: Any]
        XCTAssertEqual(json["motionStyle"] as? String, "wander")
        json["motionStyle"] = nil
        let legacy = try JSONDecoder().decode(
            ProceduralGradientDefinition.self,
            from: JSONSerialization.data(withJSONObject: json)
        )
        XCTAssertEqual(legacy.motionStyle, .drift)
        XCTAssertEqual(legacy.fields, gradient.fields)
    }

    func testEveryBuiltInRendersFiniteDistinctFrames() {
        for scene in ProceduralScene.allCases {
            let gradient = scene.definition.repaired()
            var a = [Float](repeating: 0, count: 16 * 9 * 4)
            var b = a
            a.withUnsafeMutableBufferPointer {
                ProceduralColorField.render(phase: 0, repairedDefinition: gradient, width: 16, height: 9, into: $0)
            }
            b.withUnsafeMutableBufferPointer {
                ProceduralColorField.render(phase: 2, repairedDefinition: gradient, width: 16, height: 9, into: $0)
            }
            XCTAssertTrue(a.allSatisfy(\.isFinite), scene.name)
            XCTAssertNotEqual(a, b, "\(scene.name) does not move")
        }
    }
}

private func XCTAssertEqual(
    _ lhs: [Double], _ rhs: [Double], accuracy: Double,
    file: StaticString = #filePath, line: UInt = #line
) {
    XCTAssertEqual(lhs.count, rhs.count, file: file, line: line)
    for (l, r) in zip(lhs, rhs) {
        XCTAssertEqual(l, r, accuracy: accuracy, file: file, line: line)
    }
}
