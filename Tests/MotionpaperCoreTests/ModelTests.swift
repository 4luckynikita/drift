import XCTest

@testable import MotionpaperCore

final class ModelTests: XCTestCase {
    func testBuiltInIdentifiersAreStableAndUnique() {
        let expected = [
            UUID(uuidString: "E8DA0AF4-3137-4EF8-83EE-65C8A3A32B01")!,
            UUID(uuidString: "E8DA0AF4-3137-4EF8-83EE-65C8A3A32B02")!,
            UUID(uuidString: "E8DA0AF4-3137-4EF8-83EE-65C8A3A32B03")!,
            UUID(uuidString: "E8DA0AF4-3137-4EF8-83EE-65C8A3A32B04")!,
            UUID(uuidString: "E8DA0AF4-3137-4EF8-83EE-65C8A3A32B05")!,
            UUID(uuidString: "E8DA0AF4-3137-4EF8-83EE-65C8A3A32B06")!,
            UUID(uuidString: "E8DA0AF4-3137-4EF8-83EE-65C8A3A32B07")!,
            UUID(uuidString: "E8DA0AF4-3137-4EF8-83EE-65C8A3A32B08")!,
            UUID(uuidString: "E8DA0AF4-3137-4EF8-83EE-65C8A3A32B09")!,
        ]
        let identifiers = WallpaperItem.builtIns.map(\.id)
        XCTAssertEqual(identifiers, expected)
        XCTAssertEqual(ProceduralScene.allCases.map(\.wallpaperID), expected)
        XCTAssertEqual(Set(identifiers).count, identifiers.count)
        XCTAssertEqual(identifiers.first, WallpaperItem.auroraID)
        XCTAssertEqual(WallpaperItem.builtIns.count, ProceduralScene.allCases.count)
        for (item, scene) in zip(WallpaperItem.builtIns, ProceduralScene.allCases) {
            XCTAssertEqual(item.title, scene.name)
            XCTAssertEqual(item.source, .procedural(scene))
            XCTAssertTrue(item.isBuiltIn)
        }
    }

    func testBuiltInSceneRawValuesRemainPersistable() throws {
        let expectedRawValues = [
            "aurora",
            "horizon",
            "tide",
            "obsidian",
            "graphite",
            "noir",
            "moonlight",
            "ember",
            "blackGlass",
        ]
        XCTAssertEqual(ProceduralScene.allCases.map(\.rawValue), expectedRawValues)
        XCTAssertEqual(
            (ProceduralScene.colorCollection + ProceduralScene.darkCollection).map(\.rawValue),
            expectedRawValues
        )

        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        for scene in ProceduralScene.allCases {
            XCTAssertEqual(
                try decoder.decode(ProceduralScene.self, from: encoder.encode(scene)),
                scene
            )
        }
    }

    func testNormalizedPointClampsToValidRange() {
        XCTAssertEqual(NormalizedPoint(x: -2, y: 4), NormalizedPoint(x: 0, y: 1))
    }

    func testDefaultStateHasSafeFallback() {
        let state = PersistedState()
        XCTAssertEqual(state.wallpaper(id: state.globalAssignment.wallpaperID)?.title, "Aurora")
        XCTAssertEqual(state.schemaVersion, 2)
        XCTAssertEqual(state.globalAssignment.zoom, 1)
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

    func testCustomGradientSourceRoundTripsAndIsNotBuiltIn() throws {
        let definition = ProceduralScene.horizon.definition
        let item = WallpaperItem(title: "My Afterglow", source: .customGradient(definition))

        let data = try JSONEncoder().encode(item)
        let decoded = try JSONDecoder().decode(WallpaperItem.self, from: data)

        XCTAssertEqual(decoded, item)
        XCTAssertFalse(decoded.isBuiltIn)
        XCTAssertEqual(decoded.source.proceduralDefinition, definition)
        XCTAssertEqual(
            WallpaperSource.procedural(.horizon).proceduralDefinition,
            ProceduralScene.horizon.definition
        )
        XCTAssertNil(
            WallpaperSource.video(VideoReference(bookmark: nil, originalPath: "/movie.mov"))
                .proceduralDefinition)
    }

    func testEveryWallpaperSourceCasePreservesItsCodableRepresentation() throws {
        let sources: [WallpaperSource] = [
            .procedural(.tide),
            .video(VideoReference(bookmark: Data([0x01, 0x02]), originalPath: "/tmp/tide.mov")),
            .customGradient(ProceduralScene.tide.definition),
        ]
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        for source in sources {
            XCTAssertEqual(try decoder.decode(WallpaperSource.self, from: encoder.encode(source)), source)
        }
    }

    func testRepairKeepsAndSanitizesCustomGradients() {
        let duplicateID = UUID()
        var definition = ProceduralScene.aurora.definition
        definition.background.red = -.infinity
        definition.background.green = 9
        definition.motionSpeed = .nan
        definition.motionAmount = -4
        definition.fieldScale = 99
        definition.fields = (0..<12).map { index in
            var field = ProceduralGradientField(
                id: duplicateID,
                color: ProceduralRGBA(red: 0.1, green: 0.2, blue: 0.3, alpha: 0.4),
                strength: 0.5,
                spread: 1
            )
            field.color.blue = Double(index)
            field.strength = index == 0 ? -.infinity : 4
            field.spread = index == 0 ? .infinity : 0
            return field
        }
        let metadata = VideoMetadata(
            duration: 4,
            width: 100,
            height: 100,
            nominalFrameRate: 30,
            codec: "HEVC",
            fileSize: 100
        )
        let item = WallpaperItem(
            title: "Custom",
            source: .customGradient(definition),
            metadata: metadata
        )
        let repaired = PersistedState(importedWallpapers: [item]).repaired()
        let repairedAgain = PersistedState(importedWallpapers: [item]).repaired()

        guard case .customGradient(let gradient) = repaired.importedWallpapers.first?.source else {
            return XCTFail("The repaired custom gradient was discarded")
        }
        guard
            case .customGradient(let gradientAgain) =
                repairedAgain.importedWallpapers.first?.source
        else {
            return XCTFail("The repeatedly repaired custom gradient was discarded")
        }
        XCTAssertNil(repaired.importedWallpapers[0].metadata)
        XCTAssertEqual(gradient.fields.count, ProceduralGradientDefinition.fieldCountRange.upperBound)
        XCTAssertEqual(Set(gradient.fields.map(\.id)).count, gradient.fields.count)
        XCTAssertEqual(gradient.background.red, 0)
        XCTAssertEqual(gradient.background.green, 1)
        XCTAssertEqual(gradient.motionSpeed, 1)
        XCTAssertEqual(gradient.motionAmount, ProceduralGradientDefinition.motionAmountRange.lowerBound)
        XCTAssertEqual(gradient.fieldScale, ProceduralGradientDefinition.fieldScaleRange.upperBound)
        XCTAssertEqual(gradient.fields[0].strength, 1)
        XCTAssertEqual(gradient.fields[0].spread, 1)
        XCTAssertEqual(gradient.fields[1].strength, ProceduralGradientField.strengthRange.upperBound)
        XCTAssertEqual(gradient.fields[1].spread, ProceduralGradientField.spreadRange.lowerBound)
        XCTAssertTrue(gradient.fields.allSatisfy { (0...1).contains($0.color.blue) })
        XCTAssertEqual(gradientAgain, gradient)
    }

    func testCustomGradientRepairAlwaysKeepsAtLeastOneField() {
        var definition = ProceduralScene.tide.definition
        definition.fields = []

        let repaired = definition.repaired()
        let repairedAgain = definition.repaired()

        XCTAssertEqual(repaired.fields.count, ProceduralGradientDefinition.fieldCountRange.lowerBound)
        XCTAssertEqual(repaired.fields[0].effectiveColor.alpha, 0.86)
        XCTAssertEqual(repairedAgain, repaired)
    }

    func testRepairRejectsPersistedCopiesOfBuiltInSourceCases() {
        let injected = WallpaperItem(title: "Injected", source: .procedural(.tide))

        let repaired = PersistedState(importedWallpapers: [injected]).repaired()

        XCTAssertTrue(repaired.importedWallpapers.isEmpty)
    }

    func testDisplayAssignmentDecodesLegacyPayloadWithoutZoom() throws {
        let wallpaperID = UUID()
        let data = Data(
            """
            {
              "wallpaperID": "\(wallpaperID.uuidString)",
              "scaleMode": "fill",
              "focalPoint": { "x": 0.25, "y": 0.75 },
              "fitBackgroundHex": "010203"
            }
            """.utf8)

        let assignment = try JSONDecoder().decode(DisplayAssignment.self, from: data)

        XCTAssertEqual(assignment.wallpaperID, wallpaperID)
        XCTAssertEqual(assignment.zoom, 1)
    }

    func testDisplayAssignmentClampsZoomAtConstructionDecodeAndRepair() throws {
        XCTAssertEqual(DisplayAssignment(wallpaperID: UUID(), zoom: 0).zoom, 1)
        XCTAssertEqual(DisplayAssignment(wallpaperID: UUID(), zoom: 9).zoom, 1.8)
        XCTAssertEqual(DisplayAssignment(wallpaperID: UUID(), zoom: .nan).zoom, 1)

        let wallpaperID = WallpaperItem.auroraID
        let decoded = try JSONDecoder().decode(
            DisplayAssignment.self,
            from: Data(
                """
                {
                  "wallpaperID": "\(wallpaperID.uuidString)",
                  "scaleMode": "fill",
                  "focalPoint": { "x": 0.5, "y": 0.5 },
                  "fitBackgroundHex": "090A12",
                  "zoom": 12
                }
                """.utf8)
        )
        XCTAssertEqual(decoded.zoom, 1.8)

        var state = PersistedState(globalAssignment: decoded)
        state.globalAssignment.zoom = -.infinity
        XCTAssertEqual(state.repaired().globalAssignment.zoom, 1)
    }
}
