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
}
