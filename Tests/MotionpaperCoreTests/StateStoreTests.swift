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

    func testCurrentStateResolvesNewDarkBuiltInsWithoutMigration() throws {
        let store = StateStore(directoryURL: temporaryDirectory)
        var state = PersistedState(
            globalAssignment: DisplayAssignment(wallpaperID: WallpaperItem.blackGlassID),
            displayAssignments: [
                "portrait": DisplayAssignment(wallpaperID: WallpaperItem.emberID)
            ],
            didCompleteOnboarding: true
        )
        state.schemaVersion = PersistedState.currentSchemaVersion
        try store.save(state)

        let loaded = try store.load()

        XCTAssertEqual(loaded, state)
        XCTAssertEqual(loaded.wallpaper(id: loaded.globalAssignment.wallpaperID)?.title, "Black Glass")
        XCTAssertEqual(
            loaded.wallpaper(id: loaded.displayAssignments["portrait"]!.wallpaperID)?.title,
            "Ember"
        )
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

    func testVersionOneStateMigratesWithDefaultZoom() throws {
        let store = StateStore(directoryURL: temporaryDirectory)
        let state = Data(
            """
            {
              "schemaVersion": 1,
              "importedWallpapers": [],
              "globalAssignment": {
                "wallpaperID": "\(WallpaperItem.horizonID.uuidString)",
                "scaleMode": "fill",
                "focalPoint": { "x": 0.4, "y": 0.6 },
                "fitBackgroundHex": "090A12"
              },
              "displayAssignments": {
                "legacy-display": {
                  "wallpaperID": "\(WallpaperItem.tideID.uuidString)",
                  "scaleMode": "fit",
                  "focalPoint": { "x": 0.2, "y": 0.8 },
                  "fitBackgroundHex": "112233"
                }
              },
              "preferences": {
                "energyProfile": "automatic",
                "playbackSpeed": 1.0,
                "linkDisplays": false,
                "honorReduceMotion": true,
                "launchAtLogin": false,
                "isPaused": false
              },
              "didCompleteOnboarding": true
            }
            """.utf8)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        try state.write(to: store.stateURL)

        let migrated = try store.load()

        XCTAssertEqual(migrated.schemaVersion, PersistedState.currentSchemaVersion)
        XCTAssertEqual(migrated.globalAssignment.wallpaperID, WallpaperItem.horizonID)
        XCTAssertEqual(migrated.globalAssignment.zoom, 1)
        XCTAssertEqual(migrated.displayAssignments["legacy-display"]?.wallpaperID, WallpaperItem.tideID)
        XCTAssertEqual(migrated.displayAssignments["legacy-display"]?.zoom, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.stateURL.path))
        XCTAssertEqual(try Data(contentsOf: store.stateURL), state)
    }

    func testVersionOneLinkedDisplaysInheritGlobalFraming() throws {
        let store = StateStore(directoryURL: temporaryDirectory)
        let state = Data(
            """
            {
              "schemaVersion": 1,
              "importedWallpapers": [],
              "globalAssignment": {
                "wallpaperID": "\(WallpaperItem.horizonID.uuidString)",
                "scaleMode": "fit",
                "focalPoint": { "x": 0.35, "y": 0.65 },
                "fitBackgroundHex": "AABBCC"
              },
              "displayAssignments": {
                "legacy-display": {
                  "wallpaperID": "\(WallpaperItem.tideID.uuidString)",
                  "scaleMode": "fill",
                  "focalPoint": { "x": 0.1, "y": 0.9 },
                  "fitBackgroundHex": "112233"
                }
              },
              "preferences": {
                "energyProfile": "automatic",
                "playbackSpeed": 1.0,
                "linkDisplays": true,
                "honorReduceMotion": true,
                "launchAtLogin": false,
                "isPaused": false
              },
              "didCompleteOnboarding": true
            }
            """.utf8)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        try state.write(to: store.stateURL)

        let migrated = try store.load()
        let display = try XCTUnwrap(migrated.displayAssignments["legacy-display"])

        XCTAssertEqual(display.wallpaperID, WallpaperItem.tideID)
        XCTAssertEqual(display.scaleMode, migrated.globalAssignment.scaleMode)
        XCTAssertEqual(display.focalPoint, migrated.globalAssignment.focalPoint)
        XCTAssertEqual(display.fitBackgroundHex, migrated.globalAssignment.fitBackgroundHex)
        XCTAssertEqual(display.zoom, migrated.globalAssignment.zoom)
    }
}
