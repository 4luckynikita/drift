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
        }
    }
}
