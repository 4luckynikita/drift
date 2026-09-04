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
}
