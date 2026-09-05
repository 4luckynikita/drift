import CoreGraphics
import XCTest

@testable import MotionpaperCore

final class AspectGeometryTests: XCTestCase {
    func testFillCropsEachViewportIndependently() {
        let landscape = AspectGeometry.plan(
            sourceSize: CGSize(width: 3840, height: 2160),
            viewportSize: CGSize(width: 3024, height: 1964),
            mode: .fill,
            focalPoint: .center
        )
        let portrait = AspectGeometry.plan(
            sourceSize: CGSize(width: 3840, height: 2160),
            viewportSize: CGSize(width: 1080, height: 1920),
            mode: .fill,
            focalPoint: .center
        )

        XCTAssertEqual(landscape.destinationRect, CGRect(x: 0, y: 0, width: 3024, height: 1964))
        XCTAssertEqual(portrait.destinationRect, CGRect(x: 0, y: 0, width: 1080, height: 1920))
        XCTAssertNotEqual(landscape.sourceRect, portrait.sourceRect)
        XCTAssertEqual(landscape.sourceRect.midX, 1920, accuracy: 0.001)
        XCTAssertEqual(portrait.sourceRect.midX, 1920, accuracy: 0.001)
    }

    func testFocalPointMovesFillCropAndRemainsInBounds() {
        let left = AspectGeometry.plan(
            sourceSize: CGSize(width: 1920, height: 1080),
            viewportSize: CGSize(width: 1000, height: 1000),
            mode: .fill,
            focalPoint: NormalizedPoint(x: 0, y: 0.5)
        )
        let right = AspectGeometry.plan(
            sourceSize: CGSize(width: 1920, height: 1080),
            viewportSize: CGSize(width: 1000, height: 1000),
            mode: .fill,
            focalPoint: NormalizedPoint(x: 1, y: 0.5)
        )

        XCTAssertEqual(left.sourceRect.minX, 0, accuracy: 0.001)
        XCTAssertEqual(right.sourceRect.maxX, 1920, accuracy: 0.001)
        XCTAssertEqual(left.sourceRect.size, right.sourceRect.size)
    }

    func testFitLetterboxesWithoutCropping() {
        let plan = AspectGeometry.plan(
            sourceSize: CGSize(width: 1920, height: 1080),
            viewportSize: CGSize(width: 1000, height: 1000),
            mode: .fit,
            focalPoint: .center
        )

        XCTAssertEqual(plan.sourceRect, CGRect(x: 0, y: 0, width: 1920, height: 1080))
        XCTAssertEqual(plan.destinationRect.width, 1000, accuracy: 0.001)
        XCTAssertEqual(plan.destinationRect.height, 562.5, accuracy: 0.001)
        XCTAssertEqual(plan.destinationRect.midY, 500, accuracy: 0.001)
    }

    func testInvalidDimensionsProduceEmptyPlan() {
        let plan = AspectGeometry.plan(
            sourceSize: .zero,
            viewportSize: CGSize(width: 10, height: 10),
            mode: .fill,
            focalPoint: .center
        )
        XCTAssertEqual(plan, RenderPlan(sourceRect: .zero, destinationRect: .zero))
    }

    func testZoomCropsCanonicalCanvasAroundFocalPoint() {
        let centered = AspectGeometry.plan(
            sourceSize: CGSize(width: 1920, height: 1080),
            viewportSize: CGSize(width: 3840, height: 2160),
            mode: .fill,
            focalPoint: .center,
            zoom: 1.5
        )
        let right = AspectGeometry.plan(
            sourceSize: CGSize(width: 1920, height: 1080),
            viewportSize: CGSize(width: 3840, height: 2160),
            mode: .fill,
            focalPoint: NormalizedPoint(x: 1, y: 0.5),
            zoom: 1.5
        )

        XCTAssertEqual(centered.sourceRect, CGRect(x: 320, y: 180, width: 1280, height: 720))
        XCTAssertEqual(centered.destinationRect, CGRect(x: 0, y: 0, width: 3840, height: 2160))
        XCTAssertEqual(right.sourceRect.maxX, 1920, accuracy: 0.001)
        XCTAssertEqual(right.sourceRect.size, centered.sourceRect.size)
    }

    func testZoomTransitionsFitTowardFillWithoutDistortion() {
        let plan = AspectGeometry.plan(
            sourceSize: CGSize(width: 1920, height: 1080),
            viewportSize: CGSize(width: 1000, height: 1000),
            mode: .fit,
            focalPoint: .center,
            zoom: 1.8
        )

        XCTAssertEqual(plan.sourceRect.width, 1_066.666_666_667, accuracy: 1e-9)
        XCTAssertEqual(plan.sourceRect.height, 1_066.666_666_667, accuracy: 1e-9)
        XCTAssertEqual(plan.destinationRect, CGRect(x: 0, y: 0, width: 1000, height: 1000))
    }

    func testZoomIsClampedToProductRange() {
        let baseline = AspectGeometry.plan(
            sourceSize: CGSize(width: 1920, height: 1080),
            viewportSize: CGSize(width: 1920, height: 1080),
            mode: .fill,
            focalPoint: .center
        )
        let belowRange = AspectGeometry.plan(
            sourceSize: CGSize(width: 1920, height: 1080),
            viewportSize: CGSize(width: 1920, height: 1080),
            mode: .fill,
            focalPoint: .center,
            zoom: -4
        )
        let aboveRange = AspectGeometry.plan(
            sourceSize: CGSize(width: 1920, height: 1080),
            viewportSize: CGSize(width: 1920, height: 1080),
            mode: .fill,
            focalPoint: .center,
            zoom: 99
        )

        XCTAssertEqual(belowRange, baseline)
        XCTAssertEqual(aboveRange.sourceRect.minX, 426.666_666_667, accuracy: 1e-9)
        XCTAssertEqual(aboveRange.sourceRect.minY, 240, accuracy: 1e-9)
        XCTAssertEqual(aboveRange.sourceRect.width, 1_066.666_666_667, accuracy: 1e-9)
        XCTAssertEqual(aboveRange.sourceRect.height, 600, accuracy: 1e-9)
    }
}
