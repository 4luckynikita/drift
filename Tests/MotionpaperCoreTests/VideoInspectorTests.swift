import Foundation
import XCTest

@testable import MotionpaperCore

final class VideoInspectorTests: XCTestCase {
    func testMissingFileFailsSpecifically() async {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("motionpaper-missing-\(UUID().uuidString).mov")
        do {
            _ = try await VideoInspector.inspect(url)
            XCTFail("Expected missing-file error")
        } catch let error as VideoInspectionError {
            XCTAssertEqual(error, .missing)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }
}
