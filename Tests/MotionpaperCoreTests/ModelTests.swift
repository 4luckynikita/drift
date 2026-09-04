import XCTest

@testable import MotionpaperCore

final class ModelTests: XCTestCase {
    func testBuiltInIdentifiersAreStableAndUnique() {
        let identifiers = WallpaperItem.builtIns.map(\.id)
        XCTAssertEqual(Set(identifiers).count, identifiers.count)
        XCTAssertEqual(identifiers.first, WallpaperItem.auroraID)
    }

    func testNormalizedPointClampsToValidRange() {
        XCTAssertEqual(NormalizedPoint(x: -2, y: 4), NormalizedPoint(x: 0, y: 1))
    }

    func testDefaultStateHasSafeFallback() {
        let state = PersistedState()
        XCTAssertEqual(state.wallpaper(id: state.globalAssignment.wallpaperID)?.title, "Aurora")
        XCTAssertTrue(state.preferences.linkDisplays)
        XCTAssertFalse(state.didCompleteOnboarding)
    }

    func testStateCodableRoundTrip() throws {
        var state = PersistedState()
        state.didCompleteOnboarding = true
        state.preferences.energyProfile = .maximum
        state.preferences.playbackSpeed = 1.5
        state.displayAssignments["display-1"] = DisplayAssignment(
            wallpaperID: WallpaperItem.tideID,
            scaleMode: .fit,
            focalPoint: NormalizedPoint(x: 0.25, y: 0.75)
        )

        let data = try JSONEncoder().encode(state)
        let decoded = try JSONDecoder().decode(PersistedState.self, from: data)
        XCTAssertEqual(decoded, state)
    }

    func testRepairClampsPersistedValuesAndInvalidReferences() {
        let missingID = UUID()
        let duplicateID = UUID()
        let item = WallpaperItem(
            id: duplicateID,
            title: "Movie",
            source: .video(VideoReference(bookmark: nil, originalPath: "/tmp/movie.mp4")),
            metadata: VideoMetadata(
                duration: 1e300,
                width: -1,
                height: 1_500_000,
                nominalFrameRate: -120,
                codec: "   ",
                fileSize: -1)
        )
        var state = PersistedState(
            importedWallpapers: [item, item],
            globalAssignment: DisplayAssignment(
                wallpaperID: missingID,
                focalPoint: NormalizedPoint(x: 0.5, y: 0.5),
                fitBackgroundHex: "not-a-color"
            ),
            displayAssignments: [
                "display": DisplayAssignment(wallpaperID: missingID, fitBackgroundHex: "abcdef")
            ],
            preferences: AppPreferences(playbackSpeed: 99)
        )
        // Simulate values that can bypass public clamping through Codable.
        state.globalAssignment.focalPoint.x = -12
        state.globalAssignment.focalPoint.y = 8

        let repaired = state.repaired()

        XCTAssertEqual(repaired.importedWallpapers.map(\.id), [duplicateID])
        XCTAssertEqual(repaired.importedWallpapers[0].metadata?.duration, 0)
        XCTAssertEqual(repaired.importedWallpapers[0].metadata?.width, 0)
        XCTAssertEqual(repaired.importedWallpapers[0].metadata?.height, 1_000_000)
        XCTAssertEqual(repaired.importedWallpapers[0].metadata?.nominalFrameRate, 0)
        XCTAssertEqual(repaired.importedWallpapers[0].metadata?.codec, "Unknown")
        XCTAssertEqual(repaired.importedWallpapers[0].metadata?.fileSize, 0)
        XCTAssertEqual(repaired.globalAssignment.wallpaperID, WallpaperItem.auroraID)
        XCTAssertEqual(repaired.globalAssignment.focalPoint, NormalizedPoint(x: 0, y: 1))
        XCTAssertEqual(repaired.globalAssignment.fitBackgroundHex, "090A12")
        XCTAssertEqual(repaired.displayAssignments["display"]?.wallpaperID, WallpaperItem.auroraID)
        XCTAssertEqual(repaired.displayAssignments["display"]?.fitBackgroundHex, "ABCDEF")
        XCTAssertEqual(repaired.preferences.playbackSpeed, 2)
    }
}
