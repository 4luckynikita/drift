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

    func testPalettesPreserveEveryCanonicalColor() {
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
}
