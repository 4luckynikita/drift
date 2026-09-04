import Foundation
import XCTest

@testable import MotionpaperCore

final class StateStoreTests: XCTestCase {
    private var temporaryDirectory: URL!

    override func setUpWithError() throws {
        temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MotionpaperTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let temporaryDirectory {
            try? FileManager.default.removeItem(at: temporaryDirectory)
        }
    }

    func testMissingStateLoadsDefaults() throws {
        let store = StateStore(directoryURL: temporaryDirectory)
        XCTAssertEqual(try store.load(), PersistedState())
    }

    func testSaveIsReadableAndRoundTrips() throws {
        let store = StateStore(directoryURL: temporaryDirectory)
        var state = PersistedState()
        state.didCompleteOnboarding = true
        state.preferences.isPaused = true
        try store.save(state)

        XCTAssertEqual(try store.load(), state)
        let contents = try String(contentsOf: store.stateURL)
        XCTAssertTrue(contents.contains("\"schemaVersion\""))
    }

    func testCorruptStateIsPreservedBeforeReset() throws {
        let store = StateStore(directoryURL: temporaryDirectory)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        try Data("not-json".utf8).write(to: store.stateURL)

        XCTAssertThrowsError(try store.load())
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.stateURL.path))
        let preserved = try FileManager.default.contentsOfDirectory(atPath: temporaryDirectory.path)
            .filter { $0.hasPrefix("state.corrupt.") }
        XCTAssertEqual(preserved.count, 1)
    }

    func testNewerSchemaIsNotMovedAsCorruption() throws {
        let store = StateStore(directoryURL: temporaryDirectory)
        let futureState = Data(
            """
            {
              "schemaVersion": \(PersistedState.currentSchemaVersion + 1),
              "preferences": { "energyProfile": "future-adaptive" },
              "futureRequiredValue": true
            }
            """.utf8)
        try futureState.write(to: store.stateURL)

        XCTAssertThrowsError(try store.load()) { error in
            guard case StateStore.StoreError.unsupportedSchema = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.stateURL.path))
        XCTAssertEqual(try Data(contentsOf: store.stateURL), futureState)
        XCTAssertFalse(
            try FileManager.default.contentsOfDirectory(atPath: temporaryDirectory.path)
                .contains { $0.hasPrefix("state.corrupt.") })
    }
}
