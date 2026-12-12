import CoreGraphics
import XCTest

@testable import MotionpaperCore

final class ProceduralSceneGeometryTests: XCTestCase {
    func testPhaseWrapsAtTheCanonicalLoopDuration() {
        XCTAssertEqual(ProceduralSceneGeometry.phase(elapsed: 0), 0)
        XCTAssertEqual(ProceduralSceneGeometry.phase(elapsed: 2.5), .pi / 2, accuracy: 1e-12)
        XCTAssertEqual(ProceduralSceneGeometry.phase(elapsed: 10), 0)
        XCTAssertEqual(ProceduralSceneGeometry.phase(elapsed: 12.5), .pi / 2, accuracy: 1e-12)
        XCTAssertEqual(ProceduralSceneGeometry.phase(elapsed: 102.5), .pi / 2, accuracy: 1e-12)
    }

    func testPhaseHandlesNegativeAndNonfiniteElapsedTime() {
        XCTAssertEqual(ProceduralSceneGeometry.phase(elapsed: -2.5), .pi * 1.5, accuracy: 1e-12)
        XCTAssertEqual(ProceduralSceneGeometry.phase(elapsed: -10), 0)
        XCTAssertEqual(ProceduralSceneGeometry.phase(elapsed: .nan), 0)
        XCTAssertEqual(ProceduralSceneGeometry.phase(elapsed: .infinity), 0)
        XCTAssertEqual(ProceduralSceneGeometry.phase(elapsed: -.infinity), 0)
    }

    func testGlowRadiiStayWithinCanonicalLongEdgeBounds() {
        let expectedBounds = [
            0.52...0.60,
            0.60...0.68,
            0.68...0.76,
        ]
        let canonicalLongEdge = max(
            ProceduralSceneGeometry.canonicalSize.width,
            ProceduralSceneGeometry.canonicalSize.height
        )

        for step in 0...720 {
            let phase = Double(step) / 720 * 2 * Double.pi
            let sample = ProceduralSceneGeometry.sample(phase: phase)
            XCTAssertEqual(sample.glows.count, expectedBounds.count)

            for (index, glow) in sample.glows.enumerated() {
                XCTAssertTrue(expectedBounds[index].contains(glow.radiusFraction))
                XCTAssertTrue(
                    (expectedBounds[index].lowerBound * canonicalLongEdge...expectedBounds[index].upperBound
                        * canonicalLongEdge)
                        .contains(glow.radiusFraction * canonicalLongEdge)
                )
            }
        }
    }

    func testSampleIsSeamlessAcrossAFullTurn() {
        let loopStart = ProceduralSceneGeometry.sample(phase: 0)
        XCTAssertEqual(
            loopStart,
            ProceduralSceneGeometry.sample(phase: 2 * Double.pi)
        )
        XCTAssertEqual(
            ProceduralSceneGeometry.sample(phase: -.pi / 3),
            ProceduralSceneGeometry.sample(phase: 2 * Double.pi - .pi / 3)
        )
        XCTAssertEqual(ProceduralSceneGeometry.sample(phase: .nan), loopStart)
        XCTAssertEqual(ProceduralSceneGeometry.sample(phase: .infinity), loopStart)
        XCTAssertEqual(ProceduralSceneGeometry.sample(phase: -.infinity), loopStart)
    }

    func testBuiltInDefinitionPreservesLegacyThreeFieldMotionExactly() {
        for phase in [0.0, 0.19, .pi / 2, .pi, 5.7] {
            let sample = ProceduralSceneGeometry.sample(
                phase: phase,
                definition: ProceduralScene.aurora.definition
            )
            XCTAssertEqual(sample.glows.count, 3)

            for index in 0..<3 {
                let indexPhase = Double(index) * 2.094_395_102_39
                let frequency = Double(index + 1)
                let expectedCenter = NormalizedPoint(
                    x: 0.5 + 0.38 * sin(phase * frequency + indexPhase),
                    y: 0.5 + 0.40 * cos(phase * (frequency + 1) + indexPhase * 0.7)
                )
                let pulse = 0.5 + 0.5 * sin(phase * Double(index + 2) + indexPhase)
                let ribbonAngle = phase * Double(index + 1) + indexPhase
                let expectedRibbonCenter = NormalizedPoint(
                    x: 0.5 + cos(ribbonAngle) * 0.16,
                    y: 0.5 + sin(ribbonAngle) * 0.16
                )
                let glow = sample.glows[index]

                XCTAssertEqual(glow.center.x, expectedCenter.x, accuracy: 1e-15)
                XCTAssertEqual(glow.center.y, expectedCenter.y, accuracy: 1e-15)
                XCTAssertEqual(
                    glow.radiusFraction,
                    0.52 + Double(index) * 0.08 + pulse * 0.08,
                    accuracy: 1e-15
                )
                XCTAssertEqual(glow.ribbonCenter.x, expectedRibbonCenter.x, accuracy: 1e-15)
                XCTAssertEqual(glow.ribbonCenter.y, expectedRibbonCenter.y, accuracy: 1e-15)
                XCTAssertEqual(glow.ribbonDirection.dx, cos(ribbonAngle + .pi / 2), accuracy: 1e-15)
                XCTAssertEqual(glow.ribbonDirection.dy, sin(ribbonAngle + .pi / 2), accuracy: 1e-15)
                XCTAssertEqual(glow.ribbonHalfWidthFraction, 0.18 + Double(index) * 0.025)
            }
        }
    }

    func testArbitraryFieldCountsAreSupportedAndBounded() {
        var oneField = ProceduralScene.aurora.definition
        oneField.fields = [oneField.fields[0]]
        XCTAssertEqual(ProceduralSceneGeometry.sample(phase: 1, definition: oneField).glows.count, 1)

        var eightFields = ProceduralScene.tide.definition
        eightFields.fields = (0..<8).map { index in
            ProceduralGradientField(
                color: ProceduralRGBA(
                    red: Double(index) / 7,
                    green: 0.4,
                    blue: 1 - Double(index) / 7,
                    alpha: 1
                ),
                strength: 0.8,
                spread: index.isMultiple(of: 2) ? 0.5 : 1.8
            )
        }
        eightFields.fieldScale = 1.8
        eightFields.motionAmount = 1.25

        for step in 0...240 {
            let phase = Double(step) / 240 * 2 * Double.pi
            let sample = ProceduralSceneGeometry.sample(phase: phase, definition: eightFields)
            XCTAssertEqual(sample.glows.count, 8)
            for glow in sample.glows {
                XCTAssertTrue((0...1).contains(glow.center.x))
                XCTAssertTrue((0...1).contains(glow.center.y))
                XCTAssertTrue((0.18...1.5).contains(glow.radiusFraction))
                XCTAssertTrue((0.06...0.60).contains(glow.ribbonHalfWidthFraction))
                XCTAssertEqual(hypot(glow.ribbonDirection.dx, glow.ribbonDirection.dy), 1, accuracy: 1e-12)
            }
        }
    }

    func testCustomSeedsAreDeterministicDistinctAndSeamless() {
        var first = ProceduralScene.horizon.definition
        first.motionSeed = 42
        var second = first
        second.motionSeed = 43

        XCTAssertEqual(
            ProceduralSceneGeometry.sample(phase: 0.73, definition: first),
            ProceduralSceneGeometry.sample(phase: 0.73, definition: first)
        )
        XCTAssertNotEqual(
            ProceduralSceneGeometry.sample(phase: 0.73, definition: first),
            ProceduralSceneGeometry.sample(phase: 0.73, definition: second)
        )
        XCTAssertEqual(
            ProceduralSceneGeometry.sample(phase: 0, definition: first),
            ProceduralSceneGeometry.sample(phase: 2 * Double.pi, definition: first)
        )
    }

    func testTrustedRenderLoopSamplingMatchesValidatedSampling() {
        var definition = ProceduralScene.tide.definition
        definition.fields.append(
            ProceduralGradientField(
                color: ProceduralRGBA(red: 0.9, green: 0.3, blue: 0.7, alpha: 0.8),
                strength: 0.63,
                spread: 1.4
            ))
        definition.motionAmount = 0.45
        definition.fieldScale = 1.2
        definition.motionSeed = 0xCAFE_BABE
        let repaired = definition.repaired()

        for phase in [0.0, 0.17, .pi / 2, .pi, 5.91, 2 * Double.pi] {
            XCTAssertEqual(
                ProceduralSceneGeometry.sample(phase: phase, definition: definition),
                ProceduralSceneGeometry.sample(
                    phase: phase,
                    repairedDefinition: repaired
                )
            )
        }
    }

    func testZeroMotionAmountFreezesEveryGeometricProperty() {
        var definition = ProceduralScene.aurora.definition
        definition.motionAmount = 0
        definition.motionSeed = 99

        let start = ProceduralSceneGeometry.sample(phase: 0, definition: definition)
        for phase in [0.2, .pi / 2, .pi, 5.9, 2 * Double.pi] {
            XCTAssertEqual(
                ProceduralSceneGeometry.sample(phase: phase, definition: definition),
                start
            )
        }
    }

    func testReducedMotionRibbonDirectionsRemainContinuous() {
        var definition = ProceduralScene.aurora.definition
        definition.motionAmount = 0.5
        var previous = ProceduralSceneGeometry.sample(phase: 0, definition: definition)

        for step in 1...1_440 {
            let phase = Double(step) / 1_440 * 2 * Double.pi
            let current = ProceduralSceneGeometry.sample(phase: phase, definition: definition)
            for (old, new) in zip(previous.glows, current.glows) {
                let dot =
                    old.ribbonDirection.dx * new.ribbonDirection.dx
                    + old.ribbonDirection.dy * new.ribbonDirection.dy
                XCTAssertGreaterThan(dot, 0.99)
            }
            previous = current
        }
    }

    func testDefinitionSpeedChangesLoopDurationWithoutBreakingSeam() {
        var definition = ProceduralScene.aurora.definition
        definition.motionSpeed = 2.5
        let duration = ProceduralSceneGeometry.loopDuration(for: definition)

        XCTAssertEqual(duration, 4, accuracy: 1e-12)
        XCTAssertEqual(ProceduralSceneGeometry.phase(elapsed: duration, definition: definition), 0)
        XCTAssertEqual(
            ProceduralSceneGeometry.sample(
                phase: ProceduralSceneGeometry.phase(elapsed: 0, definition: definition),
                definition: definition
            ),
            ProceduralSceneGeometry.sample(
                phase: ProceduralSceneGeometry.phase(elapsed: duration, definition: definition),
                definition: definition
            )
        )
    }

    func testRibbonDirectionsRemainNormalized() {
        for step in 0..<120 {
            let phase = Double(step) / 120 * 2 * Double.pi
            for glow in ProceduralSceneGeometry.sample(phase: phase).glows {
                let magnitude = hypot(glow.ribbonDirection.dx, glow.ribbonDirection.dy)
                XCTAssertEqual(magnitude, 1, accuracy: 1e-12)
            }
        }
    }

    func testCanonicalCanvasFillsSixteenByNineWithoutCropping() {
        let plan = ProceduralSceneGeometry.canvasPlan(
            viewportSize: CGSize(width: 3840, height: 2160)
        )

        XCTAssertEqual(plan.sourceRect, CGRect(origin: .zero, size: CGSize(width: 1920, height: 1080)))
        XCTAssertEqual(plan.destinationRect, CGRect(x: 0, y: 0, width: 3840, height: 2160))
    }

    func testCanonicalCanvasCenterCropsForInternalDisplay() {
        let plan = ProceduralSceneGeometry.canvasPlan(
            viewportSize: CGSize(width: 1800, height: 1169)
        )

        XCTAssertEqual(plan.sourceRect.minX, 128.520_102_652, accuracy: 1e-9)
        XCTAssertEqual(plan.sourceRect.minY, 0, accuracy: 1e-9)
        XCTAssertEqual(plan.sourceRect.width, 1_662.959_794_696, accuracy: 1e-9)
        XCTAssertEqual(plan.sourceRect.height, 1080, accuracy: 1e-9)
        XCTAssertEqual(plan.sourceRect.midX, 960, accuracy: 1e-9)
        XCTAssertEqual(plan.destinationRect, CGRect(x: 0, y: 0, width: 1800, height: 1169))
    }

    func testCanonicalCanvasCenterCropsForPortraitDisplay() {
        let plan = ProceduralSceneGeometry.canvasPlan(
            viewportSize: CGSize(width: 2160, height: 3840)
        )

        XCTAssertEqual(plan.sourceRect, CGRect(x: 656.25, y: 0, width: 607.5, height: 1080))
        XCTAssertEqual(plan.destinationRect, CGRect(x: 0, y: 0, width: 2160, height: 3840))
    }

    func testOriginalPalettesPreserveEveryCanonicalColor() {
        let expected: [(ProceduralScene, ProceduralScenePalette)] = [
            (
                .aurora,
                ProceduralScenePalette(
                    background: ProceduralRGBA(red: 0.008, green: 0.010, blue: 0.052, alpha: 1),
                    glows: [
                        ProceduralRGBA(red: 0.36, green: 0.07, blue: 0.92, alpha: 0.86),
                        ProceduralRGBA(red: 0.02, green: 0.46, blue: 1.00, alpha: 0.72),
                        ProceduralRGBA(red: 1.00, green: 0.17, blue: 0.32, alpha: 0.56),
                    ]
                )
            ),
            (
                .horizon,
                ProceduralScenePalette(
                    background: ProceduralRGBA(red: 0.020, green: 0.006, blue: 0.025, alpha: 1),
                    glows: [
                        ProceduralRGBA(red: 1.00, green: 0.13, blue: 0.07, alpha: 0.78),
                        ProceduralRGBA(red: 1.00, green: 0.50, blue: 0.06, alpha: 0.66),
                        ProceduralRGBA(red: 0.43, green: 0.07, blue: 0.78, alpha: 0.58),
                    ]
                )
            ),
            (
                .tide,
                ProceduralScenePalette(
                    background: ProceduralRGBA(red: 0.002, green: 0.012, blue: 0.035, alpha: 1),
                    glows: [
                        ProceduralRGBA(red: 0.00, green: 0.34, blue: 0.70, alpha: 0.74),
                        ProceduralRGBA(red: 0.05, green: 0.72, blue: 0.82, alpha: 0.52),
                        ProceduralRGBA(red: 0.17, green: 0.10, blue: 0.68, alpha: 0.66),
                    ]
                )
            ),
        ]

        for (scene, palette) in expected {
            XCTAssertEqual(scene.palette, palette)
            XCTAssertEqual(scene.palette.glows.count, 3)
            XCTAssertEqual(scene.definition.palette, palette)
            XCTAssertEqual(scene.definition.fields.count, 3)
            XCTAssertEqual(scene.definition.fields.map(\.spread), [1, 1, 1])
            XCTAssertEqual(scene.definition.fields.map(\.strength), palette.glows.map(\.alpha))
            XCTAssertTrue(scene.definition.fields.allSatisfy { $0.color.alpha == 1 })
            XCTAssertEqual(scene.definition.motionSpeed, 1)
            XCTAssertEqual(scene.definition.motionAmount, 1)
            XCTAssertEqual(scene.definition.fieldScale, 1)
            XCTAssertEqual(scene.definition.motionSeed, 0)
            let firstIDs = scene.definition.fields.map(\.id)
            let secondIDs = scene.definition.fields.map(\.id)
            XCTAssertEqual(Set(firstIDs).count, 3)
            XCTAssertEqual(firstIDs, secondIDs)
        }
    }

    func testDarkPresetDefinitionsPreserveEveryDesignToken() {
        let expected:
            [(
                scene: ProceduralScene,
                palette: ProceduralScenePalette,
                speed: Double,
                motion: Double,
                scale: Double,
                seed: UInt64,
                spreads: [Double]
            )] = [
                (
                    .obsidian,
                    ProceduralScenePalette(
                        background: ProceduralRGBA(red: 0.008, green: 0.008, blue: 0.008, alpha: 1),
                        glows: [
                            ProceduralRGBA(red: 0.20, green: 0.20, blue: 0.20, alpha: 0.72),
                            ProceduralRGBA(red: 0.10, green: 0.10, blue: 0.10, alpha: 0.80),
                            ProceduralRGBA(red: 0.32, green: 0.32, blue: 0.32, alpha: 0.40),
                        ]
                    ),
                    0.70,
                    0.78,
                    1.30,
                    0x4F42_5349_4449_414E,
                    [1.40, 1.22, 1.10]
                ),
                (
                    .graphite,
                    ProceduralScenePalette(
                        background: ProceduralRGBA(red: 0.024, green: 0.031, blue: 0.043, alpha: 1),
                        glows: [
                            ProceduralRGBA(red: 0.34, green: 0.38, blue: 0.42, alpha: 0.70),
                            ProceduralRGBA(red: 0.16, green: 0.19, blue: 0.24, alpha: 0.85),
                            ProceduralRGBA(red: 0.08, green: 0.10, blue: 0.13, alpha: 0.95),
                            ProceduralRGBA(red: 0.48, green: 0.50, blue: 0.53, alpha: 0.40),
                        ]
                    ),
                    0.76,
                    0.86,
                    1.28,
                    0x4752_4150_4849_5445,
                    [1.40, 1.22, 1.10, 1.42]
                ),
                (
                    .noir,
                    ProceduralScenePalette(
                        background: ProceduralRGBA(red: 0, green: 0, blue: 0, alpha: 1),
                        glows: [
                            ProceduralRGBA(red: 0.48, green: 0.48, blue: 0.48, alpha: 0.70),
                            ProceduralRGBA(red: 0.18, green: 0.18, blue: 0.18, alpha: 0.75),
                            ProceduralRGBA(red: 0.08, green: 0.08, blue: 0.08, alpha: 0.90),
                        ]
                    ),
                    0.68,
                    0.60,
                    1.32,
                    0x4E4F_4952,
                    [1.38, 1.22, 1.10]
                ),
                (
                    .moonlight,
                    ProceduralScenePalette(
                        background: ProceduralRGBA(red: 0.004, green: 0.016, blue: 0.051, alpha: 1),
                        glows: [
                            ProceduralRGBA(red: 0.24, green: 0.32, blue: 0.46, alpha: 0.72),
                            ProceduralRGBA(red: 0.06, green: 0.16, blue: 0.32, alpha: 0.85),
                            ProceduralRGBA(red: 0.03, green: 0.07, blue: 0.18, alpha: 0.95),
                            ProceduralRGBA(red: 0.38, green: 0.46, blue: 0.58, alpha: 0.40),
                        ]
                    ),
                    0.72,
                    0.82,
                    1.30,
                    0x4D4F_4F4E_4C49_5445,
                    [1.40, 1.22, 1.10, 1.42]
                ),
                (
                    .ember,
                    ProceduralScenePalette(
                        background: ProceduralRGBA(red: 0.039, green: 0.008, blue: 0.004, alpha: 1),
                        glows: [
                            ProceduralRGBA(red: 0.50, green: 0.10, blue: 0.07, alpha: 0.72),
                            ProceduralRGBA(red: 0.42, green: 0.16, blue: 0.03, alpha: 0.82),
                            ProceduralRGBA(red: 0.20, green: 0.03, blue: 0.02, alpha: 0.95),
                            ProceduralRGBA(red: 0.60, green: 0.32, blue: 0.05, alpha: 0.38),
                        ]
                    ),
                    0.76,
                    0.88,
                    1.28,
                    0x454D_4245_52,
                    [1.40, 1.22, 1.10, 1.42]
                ),
                (
                    .blackGlass,
                    ProceduralScenePalette(
                        background: ProceduralRGBA(red: 0.004, green: 0.008, blue: 0.016, alpha: 1),
                        glows: [
                            ProceduralRGBA(red: 0.34, green: 0.38, blue: 0.44, alpha: 0.68),
                            ProceduralRGBA(red: 0.12, green: 0.20, blue: 0.32, alpha: 0.82),
                            ProceduralRGBA(red: 0.05, green: 0.07, blue: 0.10, alpha: 0.95),
                            ProceduralRGBA(red: 0.46, green: 0.50, blue: 0.56, alpha: 0.36),
                        ]
                    ),
                    0.68,
                    0.48,
                    1.32,
                    0x424C_4B47_4C41_5353,
                    [1.40, 1.22, 1.10, 1.42]
                ),
            ]

        XCTAssertEqual(
            expected.map { $0.scene.rawValue },
            ProceduralScene.darkCollection.map(\.rawValue)
        )
        for expectation in expected {
            let definition = expectation.scene.definition
            XCTAssertEqual(definition.palette, expectation.palette)
            XCTAssertEqual(definition.motionSpeed, expectation.speed)
            XCTAssertEqual(definition.motionAmount, expectation.motion)
            XCTAssertEqual(definition.fieldScale, expectation.scale)
            XCTAssertEqual(definition.motionSeed, expectation.seed)
            XCTAssertEqual(definition.fields.map(\.spread), expectation.spreads)
            XCTAssertEqual(definition.fields.map(\.strength), expectation.palette.glows.map(\.alpha))
            XCTAssertTrue(definition.fields.allSatisfy { $0.color.alpha == 1 })
        }
    }

    func testEveryBuiltInFieldIdentifierIsStableAndUnique() {
        let expectedNamespaces: [(scene: ProceduralScene, prefix: String, count: Int)] = [
            (.aurora, "A0000000", 3),
            (.horizon, "B0000000", 3),
            (.tide, "C0000000", 3),
            (.obsidian, "D0000000", 3),
            (.graphite, "E0000000", 4),
            (.noir, "F0000000", 3),
            (.moonlight, "10000000", 4),
            (.ember, "20000000", 4),
            (.blackGlass, "30000000", 4),
        ]
        let definitions = ProceduralScene.allCases.map(\.definition)
        let identifiers = definitions.flatMap { $0.fields.map(\.id) }
        XCTAssertEqual(Set(identifiers).count, identifiers.count)
        XCTAssertEqual(
            expectedNamespaces.map { $0.scene.rawValue },
            ProceduralScene.allCases.map(\.rawValue)
        )
        for expectation in expectedNamespaces {
            let expected = (1...expectation.count).map { index in
                "\(expectation.prefix)-0000-4000-8000-00000000000\(index)"
            }
            XCTAssertEqual(
                expectation.scene.definition.fields.map { $0.id.uuidString },
                expected
            )
        }
    }

    func testDarkPresetFalloffsStayBroadAcrossTheWholeLoop() {
        for scene in ProceduralScene.darkCollection {
            XCTAssertNotEqual(
                ProceduralSceneGeometry.sample(phase: 0, definition: scene.definition),
                ProceduralSceneGeometry.sample(phase: .pi / 2, definition: scene.definition)
            )
            XCTAssertEqual(
                ProceduralSceneGeometry.sample(phase: 0, definition: scene.definition),
                ProceduralSceneGeometry.sample(phase: 2 * .pi, definition: scene.definition)
            )
            for step in 0...120 {
                let phase = Double(step) / 120 * 2 * Double.pi
                for glow in ProceduralSceneGeometry.sample(phase: phase, definition: scene.definition)
                    .glows
                {
                    XCTAssertGreaterThan(
                        glow.radiusFraction,
                        0.85,
                        "\(scene.name) exposed a circular field edge at step \(step)"
                    )
                }
            }
        }
    }
}
