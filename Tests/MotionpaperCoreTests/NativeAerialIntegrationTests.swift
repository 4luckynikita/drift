import Foundation
import XCTest

@testable import MotionpaperCore

final class NativeAerialIntegrationTests: XCTestCase {
    func testSourceFingerprintPersistsUpdatesAndMigratesFromLegacyReceipt() throws {
        let fixture = try NativeAerialFixture()
        defer { fixture.remove() }
        let integration = NativeAerialIntegration(paths: fixture.paths)
        let firstFingerprint = String(repeating: "a", count: 64)
        let secondFingerprint = String(repeating: "b", count: 64)

        _ = try integration.install(
            fixture.makeAsset(
                id: UUID(),
                name: "First",
                video: "first-video",
                preview: "first-preview",
                sourceFingerprint: firstFingerprint
            ))
        XCTAssertEqual(try integration.currentInstallation().sourceFingerprint, firstFingerprint)
        XCTAssertEqual(
            try fixture.json(at: fixture.receiptURL)["sourceFingerprint"] as? String,
            firstFingerprint
        )

        var legacyReceipt = try fixture.json(at: fixture.receiptURL)
        legacyReceipt.removeValue(forKey: "sourceFingerprint")
        try fixture.writeJSON(legacyReceipt, to: fixture.receiptURL)
        XCTAssertEqual(try integration.currentInstallation().state, .active)
        XCTAssertNil(try integration.currentInstallation().sourceFingerprint)

        _ = try integration.install(
            fixture.makeAsset(
                id: UUID(),
                name: "Second",
                video: "second-video",
                preview: "second-preview",
                sourceFingerprint: secondFingerprint
            ),
            selectionPolicy: .requireCurrentMotionpaperSelection
        )
        XCTAssertEqual(try integration.currentInstallation().sourceFingerprint, secondFingerprint)
    }

    func testMalformedSourceFingerprintFailsClosed() throws {
        let fixture = try NativeAerialFixture()
        defer { fixture.remove() }
        let integration = NativeAerialIntegration(paths: fixture.paths)
        _ = try integration.install(
            fixture.makeAsset(
                id: UUID(),
                name: "Installed",
                video: "video",
                preview: "preview",
                sourceFingerprint: String(repeating: "c", count: 64)
            ))

        var receipt = try fixture.json(at: fixture.receiptURL)
        receipt["sourceFingerprint"] = "not-a-sha256"
        try fixture.writeJSON(receipt, to: fixture.receiptURL)
        let exactManifest = try Data(contentsOf: fixture.paths.manifestURL)
        let exactStore = try Data(contentsOf: fixture.paths.wallpaperStoreURL)
        let exactReceipt = try Data(contentsOf: fixture.receiptURL)

        XCTAssertThrowsError(try integration.currentInstallation()) { error in
            guard case NativeAerialIntegrationError.invalidOwnershipMetadata = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
        XCTAssertThrowsError(
            try integration.install(
                fixture.makeAsset(
                    id: UUID(),
                    name: "Replacement",
                    video: "replacement-video",
                    preview: "replacement-preview",
                    sourceFingerprint: String(repeating: "d", count: 64)
                ))
        ) { error in
            guard case NativeAerialIntegrationError.invalidOwnershipMetadata = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
        XCTAssertEqual(try Data(contentsOf: fixture.paths.manifestURL), exactManifest)
        XCTAssertEqual(try Data(contentsOf: fixture.paths.wallpaperStoreURL), exactStore)
        XCTAssertEqual(try Data(contentsOf: fixture.receiptURL), exactReceipt)
    }

    func testMalformedPreparedSourceFingerprintIsRejectedBeforeMutation() throws {
        let fixture = try NativeAerialFixture()
        defer { fixture.remove() }
        let integration = NativeAerialIntegration(paths: fixture.paths)
        let asset = try fixture.makeAsset(
            id: UUID(),
            name: "Invalid",
            video: "video",
            preview: "preview",
            sourceFingerprint: "not-a-sha256"
        )

        XCTAssertThrowsError(try integration.install(asset)) { error in
            guard case NativeAerialIntegrationError.invalidPreparedMedia = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
        XCTAssertEqual(try Data(contentsOf: fixture.paths.manifestURL), fixture.originalManifestData)
        XCTAssertEqual(try Data(contentsOf: fixture.paths.wallpaperStoreURL), fixture.originalStoreData)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.receiptURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.manifestBackupURL.path))
    }

    func testUnreadableBackupDirectoryNeverLooksHealthy() throws {
        let fixture = try NativeAerialFixture()
        defer {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o700],
                ofItemAtPath: fixture.paths.backupDirectoryURL.path
            )
            fixture.remove()
        }
        let integration = NativeAerialIntegration(paths: fixture.paths)
        _ = try integration.install(
            fixture.makeAsset(id: UUID(), name: "Installed", video: "video", preview: "preview"))
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o300],
            ofItemAtPath: fixture.paths.backupDirectoryURL.path
        )

        XCTAssertEqual(try integration.currentInstallation().state, .needsRepair)
    }

    func testInstallRegistersNativeAssetAndPreservesUnrelatedDataAndMetadata() throws {
        let fixture = try NativeAerialFixture()
        defer { fixture.remove() }
        let integration = NativeAerialIntegration(paths: fixture.paths)
        let asset = try fixture.makeAsset(
            id: UUID(uuidString: "11111111-2222-4333-8444-555555555555")!,
            name: "Night Flight",
            video: "video-one",
            preview: "preview-one"
        )
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o600], ofItemAtPath: fixture.paths.manifestURL.path)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o640], ofItemAtPath: fixture.paths.wallpaperStoreURL.path)

        let installation = try integration.install(asset)

        XCTAssertEqual(installation.assetID, "11111111-2222-4333-8444-555555555555")
        XCTAssertEqual(installation.installedVideoURL.deletingLastPathComponent(), fixture.paths.mediaDirectoryURL)
        XCTAssertEqual(
            installation.installedPreviewURL.deletingLastPathComponent(), fixture.paths.thumbnailDirectoryURL)
        XCTAssertEqual(try Data(contentsOf: installation.installedVideoURL), Data("video-one".utf8))
        XCTAssertEqual(try Data(contentsOf: installation.installedPreviewURL), Data("preview-one".utf8))
        XCTAssertEqual(
            try fixture.permissions(at: fixture.paths.manifestURL),
            NSNumber(value: 0o600)
        )
        XCTAssertEqual(
            try fixture.permissions(at: fixture.paths.wallpaperStoreURL),
            NSNumber(value: 0o640)
        )

        XCTAssertEqual(try Data(contentsOf: fixture.manifestBackupURL), fixture.originalManifestData)
        XCTAssertEqual(try Data(contentsOf: fixture.storeBackupURL), fixture.originalStoreData)
        let receipt = try fixture.json(at: fixture.receiptURL)
        XCTAssertEqual(receipt["ownerIdentifier"] as? String, NativeAerialIntegration.ownerIdentifier)
        XCTAssertEqual(receipt["assetID"] as? String, installation.assetID)

        let manifest = try fixture.manifest()
        XCTAssertEqual((manifest["futureRoot"] as? [String: Any])?["keep"] as? String, "yes")
        XCTAssertNotNil(fixture.dictionary(id: NativeAerialFixture.foreignAssetID, in: manifest, key: "assets"))
        XCTAssertNotNil(fixture.dictionary(id: NativeAerialFixture.foreignCategoryID, in: manifest, key: "categories"))
        let entry = try XCTUnwrap(fixture.dictionary(id: installation.assetID, in: manifest, key: "assets"))
        XCTAssertEqual(entry["url-4K-SDR-240FPS"] as? String, installation.installedVideoURL.absoluteString)
        XCTAssertEqual(entry["previewImage"] as? String, installation.installedPreviewURL.absoluteString)
        XCTAssertEqual(entry["categories"] as? [String], [NativeAerialIntegration.categoryIdentifier])
        XCTAssertEqual(entry["subcategories"] as? [String], [NativeAerialIntegration.subcategoryIdentifier])
        XCTAssertEqual(entry["pointsOfInterest"] as? [String: String], [:])

        let category = try XCTUnwrap(
            fixture.dictionary(id: NativeAerialIntegration.categoryIdentifier, in: manifest, key: "categories"))
        XCTAssertEqual(category["representativeAssetID"] as? String, installation.assetID)
        XCTAssertEqual(category["localizedDescriptionKey"] as? String, "Motionpaper video wallpapers")
        let subcategories = try XCTUnwrap(category["subcategories"] as? [[String: Any]])
        XCTAssertEqual(subcategories.first?["id"] as? String, NativeAerialIntegration.subcategoryIdentifier)
        XCTAssertEqual(subcategories.first?["representativeAssetID"] as? String, installation.assetID)

        let store = try fixture.wallpaperStore()
        XCTAssertEqual(try fixture.linkedAssetID(in: store, key: "AllSpacesAndDisplays"), installation.assetID)
        XCTAssertEqual(try fixture.linkedAssetID(in: store, key: "SystemDefault"), installation.assetID)
        XCTAssertTrue(try XCTUnwrap(store["Displays"] as? [String: Any]).isEmpty)
        XCTAssertTrue(try XCTUnwrap(store["Spaces"] as? [String: Any]).isEmpty)
        XCTAssertEqual((store["FutureStore"] as? [String: Any])?["keep"] as? String, "yes")
        XCTAssertEqual(try fixture.linkedEncodedOptions(in: store), fixture.encodedOptions)

        XCTAssertEqual(
            try integration.currentInstallation(),
            NativeAerialInstallationStatus(
                state: .active,
                assetID: installation.assetID,
                wallpaperStoreSelectsAsset: true
            )
        )
        XCTAssertTrue(try integration.wallpaperStoreSelectsInstalledAsset())
    }

    func testUpdatePreservesUnknownFieldsKeepsOriginalBackupsAndRemovesSupersededMedia() throws {
        let fixture = try NativeAerialFixture()
        defer { fixture.remove() }
        let integration = NativeAerialIntegration(paths: fixture.paths)
        let firstID = UUID(uuidString: "11111111-2222-4333-8444-555555555555")!
        let first = try integration.install(
            fixture.makeAsset(id: firstID, name: "First", video: "old-video", preview: "old-preview"))

        var manifest = try fixture.manifest()
        manifest["addedAfterInstall"] = ["future": true]
        var assets = manifest["assets"] as! [[String: Any]]
        let firstIndex = try XCTUnwrap(assets.firstIndex { $0["id"] as? String == first.assetID })
        assets[firstIndex]["futureAssetField"] = "preserve-me"
        manifest["assets"] = assets
        var categories = manifest["categories"] as! [[String: Any]]
        let categoryIndex = try XCTUnwrap(
            categories.firstIndex { $0["id"] as? String == NativeAerialIntegration.categoryIdentifier })
        categories[categoryIndex]["futureCategoryField"] = 42
        manifest["categories"] = categories
        try fixture.writeManifest(manifest)

        var store = try fixture.wallpaperStore()
        store["AddedAfterInstall"] = ["future": "store"]
        try fixture.writeStore(store)
        let originalManifestBackup = try Data(contentsOf: fixture.manifestBackupURL)
        let originalStoreBackup = try Data(contentsOf: fixture.storeBackupURL)

        _ = try integration.install(
            fixture.makeAsset(id: firstID, name: "First Updated", video: "new-video", preview: "new-preview"))

        manifest = try fixture.manifest()
        let updatedEntry = try XCTUnwrap(fixture.dictionary(id: first.assetID, in: manifest, key: "assets"))
        XCTAssertEqual(updatedEntry["futureAssetField"] as? String, "preserve-me")
        XCTAssertEqual(updatedEntry["accessibilityLabel"] as? String, "First Updated")
        let updatedCategory = try XCTUnwrap(
            fixture.dictionary(id: NativeAerialIntegration.categoryIdentifier, in: manifest, key: "categories"))
        XCTAssertEqual(updatedCategory["futureCategoryField"] as? Int, 42)
        XCTAssertEqual((manifest["addedAfterInstall"] as? [String: Any])?["future"] as? Bool, true)
        XCTAssertEqual(try Data(contentsOf: first.installedVideoURL), Data("new-video".utf8))
        XCTAssertEqual(try Data(contentsOf: first.installedPreviewURL), Data("new-preview".utf8))
        XCTAssertEqual(try Data(contentsOf: fixture.manifestBackupURL), originalManifestBackup)
        XCTAssertEqual(try Data(contentsOf: fixture.storeBackupURL), originalStoreBackup)
        XCTAssertEqual(
            (try fixture.wallpaperStore()["AddedAfterInstall"] as? [String: Any])?["future"] as? String,
            "store"
        )

        let secondID = UUID(uuidString: "AAAAAAAA-BBBB-4CCC-8DDD-EEEEEEEEEEEE")!
        let second = try integration.install(
            fixture.makeAsset(id: secondID, name: "Second", video: "second-video", preview: "second-preview"))

        XCTAssertFalse(FileManager.default.fileExists(atPath: first.installedVideoURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.installedPreviewURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.installedVideoURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.installedPreviewURL.path))
        manifest = try fixture.manifest()
        XCTAssertNil(fixture.dictionary(id: first.assetID, in: manifest, key: "assets"))
        XCTAssertNotNil(fixture.dictionary(id: second.assetID, in: manifest, key: "assets"))
        XCTAssertEqual(try Data(contentsOf: fixture.manifestBackupURL), originalManifestBackup)
        XCTAssertEqual(try Data(contentsOf: fixture.storeBackupURL), originalStoreBackup)
    }

    func testReenableRetainsFirstActivationBackupBytesAndUninstallRestoresThatBaseline() throws {
        let fixture = try NativeAerialFixture()
        defer { fixture.remove() }
        let integration = NativeAerialIntegration(paths: fixture.paths)
        let originalManifest = try fixture.manifest()
        let originalStore = try fixture.wallpaperStore()

        let first = try integration.install(
            fixture.makeAsset(
                id: UUID(uuidString: "11111111-2222-4333-8444-555555555555")!,
                name: "First activation",
                video: "first-video",
                preview: "first-preview"
            ))
        let firstManifestBackup = try Data(contentsOf: fixture.manifestBackupURL)
        let firstStoreBackup = try Data(contentsOf: fixture.storeBackupURL)
        XCTAssertEqual(firstManifestBackup, fixture.originalManifestData)
        XCTAssertEqual(firstStoreBackup, fixture.originalStoreData)

        let second = try integration.install(
            fixture.makeAsset(
                id: UUID(uuidString: "AAAAAAAA-BBBB-4CCC-8DDD-EEEEEEEEEEEE")!,
                name: "Explicit re-enable",
                video: "second-video",
                preview: "second-preview"
            ))

        XCTAssertEqual(try Data(contentsOf: fixture.manifestBackupURL), firstManifestBackup)
        XCTAssertEqual(try Data(contentsOf: fixture.storeBackupURL), firstStoreBackup)
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.installedVideoURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.installedPreviewURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.installedVideoURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.installedPreviewURL.path))

        let result = try integration.uninstall()

        XCTAssertEqual(
            result,
            NativeAerialUninstallResult(
                removedInstallation: true,
                restoredWallpaperSelection: true
            ))
        XCTAssertTrue(fixture.propertyListsEqual(try fixture.manifest(), originalManifest))
        XCTAssertTrue(fixture.propertyListsEqual(try fixture.wallpaperStore(), originalStore))
        XCTAssertFalse(FileManager.default.fileExists(atPath: second.installedVideoURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: second.installedPreviewURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.manifestBackupURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.storeBackupURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.receiptURL.path))
    }

    /// macOS periodically re-extracts the Aerial catalog, which drops Motionpaper's entry and
    /// purges its media while the wallpaper store still selects it. Re-installing must heal
    /// that without touching the original backups, so Restore still returns the first baseline.
    func testReinstallHealsAfterAppleCatalogRefresh() throws {
        let fixture = try NativeAerialFixture()
        defer { fixture.remove() }
        let integration = NativeAerialIntegration(paths: fixture.paths)
        let originalStore = try fixture.wallpaperStore()
        let id = UUID(uuidString: "11111111-2222-4333-8444-555555555555")!
        let installed = try integration.install(
            fixture.makeAsset(id: id, name: "Installed", video: "video", preview: "preview"))
        let manifestBackup = try Data(contentsOf: fixture.manifestBackupURL)
        let storeBackup = try Data(contentsOf: fixture.storeBackupURL)

        try fixture.originalManifestData.write(to: fixture.paths.manifestURL)
        try FileManager.default.removeItem(at: installed.installedVideoURL)
        try FileManager.default.removeItem(at: installed.installedPreviewURL)
        let broken = try integration.currentInstallation()
        XCTAssertEqual(broken.state, .needsRepair)
        XCTAssertTrue(broken.wallpaperStoreSelectsAsset)
        XCTAssertTrue(broken.assetDroppedByCatalogRefresh)

        _ = try integration.install(
            fixture.makeAsset(id: id, name: "Installed", video: "video", preview: "preview"),
            selectionPolicy: .requireCurrentMotionpaperSelection)

        let healed = try integration.currentInstallation()
        XCTAssertEqual(healed.state, .active)
        XCTAssertFalse(healed.assetDroppedByCatalogRefresh)
        XCTAssertTrue(healed.wallpaperStoreSelectsAsset)
        XCTAssertEqual(try Data(contentsOf: fixture.manifestBackupURL), manifestBackup)
        XCTAssertEqual(try Data(contentsOf: fixture.storeBackupURL), storeBackup)
        XCTAssertTrue(try integration.uninstall().restoredWallpaperSelection)
        XCTAssertTrue(fixture.propertyListsEqual(try fixture.wallpaperStore(), originalStore))
    }

    func testCatalogRefreshIsNotHealedOnceTheUserPicksAnotherWallpaper() throws {
        let fixture = try NativeAerialFixture()
        defer { fixture.remove() }
        let integration = NativeAerialIntegration(paths: fixture.paths)
        let installed = try integration.install(
            fixture.makeAsset(
                id: UUID(uuidString: "11111111-2222-4333-8444-555555555555")!,
                name: "Installed", video: "video", preview: "preview"))
        try fixture.originalManifestData.write(to: fixture.paths.manifestURL)
        try FileManager.default.removeItem(at: installed.installedVideoURL)
        var store = try fixture.wallpaperStore()
        store["AllSpacesAndDisplays"] = fixture.individualRecord(marker: "user-choice")
        try fixture.writeStore(store)

        XCTAssertFalse(try integration.currentInstallation().assetDroppedByCatalogRefresh)
    }

    func testUninstallSelectivelyCleansOwnedDataRestoresSelectionAndResetsActiveBackups() throws {
        let fixture = try NativeAerialFixture()
        defer { fixture.remove() }
        let integration = NativeAerialIntegration(paths: fixture.paths)
        let asset = try fixture.makeAsset(
            id: UUID(uuidString: "11111111-2222-4333-8444-555555555555")!,
            name: "Installed",
            video: "video",
            preview: "preview"
        )
        let installation = try integration.install(asset)

        var manifest = try fixture.manifest()
        manifest["postInstallManifestField"] = "preserve"
        var assets = manifest["assets"] as! [[String: Any]]
        assets.append(["id": "POST-INSTALL-ASSET", "future": "preserve"])
        manifest["assets"] = assets
        try fixture.writeManifest(manifest)
        var store = try fixture.wallpaperStore()
        store["PostInstallStoreField"] = "preserve"
        try fixture.writeStore(store)

        let result = try integration.uninstall()

        XCTAssertEqual(
            result,
            NativeAerialUninstallResult(removedInstallation: true, restoredWallpaperSelection: true))
        XCTAssertFalse(FileManager.default.fileExists(atPath: installation.installedVideoURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: installation.installedPreviewURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.receiptURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.manifestBackupURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.storeBackupURL.path))

        manifest = try fixture.manifest()
        XCTAssertNil(fixture.dictionary(id: installation.assetID, in: manifest, key: "assets"))
        XCTAssertNil(
            fixture.dictionary(id: NativeAerialIntegration.categoryIdentifier, in: manifest, key: "categories"))
        XCTAssertNotNil(fixture.dictionary(id: NativeAerialFixture.foreignAssetID, in: manifest, key: "assets"))
        XCTAssertNotNil(fixture.dictionary(id: "POST-INSTALL-ASSET", in: manifest, key: "assets"))
        XCTAssertEqual(manifest["postInstallManifestField"] as? String, "preserve")

        store = try fixture.wallpaperStore()
        let originalStore = try fixture.plist(from: fixture.originalStoreData)
        for key in ["AllSpacesAndDisplays", "SystemDefault", "Displays", "Spaces"] {
            XCTAssertTrue(fixture.propertyListsEqual(store[key] as Any, originalStore[key] as Any), key)
        }
        XCTAssertEqual(store["PostInstallStoreField"] as? String, "preserve")
        XCTAssertEqual(
            try integration.currentInstallation(),
            NativeAerialInstallationStatus(
                state: .notInstalled, assetID: nil, wallpaperStoreSelectsAsset: false))
        XCTAssertEqual(
            try integration.uninstall(),
            NativeAerialUninstallResult(removedInstallation: false, restoredWallpaperSelection: false))

        // A later install must snapshot the user's current selection, not reuse the removed
        // installation's stale baseline.
        store["AllSpacesAndDisplays"] = fixture.individualRecord(marker: "new-user-selection")
        store["SystemDefault"] = fixture.individualRecord(marker: "new-user-default")
        try fixture.writeStore(store)
        let newBaseline = try Data(contentsOf: fixture.paths.wallpaperStoreURL)
        _ = try integration.install(
            fixture.makeAsset(
                id: UUID(uuidString: "AAAAAAAA-BBBB-4CCC-8DDD-EEEEEEEEEEEE")!,
                name: "Reinstalled",
                video: "video-two",
                preview: "preview-two"
            ))
        XCTAssertEqual(try Data(contentsOf: fixture.storeBackupURL), newBaseline)
    }

    func testUninstallDoesNotOverwriteAUserWallpaperChoiceMadeAfterInstall() throws {
        let fixture = try NativeAerialFixture()
        defer { fixture.remove() }
        let integration = NativeAerialIntegration(paths: fixture.paths)
        let installation = try integration.install(
            fixture.makeAsset(
                id: UUID(uuidString: "11111111-2222-4333-8444-555555555555")!,
                name: "Installed",
                video: "video",
                preview: "preview"
            ))

        var userStore = try fixture.wallpaperStore()
        userStore["AllSpacesAndDisplays"] = fixture.individualRecord(marker: "user-choice")
        userStore["SystemDefault"] = fixture.individualRecord(marker: "user-default")
        userStore["Displays"] = ["new-display": ["value": "do-not-restore-over-this"]]
        userStore["Spaces"] = ["new-space": ["value": "do-not-restore-over-this"]]
        try fixture.writeStore(userStore)
        let exactUserStoreData = try Data(contentsOf: fixture.paths.wallpaperStoreURL)

        let status = try integration.currentInstallation()
        XCTAssertEqual(status.state, .active)
        XCTAssertFalse(status.wallpaperStoreSelectsAsset)
        XCTAssertFalse(try integration.wallpaperStoreSelectsInstalledAsset())
        let result = try integration.uninstall()

        XCTAssertEqual(
            result,
            NativeAerialUninstallResult(removedInstallation: true, restoredWallpaperSelection: false))
        XCTAssertEqual(try Data(contentsOf: fixture.paths.wallpaperStoreURL), exactUserStoreData)
        XCTAssertFalse(FileManager.default.fileExists(atPath: installation.installedVideoURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: installation.installedPreviewURL.path))
    }

    func testUninstallRestoresOnlyThePrimarySelectionThatStillBelongsToMotionpaper() throws {
        let fixture = try NativeAerialFixture()
        defer { fixture.remove() }
        let integration = NativeAerialIntegration(paths: fixture.paths)
        _ = try integration.install(
            fixture.makeAsset(id: UUID(), name: "Installed", video: "video", preview: "preview"))

        var store = try fixture.wallpaperStore()
        let userChoice = fixture.individualRecord(marker: "new-user-choice")
        store["AllSpacesAndDisplays"] = userChoice
        try fixture.writeStore(store)
        XCTAssertEqual(try integration.currentInstallation().state, .needsRepair)

        let result = try integration.uninstall()
        XCTAssertTrue(result.restoredWallpaperSelection)
        let uninstalledStore = try fixture.wallpaperStore()
        let baseline = try fixture.plist(from: fixture.originalStoreData)
        XCTAssertTrue(
            fixture.propertyListsEqual(
                uninstalledStore["AllSpacesAndDisplays"] as Any, userChoice as Any))
        XCTAssertTrue(
            fixture.propertyListsEqual(
                uninstalledStore["SystemDefault"] as Any, baseline["SystemDefault"] as Any))
        XCTAssertTrue(try XCTUnwrap(uninstalledStore["Displays"] as? [String: Any]).isEmpty)
        XCTAssertTrue(try XCTUnwrap(uninstalledStore["Spaces"] as? [String: Any]).isEmpty)
    }

    func testAutomaticUpdatePolicyPreservesAUserWallpaperChangeAtomically() throws {
        let fixture = try NativeAerialFixture()
        defer { fixture.remove() }
        let integration = NativeAerialIntegration(paths: fixture.paths)
        let installed = try integration.install(
            fixture.makeAsset(id: UUID(), name: "First", video: "first-video", preview: "first-preview"))

        var userStore = try fixture.wallpaperStore()
        userStore["AllSpacesAndDisplays"] = fixture.individualRecord(marker: "user-all")
        userStore["SystemDefault"] = fixture.individualRecord(marker: "user-default")
        try fixture.writeStore(userStore)
        let update = try fixture.makeAsset(
            id: UUID(), name: "Automatic Update", video: "second-video", preview: "second-preview")
        let before = try [
            fixture.paths.manifestURL,
            fixture.paths.wallpaperStoreURL,
            fixture.manifestBackupURL,
            fixture.storeBackupURL,
            fixture.receiptURL,
            installed.installedVideoURL,
            installed.installedPreviewURL,
        ].map { ($0, try Data(contentsOf: $0)) }

        XCTAssertThrowsError(
            try integration.install(
                update, selectionPolicy: .requireCurrentMotionpaperSelection)
        ) { error in
            guard case NativeAerialIntegrationError.wallpaperSelectionChanged = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
        for (url, expected) in before {
            XCTAssertEqual(try Data(contentsOf: url), expected, url.path)
        }
        let rejectedVideo = fixture.paths.mediaDirectoryURL.appendingPathComponent(
            "\(update.identifier.uuidString.uppercased()).mov")
        let rejectedPreview = fixture.paths.thumbnailDirectoryURL.appendingPathComponent(
            "\(update.identifier.uuidString.uppercased()).png")
        XCTAssertFalse(FileManager.default.fileExists(atPath: rejectedVideo.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: rejectedPreview.path))

        // Explicit user activation retains the default replacement policy.
        let manuallyReenabled = try integration.install(update)
        XCTAssertEqual(manuallyReenabled.assetID, update.identifier.uuidString.uppercased())
        XCTAssertEqual(try integration.currentInstallation().state, .active)
    }

    func testAutomaticUpdatePolicyPreservesPerDisplayOverrides() throws {
        let fixture = try NativeAerialFixture()
        defer { fixture.remove() }
        let integration = NativeAerialIntegration(paths: fixture.paths)
        _ = try integration.install(
            fixture.makeAsset(id: UUID(), name: "First", video: "first-video", preview: "first-preview"))
        var store = try fixture.wallpaperStore()
        store["Displays"] = ["display-user-changed": fixture.individualRecord(marker: "override")]
        try fixture.writeStore(store)
        let exactStore = try Data(contentsOf: fixture.paths.wallpaperStoreURL)
        let exactManifest = try Data(contentsOf: fixture.paths.manifestURL)
        let exactReceipt = try Data(contentsOf: fixture.receiptURL)

        XCTAssertThrowsError(
            try integration.install(
                fixture.makeAsset(
                    id: UUID(), name: "Update", video: "second-video", preview: "second-preview"),
                selectionPolicy: .requireCurrentMotionpaperSelection)
        ) { error in
            guard case NativeAerialIntegrationError.wallpaperSelectionChanged = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
        XCTAssertEqual(try Data(contentsOf: fixture.paths.wallpaperStoreURL), exactStore)
        XCTAssertEqual(try Data(contentsOf: fixture.paths.manifestURL), exactManifest)
        XCTAssertEqual(try Data(contentsOf: fixture.receiptURL), exactReceipt)
    }

    func testUninstallRestoresWrappedPrimaryAndAuxiliaryOwnedReferences() throws {
        let fixture = try NativeAerialFixture()
        defer { fixture.remove() }
        let integration = NativeAerialIntegration(paths: fixture.paths)
        let installed = try integration.install(
            fixture.makeAsset(id: UUID(), name: "Installed", video: "video", preview: "preview"))
        var store = try fixture.wallpaperStore()
        let ownedSelection = try XCTUnwrap(store["AllSpacesAndDisplays"] as? [String: Any])
        let wrappedPrimary: [String: Any] = [
            "Type": "individual",
            "Desktop": ["MigratedSelection": ownedSelection],
            "Idle": ["MigratedSelection": ownedSelection],
        ]
        store["AllSpacesAndDisplays"] = wrappedPrimary
        store["Displays"] = ["display-migrated": ownedSelection]
        try fixture.writeStore(store)

        let damagedStatus = try integration.currentInstallation()
        XCTAssertEqual(damagedStatus.state, .needsRepair)
        XCTAssertTrue(damagedStatus.wallpaperStoreSelectsAsset)
        XCTAssertTrue(try integration.wallpaperStoreSelectsInstalledAsset())

        XCTAssertTrue(try integration.uninstall().restoredWallpaperSelection)
        let restored = try fixture.wallpaperStore()
        let baseline = try fixture.plist(from: fixture.originalStoreData)
        for key in ["AllSpacesAndDisplays", "SystemDefault", "Displays", "Spaces"] {
            XCTAssertTrue(fixture.propertyListsEqual(restored[key] as Any, baseline[key] as Any), key)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: installed.installedVideoURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: installed.installedPreviewURL.path))
    }

    func testUninstallFailsClosedForMixedOwnedAndNewerDisplayChoices() throws {
        let fixture = try NativeAerialFixture()
        defer { fixture.remove() }
        let integration = NativeAerialIntegration(paths: fixture.paths)
        let installed = try integration.install(
            fixture.makeAsset(id: UUID(), name: "Installed", video: "video", preview: "preview"))

        var store = try fixture.wallpaperStore()
        let ownedSelection = try XCTUnwrap(store["AllSpacesAndDisplays"] as? [String: Any])
        store["Displays"] = [
            "display-owned": ownedSelection,
            "display-user": fixture.individualRecord(marker: "newer-user-choice"),
        ]
        try fixture.writeStore(store)

        let exactManifest = try Data(contentsOf: fixture.paths.manifestURL)
        let exactStore = try Data(contentsOf: fixture.paths.wallpaperStoreURL)
        let exactReceipt = try Data(contentsOf: fixture.receiptURL)
        let exactManifestBackup = try Data(contentsOf: fixture.manifestBackupURL)
        let exactStoreBackup = try Data(contentsOf: fixture.storeBackupURL)
        let exactVideo = try Data(contentsOf: installed.installedVideoURL)
        let exactPreview = try Data(contentsOf: installed.installedPreviewURL)

        XCTAssertThrowsError(try integration.uninstall()) { error in
            guard case NativeAerialIntegrationError.mixedWallpaperSelection(let key) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertEqual(key, "Displays")
        }

        XCTAssertEqual(try Data(contentsOf: fixture.paths.manifestURL), exactManifest)
        XCTAssertEqual(try Data(contentsOf: fixture.paths.wallpaperStoreURL), exactStore)
        XCTAssertEqual(try Data(contentsOf: fixture.receiptURL), exactReceipt)
        XCTAssertEqual(try Data(contentsOf: fixture.manifestBackupURL), exactManifestBackup)
        XCTAssertEqual(try Data(contentsOf: fixture.storeBackupURL), exactStoreBackup)
        XCTAssertEqual(try Data(contentsOf: installed.installedVideoURL), exactVideo)
        XCTAssertEqual(try Data(contentsOf: installed.installedPreviewURL), exactPreview)
    }

    func testUninstallFailsClosedForProviderlessAuxiliarySibling() throws {
        let fixture = try NativeAerialFixture()
        defer { fixture.remove() }
        let integration = NativeAerialIntegration(paths: fixture.paths)
        let installed = try integration.install(
            fixture.makeAsset(id: UUID(), name: "Installed", video: "video", preview: "preview"))

        var store = try fixture.wallpaperStore()
        let ownedSelection = try XCTUnwrap(store["AllSpacesAndDisplays"] as? [String: Any])
        store["Spaces"] = [
            "space-owned": ownedSelection,
            "future-providerless-record": [
                "OpaqueSelection": Data("future-schema-data".utf8),
                "Revision": 2,
            ],
        ]
        try fixture.writeStore(store)
        let unchangedURLs = [
            fixture.paths.manifestURL,
            fixture.paths.wallpaperStoreURL,
            fixture.receiptURL,
            fixture.manifestBackupURL,
            fixture.storeBackupURL,
            installed.installedVideoURL,
            installed.installedPreviewURL,
        ]
        let before = try unchangedURLs.map { ($0, try Data(contentsOf: $0)) }

        XCTAssertThrowsError(try integration.uninstall()) { error in
            guard case NativeAerialIntegrationError.mixedWallpaperSelection(let key) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertEqual(key, "Spaces")
        }
        for (url, data) in before {
            XCTAssertEqual(try Data(contentsOf: url), data, url.path)
        }
    }

    func testUninstallFailsClosedForProviderlessPrimarySibling() throws {
        let fixture = try NativeAerialFixture()
        defer { fixture.remove() }
        let integration = NativeAerialIntegration(paths: fixture.paths)
        let installed = try integration.install(
            fixture.makeAsset(id: UUID(), name: "Installed", video: "video", preview: "preview"))

        var store = try fixture.wallpaperStore()
        let ownedSelection = try XCTUnwrap(store["AllSpacesAndDisplays"] as? [String: Any])
        store["AllSpacesAndDisplays"] = [
            "Type": "individual",
            "Desktop": ["MigratedSelection": ownedSelection],
            "Idle": ["MigratedSelection": ownedSelection],
            "FutureSelection": ["Opaque": Data("future-schema-data".utf8)],
        ]
        try fixture.writeStore(store)
        let unchangedURLs = [
            fixture.paths.manifestURL,
            fixture.paths.wallpaperStoreURL,
            fixture.receiptURL,
            fixture.manifestBackupURL,
            fixture.storeBackupURL,
            installed.installedVideoURL,
            installed.installedPreviewURL,
        ]
        let before = try unchangedURLs.map { ($0, try Data(contentsOf: $0)) }

        XCTAssertThrowsError(try integration.uninstall()) { error in
            guard case NativeAerialIntegrationError.mixedWallpaperSelection(let key) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertEqual(key, "AllSpacesAndDisplays")
        }
        for (url, data) in before {
            XCTAssertEqual(try Data(contentsOf: url), data, url.path)
        }
    }

    func testUninstallFailsClosedForProviderlessSiblingOnLinkedPrimary() throws {
        let fixture = try NativeAerialFixture()
        defer { fixture.remove() }
        let integration = NativeAerialIntegration(paths: fixture.paths)
        let installed = try integration.install(
            fixture.makeAsset(id: UUID(), name: "Installed", video: "video", preview: "preview"))

        var store = try fixture.wallpaperStore()
        var linkedSelection = try XCTUnwrap(store["AllSpacesAndDisplays"] as? [String: Any])
        linkedSelection["FutureSelection"] = ["Opaque": Data("future-schema-data".utf8)]
        store["AllSpacesAndDisplays"] = linkedSelection
        try fixture.writeStore(store)
        let unchangedURLs = [
            fixture.paths.manifestURL,
            fixture.paths.wallpaperStoreURL,
            fixture.receiptURL,
            fixture.manifestBackupURL,
            fixture.storeBackupURL,
            installed.installedVideoURL,
            installed.installedPreviewURL,
        ]
        let before = try unchangedURLs.map { ($0, try Data(contentsOf: $0)) }

        XCTAssertThrowsError(try integration.uninstall()) { error in
            guard case NativeAerialIntegrationError.mixedWallpaperSelection(let key) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertEqual(key, "AllSpacesAndDisplays")
        }
        for (url, data) in before {
            XCTAssertEqual(try Data(contentsOf: url), data, url.path)
        }
    }

    func testNestedProviderlessSelectionDataBlocksAutomaticUpdateAndRestoreWithoutMutation() throws {
        typealias StoreMutation = (inout [String: Any]) throws -> Void
        let cases: [(name: String, mutate: StoreMutation)] = [
            (
                "Linked field",
                { store in
                    var selection = store["AllSpacesAndDisplays"] as! [String: Any]
                    var linked = selection["Linked"] as! [String: Any]
                    linked["FutureLinkedState"] = ["Opaque": Data("linked".utf8)]
                    selection["Linked"] = linked
                    store["AllSpacesAndDisplays"] = selection
                }
            ),
            (
                "Content field",
                { store in
                    var selection = store["AllSpacesAndDisplays"] as! [String: Any]
                    var linked = selection["Linked"] as! [String: Any]
                    var content = linked["Content"] as! [String: Any]
                    content["FutureContentState"] = ["Opaque": Data("content".utf8)]
                    linked["Content"] = content
                    selection["Linked"] = linked
                    store["AllSpacesAndDisplays"] = selection
                }
            ),
            (
                "providerless Choices sibling",
                { store in
                    var selection = store["AllSpacesAndDisplays"] as! [String: Any]
                    var linked = selection["Linked"] as! [String: Any]
                    var content = linked["Content"] as! [String: Any]
                    var choices = content["Choices"] as! [[String: Any]]
                    choices.append(["OpaqueChoice": Data("choice".utf8), "Revision": 2])
                    content["Choices"] = choices
                    linked["Content"] = content
                    selection["Linked"] = linked
                    store["AllSpacesAndDisplays"] = selection
                }
            ),
            (
                "field on owned Choices record",
                { store in
                    var selection = store["AllSpacesAndDisplays"] as! [String: Any]
                    var linked = selection["Linked"] as! [String: Any]
                    var content = linked["Content"] as! [String: Any]
                    var choices = content["Choices"] as! [[String: Any]]
                    choices[0]["FutureChoiceState"] = ["Opaque": Data("choice-record".utf8)]
                    content["Choices"] = choices
                    linked["Content"] = content
                    selection["Linked"] = linked
                    store["AllSpacesAndDisplays"] = selection
                }
            ),
            (
                "Desktop wrapper branch",
                { store in
                    let owned = store["AllSpacesAndDisplays"] as! [String: Any]
                    store["AllSpacesAndDisplays"] = [
                        "Type": "individual",
                        "Desktop": [
                            "MigratedSelection": owned,
                            "FutureDesktopState": ["Opaque": Data("desktop".utf8)],
                        ],
                        "Idle": ["MigratedSelection": owned],
                    ]
                }
            ),
            (
                "Idle wrapper branch",
                { store in
                    let owned = store["AllSpacesAndDisplays"] as! [String: Any]
                    store["AllSpacesAndDisplays"] = [
                        "Type": "individual",
                        "Desktop": ["MigratedSelection": owned],
                        "Idle": [
                            "MigratedSelection": owned,
                            "FutureIdleState": ["Opaque": Data("idle".utf8)],
                        ],
                    ]
                }
            ),
        ]

        for testCase in cases {
            let fixture = try NativeAerialFixture()
            defer { fixture.remove() }
            let integration = NativeAerialIntegration(paths: fixture.paths)
            let installed = try integration.install(
                fixture.makeAsset(id: UUID(), name: "Installed", video: "video", preview: "preview"))
            var store = try fixture.wallpaperStore()
            try testCase.mutate(&store)
            try fixture.writeStore(store)
            let update = try fixture.makeAsset(
                id: UUID(), name: "Automatic update", video: "update-video", preview: "update-preview")
            let rejectedVideo = fixture.paths.mediaDirectoryURL.appendingPathComponent(
                "\(update.identifier.uuidString.uppercased()).mov")
            let rejectedPreview = fixture.paths.thumbnailDirectoryURL.appendingPathComponent(
                "\(update.identifier.uuidString.uppercased()).png")
            let protectedURLs = [
                fixture.paths.manifestURL,
                fixture.paths.wallpaperStoreURL,
                fixture.receiptURL,
                fixture.manifestBackupURL,
                fixture.storeBackupURL,
                installed.installedVideoURL,
                installed.installedPreviewURL,
            ]
            let before = try protectedURLs.map { ($0, try Data(contentsOf: $0)) }

            XCTAssertEqual(
                try integration.currentInstallation().state,
                .needsRepair,
                testCase.name
            )
            XCTAssertThrowsError(
                try integration.install(
                    update,
                    selectionPolicy: .requireCurrentMotionpaperSelection
                )
            ) { error in
                guard case NativeAerialIntegrationError.wallpaperSelectionChanged = error else {
                    return XCTFail("Unexpected error for \(testCase.name): \(error)")
                }
            }
            for (url, data) in before {
                XCTAssertEqual(try Data(contentsOf: url), data, "\(testCase.name): \(url.path)")
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: rejectedVideo.path), testCase.name)
            XCTAssertFalse(FileManager.default.fileExists(atPath: rejectedPreview.path), testCase.name)

            XCTAssertThrowsError(try integration.uninstall()) { error in
                guard case NativeAerialIntegrationError.mixedWallpaperSelection(let key) = error else {
                    return XCTFail("Unexpected error for \(testCase.name): \(error)")
                }
                XCTAssertEqual(key, "AllSpacesAndDisplays", testCase.name)
            }
            for (url, data) in before {
                XCTAssertEqual(try Data(contentsOf: url), data, "\(testCase.name): \(url.path)")
            }
        }
    }

    func testInstallRejectsNonOwnedMediaCollisionWithoutChangingFiles() throws {
        let fixture = try NativeAerialFixture()
        defer { fixture.remove() }
        let integration = NativeAerialIntegration(paths: fixture.paths)
        let id = UUID(uuidString: "11111111-2222-4333-8444-555555555555")!
        try FileManager.default.createDirectory(
            at: fixture.paths.mediaDirectoryURL, withIntermediateDirectories: true)
        let collision = fixture.paths.mediaDirectoryURL.appendingPathComponent("\(id.uuidString.uppercased()).mov")
        try Data("foreign-video".utf8).write(to: collision)
        let asset = try fixture.makeAsset(id: id, name: "Collision", video: "video", preview: "preview")

        XCTAssertThrowsError(try integration.install(asset)) { error in
            guard case NativeAerialIntegrationError.ownershipCollision = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }

        XCTAssertEqual(try Data(contentsOf: collision), Data("foreign-video".utf8))
        XCTAssertEqual(try Data(contentsOf: fixture.paths.manifestURL), fixture.originalManifestData)
        XCTAssertEqual(try Data(contentsOf: fixture.paths.wallpaperStoreURL), fixture.originalStoreData)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.receiptURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.manifestBackupURL.path))
    }

    func testModifiedOwnedMediaIsNotOverwrittenOrRemoved() throws {
        let fixture = try NativeAerialFixture()
        defer { fixture.remove() }
        let integration = NativeAerialIntegration(paths: fixture.paths)
        let id = UUID(uuidString: "11111111-2222-4333-8444-555555555555")!
        let installation = try integration.install(
            fixture.makeAsset(id: id, name: "Original", video: "video", preview: "preview"))
        try Data("externally-replaced".utf8).write(to: installation.installedVideoURL)

        XCTAssertEqual(try integration.currentInstallation().state, .needsRepair)
        XCTAssertThrowsError(
            try integration.install(
                fixture.makeAsset(id: id, name: "Update", video: "updated", preview: "updated-preview")))
        XCTAssertThrowsError(try integration.uninstall())
        XCTAssertEqual(try Data(contentsOf: installation.installedVideoURL), Data("externally-replaced".utf8))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.receiptURL.path))
    }

    func testForeignNestedSubcategoryBlocksUpdateAndUninstallWithoutMutation() throws {
        let fixture = try NativeAerialFixture()
        defer { fixture.remove() }
        let integration = NativeAerialIntegration(paths: fixture.paths)
        let installed = try integration.install(
            fixture.makeAsset(id: UUID(), name: "Installed", video: "video", preview: "preview"))

        var manifest = try fixture.manifest()
        var categories = manifest["categories"] as! [[String: Any]]
        let categoryIndex = try XCTUnwrap(
            categories.firstIndex { $0["id"] as? String == NativeAerialIntegration.categoryIdentifier })
        var subcategories = try XCTUnwrap(categories[categoryIndex]["subcategories"] as? [[String: Any]])
        subcategories.append([
            "id": UUID().uuidString.uppercased(),
            "localizedNameKey": "Future nested category",
        ])
        categories[categoryIndex]["subcategories"] = subcategories
        manifest["categories"] = categories
        try fixture.writeManifest(manifest)

        let protectedURLs = [
            fixture.paths.manifestURL,
            fixture.paths.wallpaperStoreURL,
            fixture.receiptURL,
            fixture.manifestBackupURL,
            fixture.storeBackupURL,
            installed.installedVideoURL,
            installed.installedPreviewURL,
        ]
        let before = try protectedURLs.map { ($0, try Data(contentsOf: $0)) }
        XCTAssertEqual(try integration.currentInstallation().state, .needsRepair)

        XCTAssertThrowsError(
            try integration.install(
                fixture.makeAsset(id: UUID(), name: "Update", video: "new", preview: "new-preview"))
        ) { error in
            guard case NativeAerialIntegrationError.ownershipCollision = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
        XCTAssertThrowsError(try integration.uninstall()) { error in
            guard case NativeAerialIntegrationError.ownershipCollision = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
        for (url, data) in before {
            XCTAssertEqual(try Data(contentsOf: url), data, url.path)
        }
    }

    func testMalformedManifestAndWallpaperStoreAreRejectedBeforeMutation() throws {
        do {
            let fixture = try NativeAerialFixture()
            defer { fixture.remove() }
            var malformed = try fixture.manifest()
            malformed["assets"] = ["not": "an array"]
            try fixture.writeManifest(malformed)
            let exactMalformedData = try Data(contentsOf: fixture.paths.manifestURL)
            let asset = try fixture.makeAsset(
                id: UUID(), name: "Malformed", video: "video", preview: "preview")

            XCTAssertThrowsError(try NativeAerialIntegration(paths: fixture.paths).install(asset)) { error in
                guard case NativeAerialIntegrationError.malformedManifest = error else {
                    return XCTFail("Unexpected error: \(error)")
                }
            }
            XCTAssertEqual(try Data(contentsOf: fixture.paths.manifestURL), exactMalformedData)
            XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.manifestBackupURL.path))
        }

        do {
            let fixture = try NativeAerialFixture()
            defer { fixture.remove() }
            var malformed = try fixture.wallpaperStore()
            malformed.removeValue(forKey: "Spaces")
            try fixture.writeStore(malformed)
            let exactMalformedData = try Data(contentsOf: fixture.paths.wallpaperStoreURL)
            let asset = try fixture.makeAsset(
                id: UUID(), name: "Malformed", video: "video", preview: "preview")

            XCTAssertThrowsError(try NativeAerialIntegration(paths: fixture.paths).install(asset)) { error in
                guard case NativeAerialIntegrationError.malformedWallpaperStore = error else {
                    return XCTFail("Unexpected error: \(error)")
                }
            }
            XCTAssertEqual(try Data(contentsOf: fixture.paths.wallpaperStoreURL), exactMalformedData)
            XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.storeBackupURL.path))
        }
    }

    func testFractionalManifestVersionIsRejectedBeforeMutation() throws {
        let fixture = try NativeAerialFixture()
        defer { fixture.remove() }
        var malformed = try fixture.manifest()
        malformed["version"] = 1.5
        try fixture.writeManifest(malformed)
        let exactManifestData = try Data(contentsOf: fixture.paths.manifestURL)
        let exactStoreData = try Data(contentsOf: fixture.paths.wallpaperStoreURL)
        let asset = try fixture.makeAsset(
            id: UUID(), name: "Fractional schema", video: "video", preview: "preview")
        let installedVideo = fixture.paths.mediaDirectoryURL.appendingPathComponent(
            "\(asset.identifier.uuidString.uppercased()).mov")

        XCTAssertThrowsError(try NativeAerialIntegration(paths: fixture.paths).install(asset)) { error in
            guard case NativeAerialIntegrationError.malformedManifest = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }

        XCTAssertEqual(try Data(contentsOf: fixture.paths.manifestURL), exactManifestData)
        XCTAssertEqual(try Data(contentsOf: fixture.paths.wallpaperStoreURL), exactStoreData)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.manifestBackupURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.storeBackupURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.receiptURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: installedVideo.path))
    }

    func testFailureAfterManifestWriteRollsBackEveryTouchedFile() throws {
        enum InjectedFailure: Error { case stop }

        let fixture = try NativeAerialFixture()
        defer { fixture.remove() }
        let asset = try fixture.makeAsset(
            id: UUID(uuidString: "11111111-2222-4333-8444-555555555555")!,
            name: "Rollback",
            video: "video",
            preview: "preview"
        )
        let expectedVideo = fixture.paths.mediaDirectoryURL.appendingPathComponent("\(asset.identifier.uuidString).mov")
        let expectedPreview = fixture.paths.thumbnailDirectoryURL.appendingPathComponent(
            "\(asset.identifier.uuidString).png")
        let integration = NativeAerialIntegration(paths: fixture.paths) { point in
            if point == .writeWallpaperStore { throw InjectedFailure.stop }
        }

        XCTAssertThrowsError(try integration.install(asset)) { error in
            guard case InjectedFailure.stop = error else { return XCTFail("Unexpected error: \(error)") }
        }

        XCTAssertEqual(try Data(contentsOf: fixture.paths.manifestURL), fixture.originalManifestData)
        XCTAssertEqual(try Data(contentsOf: fixture.paths.wallpaperStoreURL), fixture.originalStoreData)
        for url in [
            expectedVideo,
            expectedPreview,
            fixture.receiptURL,
            fixture.manifestBackupURL,
            fixture.storeBackupURL,
        ] {
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), url.path)
        }
    }

    func testEveryInitialRegistrationCheckpointRollsBackToTheExactBaseline() throws {
        enum InjectedFailure: Error { case stop }

        let checkpoints: [NativeAerialMutationPoint] = [
            .writeManifestBackup,
            .writeWallpaperStoreBackup,
            .writeOwnershipReceipt,
            .installVideo,
            .installPreview,
            .writeManifest,
            .writeWallpaperStore,
        ]

        for checkpoint in checkpoints {
            let fixture = try NativeAerialFixture()
            defer { fixture.remove() }
            let asset = try fixture.makeAsset(
                id: UUID(), name: "Interrupted registration", video: "video", preview: "preview")
            let expectedVideo = fixture.paths.mediaDirectoryURL.appendingPathComponent(
                "\(asset.identifier.uuidString.uppercased()).mov")
            let expectedPreview = fixture.paths.thumbnailDirectoryURL.appendingPathComponent(
                "\(asset.identifier.uuidString.uppercased()).png")
            let integration = NativeAerialIntegration(paths: fixture.paths) { point in
                if point == checkpoint { throw InjectedFailure.stop }
            }

            XCTAssertThrowsError(try integration.install(asset)) { error in
                guard case InjectedFailure.stop = error else {
                    return XCTFail("Unexpected error at \(checkpoint): \(error)")
                }
            }

            XCTAssertEqual(
                try Data(contentsOf: fixture.paths.manifestURL),
                fixture.originalManifestData,
                "\(checkpoint)"
            )
            XCTAssertEqual(
                try Data(contentsOf: fixture.paths.wallpaperStoreURL),
                fixture.originalStoreData,
                "\(checkpoint)"
            )
            for url in [
                expectedVideo,
                expectedPreview,
                fixture.receiptURL,
                fixture.manifestBackupURL,
                fixture.storeBackupURL,
            ] {
                XCTAssertFalse(
                    FileManager.default.fileExists(atPath: url.path),
                    "\(checkpoint): \(url.path)"
                )
            }
            XCTAssertEqual(try integration.currentInstallation().state, .notInstalled, "\(checkpoint)")
        }
    }

    func testEveryUninstallCheckpointRollsBackToTheExactInstalledState() throws {
        enum InjectedFailure: Error { case stop }

        let checkpoints: [(point: NativeAerialMutationPoint, occurrence: Int)] = [
            (.writeManifest, 1),
            (.writeWallpaperStore, 1),
            (.removeOwnedMedia, 1),
            (.removeOwnedMedia, 2),
            (.removeActiveBackups, 1),
            (.removeOwnershipReceipt, 1),
        ]

        for checkpoint in checkpoints {
            let fixture = try NativeAerialFixture()
            defer { fixture.remove() }
            let installer = NativeAerialIntegration(paths: fixture.paths)
            let installed = try installer.install(
                fixture.makeAsset(id: UUID(), name: "Installed", video: "video", preview: "preview"))
            let protectedURLs = [
                fixture.paths.manifestURL,
                fixture.paths.wallpaperStoreURL,
                fixture.receiptURL,
                fixture.manifestBackupURL,
                fixture.storeBackupURL,
                installed.installedVideoURL,
                installed.installedPreviewURL,
            ]
            let before = try protectedURLs.map { ($0, try Data(contentsOf: $0)) }
            var seen = 0
            let interrupted = NativeAerialIntegration(paths: fixture.paths) { point in
                guard point == checkpoint.point else { return }
                seen += 1
                if seen == checkpoint.occurrence { throw InjectedFailure.stop }
            }

            XCTAssertThrowsError(try interrupted.uninstall()) { error in
                guard case InjectedFailure.stop = error else {
                    return XCTFail(
                        "Unexpected error at \(checkpoint.point) #\(checkpoint.occurrence): \(error)")
                }
            }

            for (url, data) in before {
                XCTAssertEqual(
                    try Data(contentsOf: url),
                    data,
                    "\(checkpoint.point) #\(checkpoint.occurrence): \(url.path)"
                )
            }
            XCTAssertEqual(
                try installer.currentInstallation().state,
                .active,
                "\(checkpoint.point) #\(checkpoint.occurrence)"
            )
        }
    }

    func testRollbackFailurePreservesRecoveryWorkspaceAndBlocksFurtherMutation() throws {
        enum InjectedFailure: Error { case stop }

        let fixture = try NativeAerialFixture()
        defer { fixture.remove() }
        let asset = try fixture.makeAsset(
            id: UUID(uuidString: "11111111-2222-4333-8444-555555555555")!,
            name: "Rollback failure",
            video: "video",
            preview: "preview"
        )
        let integration = NativeAerialIntegration(paths: fixture.paths) { point in
            guard point == .writeWallpaperStore else { return }
            try FileManager.default.removeItem(at: fixture.paths.manifestURL)
            try FileManager.default.createDirectory(
                at: fixture.paths.manifestURL, withIntermediateDirectories: false)
            throw InjectedFailure.stop
        }

        XCTAssertThrowsError(try integration.install(asset)) { error in
            guard case NativeAerialIntegrationError.rollbackFailed = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }

        let workspace = fixture.paths.backupDirectoryURL.appendingPathComponent(
            ".transaction", isDirectory: true)
        let recoveryMarker = workspace.appendingPathComponent(".recovery-required")
        XCTAssertTrue(FileManager.default.fileExists(atPath: workspace.path))
        XCTAssertEqual(
            try Data(contentsOf: recoveryMarker),
            Data(NativeAerialIntegration.ownerIdentifier.utf8)
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.receiptURL.path))
        let workspaceContents = try Set(
            FileManager.default.contentsOfDirectory(atPath: workspace.path))

        XCTAssertThrowsError(try NativeAerialIntegration(paths: fixture.paths).uninstall()) { error in
            guard case NativeAerialIntegrationError.recoveryRequired(let reportedURL) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertEqual(reportedURL.standardizedFileURL, workspace.standardizedFileURL)
        }
        XCTAssertEqual(
            try Set(FileManager.default.contentsOfDirectory(atPath: workspace.path)),
            workspaceContents
        )
        XCTAssertEqual(try integration.currentInstallation().state, .needsRepair)
    }

    func testInterruptedUpdateJournalCanCleanCurrentAndPreviousAssets() throws {
        enum InjectedFailure: Error { case processDied }

        let fixture = try NativeAerialFixture()
        defer { fixture.remove() }
        let firstIntegration = NativeAerialIntegration(paths: fixture.paths)
        let first = try firstIntegration.install(
            fixture.makeAsset(
                id: UUID(uuidString: "11111111-2222-4333-8444-555555555555")!,
                name: "First",
                video: "first-video",
                preview: "first-preview"
            ))
        let secondAsset = try fixture.makeAsset(
            id: UUID(uuidString: "AAAAAAAA-BBBB-4CCC-8DDD-EEEEEEEEEEEE")!,
            name: "Second",
            video: "second-video",
            preview: "second-preview"
        )
        var interruptedReceiptData: Data?
        let interruptedIntegration = NativeAerialIntegration(paths: fixture.paths) { point in
            if point == .installVideo {
                interruptedReceiptData = try Data(contentsOf: fixture.receiptURL)
                throw InjectedFailure.processDied
            }
        }

        XCTAssertThrowsError(try interruptedIntegration.install(secondAsset))
        let journal = try XCTUnwrap(interruptedReceiptData)
        let journalObject = try XCTUnwrap(
            JSONSerialization.jsonObject(with: journal) as? [String: Any])
        XCTAssertEqual(journalObject["assetID"] as? String, secondAsset.identifier.uuidString)
        let pending = try XCTUnwrap(journalObject["pendingCleanup"] as? [[String: Any]])
        XCTAssertEqual(pending.map { $0["assetID"] as? String }, [first.assetID])

        // Replaying the journal models a process death: unlike a thrown in-process failure, there
        // is no transaction rollback. The next launch must still recognize and clean both UUIDs.
        try journal.write(to: fixture.receiptURL)
        XCTAssertEqual(try firstIntegration.currentInstallation().state, .needsRepair)
        let repaired = try firstIntegration.install(secondAsset)
        let repairedManifest = try fixture.manifest()
        XCTAssertNil(fixture.dictionary(id: first.assetID, in: repairedManifest, key: "assets"))
        XCTAssertNotNil(fixture.dictionary(id: repaired.assetID, in: repairedManifest, key: "assets"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.installedVideoURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.installedPreviewURL.path))
        XCTAssertEqual(try firstIntegration.currentInstallation().state, .active)

        let result = try firstIntegration.uninstall()
        XCTAssertTrue(result.removedInstallation)
        XCTAssertTrue(result.restoredWallpaperSelection)
        XCTAssertFalse(FileManager.default.fileExists(atPath: repaired.installedVideoURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: repaired.installedPreviewURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.receiptURL.path))
    }

    func testInterruptedSameIdentifierUpdateCanRepairMixedMediaAndNeverLooksActive() throws {
        enum InjectedFailure: Error { case processDied }

        let fixture = try NativeAerialFixture()
        defer { fixture.remove() }
        let identifier = UUID(uuidString: "11111111-2222-4333-8444-555555555555")!
        let integration = NativeAerialIntegration(paths: fixture.paths)
        let installed = try integration.install(
            fixture.makeAsset(
                id: identifier, name: "Original", video: "old-video", preview: "old-preview"))
        let update = try fixture.makeAsset(
            id: identifier, name: "Updated", video: "new-video", preview: "new-preview")

        var interruptedReceipt: Data?
        var interruptedVideo: Data?
        let mixedMediaIntegration = NativeAerialIntegration(paths: fixture.paths) { point in
            if point == .installPreview {
                interruptedReceipt = try Data(contentsOf: fixture.receiptURL)
                interruptedVideo = try Data(contentsOf: installed.installedVideoURL)
                throw InjectedFailure.processDied
            }
        }
        XCTAssertThrowsError(try mixedMediaIntegration.install(update))

        // Recreate the durable write boundary: the journal and new video reached disk while the
        // preview and native registrations still describe the previous same-ID generation.
        try XCTUnwrap(interruptedReceipt).write(to: fixture.receiptURL)
        try XCTUnwrap(interruptedVideo).write(to: installed.installedVideoURL)
        XCTAssertEqual(try Data(contentsOf: installed.installedPreviewURL), Data("old-preview".utf8))
        XCTAssertEqual(try integration.currentInstallation().state, .needsRepair)

        _ = try integration.install(update)
        XCTAssertEqual(try Data(contentsOf: installed.installedVideoURL), Data("new-video".utf8))
        XCTAssertEqual(try Data(contentsOf: installed.installedPreviewURL), Data("new-preview".utf8))
        XCTAssertEqual(try integration.currentInstallation().state, .active)

        let finalUpdate = try fixture.makeAsset(
            id: identifier, name: "Final", video: "final-video", preview: "final-preview")
        var completedMediaReceipt: Data?
        var completedVideo: Data?
        var completedPreview: Data?
        let completedMediaIntegration = NativeAerialIntegration(paths: fixture.paths) { point in
            if point == .writeManifest {
                completedMediaReceipt = try Data(contentsOf: fixture.receiptURL)
                completedVideo = try Data(contentsOf: installed.installedVideoURL)
                completedPreview = try Data(contentsOf: installed.installedPreviewURL)
                throw InjectedFailure.processDied
            }
        }
        XCTAssertThrowsError(try completedMediaIntegration.install(finalUpdate))
        try XCTUnwrap(completedMediaReceipt).write(to: fixture.receiptURL)
        try XCTUnwrap(completedVideo).write(to: installed.installedVideoURL)
        try XCTUnwrap(completedPreview).write(to: installed.installedPreviewURL)

        // Even when both files match the new generation, an unfinished receipt journal is repair,
        // not an active installation.
        XCTAssertEqual(try integration.currentInstallation().state, .needsRepair)
        _ = try integration.install(finalUpdate)
        XCTAssertEqual(try integration.currentInstallation().state, .active)
    }

    func testInterruptedUninstallFinishesAfterLiveStateWasAlreadyCleared() throws {
        enum InjectedFailure: Error { case processDied }

        let fixture = try NativeAerialFixture()
        defer { fixture.remove() }
        let integration = NativeAerialIntegration(paths: fixture.paths)
        let installed = try integration.install(
            fixture.makeAsset(id: UUID(), name: "Installed", video: "video", preview: "preview"))
        var cleanedManifest: Data?
        var cleanedStore: Data?
        let interrupted = NativeAerialIntegration(paths: fixture.paths) { point in
            if point == .removeOwnershipReceipt {
                cleanedManifest = try Data(contentsOf: fixture.paths.manifestURL)
                cleanedStore = try Data(contentsOf: fixture.paths.wallpaperStoreURL)
                throw InjectedFailure.processDied
            }
        }
        XCTAssertThrowsError(try interrupted.uninstall())

        // Replay the exact persistent state at the last uninstall boundary. The in-process throw
        // rolled it back, while an actual process death would leave live state clean, backups gone,
        // and the receipt as the final recovery anchor.
        try XCTUnwrap(cleanedManifest).write(to: fixture.paths.manifestURL)
        try XCTUnwrap(cleanedStore).write(to: fixture.paths.wallpaperStoreURL)
        try FileManager.default.removeItem(at: installed.installedVideoURL)
        try FileManager.default.removeItem(at: installed.installedPreviewURL)
        try FileManager.default.removeItem(at: fixture.manifestBackupURL)
        try FileManager.default.removeItem(at: fixture.storeBackupURL)

        XCTAssertEqual(try integration.currentInstallation().state, .needsRepair)
        XCTAssertEqual(
            try integration.uninstall(),
            NativeAerialUninstallResult(
                removedInstallation: true, restoredWallpaperSelection: false))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.receiptURL.path))
        XCTAssertEqual(try integration.currentInstallation().state, .notInstalled)
    }

    func testOrphanedBackupsAreReplacedOnlyWhenNoOwnedNativeStateExists() throws {
        do {
            let fixture = try NativeAerialFixture()
            defer { fixture.remove() }
            try FileManager.default.createDirectory(
                at: fixture.paths.backupDirectoryURL, withIntermediateDirectories: true)
            try fixture.originalManifestData.write(to: fixture.manifestBackupURL)

            _ = try NativeAerialIntegration(paths: fixture.paths).install(
                fixture.makeAsset(id: UUID(), name: "Recovered", video: "video", preview: "preview"))

            XCTAssertEqual(try Data(contentsOf: fixture.manifestBackupURL), fixture.originalManifestData)
            XCTAssertEqual(try Data(contentsOf: fixture.storeBackupURL), fixture.originalStoreData)
        }

        do {
            let fixture = try NativeAerialFixture()
            defer { fixture.remove() }
            try FileManager.default.createDirectory(
                at: fixture.paths.backupDirectoryURL, withIntermediateDirectories: true)
            let unrelated = Data("not-a-motionpaper-baseline".utf8)
            try unrelated.write(to: fixture.manifestBackupURL)

            XCTAssertThrowsError(
                try NativeAerialIntegration(paths: fixture.paths).install(
                    fixture.makeAsset(id: UUID(), name: "Unsafe", video: "video", preview: "preview")))
            XCTAssertEqual(try Data(contentsOf: fixture.manifestBackupURL), unrelated)
            XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.storeBackupURL.path))
        }

        do {
            let fixture = try NativeAerialFixture()
            defer { fixture.remove() }
            try FileManager.default.createDirectory(
                at: fixture.paths.backupDirectoryURL, withIntermediateDirectories: true)
            let baseline = Data("do-not-overwrite".utf8)
            try baseline.write(to: fixture.manifestBackupURL)
            var manifest = try fixture.manifest()
            var assets = manifest["assets"] as! [[String: Any]]
            assets.append([
                "id": UUID().uuidString,
                "source": NativeAerialIntegration.ownerIdentifier,
            ])
            manifest["assets"] = assets
            try fixture.writeManifest(manifest)

            XCTAssertThrowsError(
                try NativeAerialIntegration(paths: fixture.paths).install(
                    fixture.makeAsset(id: UUID(), name: "Unsafe", video: "video", preview: "preview")))
            XCTAssertEqual(try Data(contentsOf: fixture.manifestBackupURL), baseline)
            XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.storeBackupURL.path))
        }
    }

    func testMissingEncodedOptionsUsesNativeFillScreenFallback() throws {
        let fixture = try NativeAerialFixture()
        defer { fixture.remove() }
        var store = try fixture.wallpaperStore()
        for rootKey in ["AllSpacesAndDisplays", "SystemDefault"] {
            var record = try XCTUnwrap(store[rootKey] as? [String: Any])
            for sectionKey in ["Desktop", "Idle"] {
                var section = try XCTUnwrap(record[sectionKey] as? [String: Any])
                var content = try XCTUnwrap(section["Content"] as? [String: Any])
                content.removeValue(forKey: "EncodedOptionValues")
                section["Content"] = content
                record[sectionKey] = section
            }
            store[rootKey] = record
        }
        try fixture.writeStore(store)
        let integration = NativeAerialIntegration(paths: fixture.paths)
        _ = try integration.install(
            fixture.makeAsset(id: UUID(), name: "Fallback", video: "video", preview: "preview"))

        let encoded = try fixture.linkedEncodedOptions(in: fixture.wallpaperStore())
        let decoded = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: encoded, options: [], format: nil)
                as? [String: Any])
        let values = try XCTUnwrap(decoded["values"] as? [String: Any])
        let placement = try XCTUnwrap(values["placement"] as? [String: Any])
        let picker = try XCTUnwrap(placement["picker"] as? [String: Any])
        let first = try XCTUnwrap(picker["_0"] as? [String: Any])
        XCTAssertEqual(first["id"] as? String, "FillScreen")
    }

    func testBackupIntegrityIsRequiredBeforeUninstallOrUpdate() throws {
        let fixture = try NativeAerialFixture()
        defer { fixture.remove() }
        let integration = NativeAerialIntegration(paths: fixture.paths)
        let installed = try integration.install(
            fixture.makeAsset(id: UUID(), name: "Installed", video: "video", preview: "preview"))

        var validButDifferentBackup = try fixture.plist(from: fixture.originalStoreData)
        validButDifferentBackup["FutureStore"] = ["changed": true]
        let changedBackupData = try PropertyListSerialization.data(
            fromPropertyList: validButDifferentBackup, format: .binary, options: 0)
        try changedBackupData.write(to: fixture.storeBackupURL)
        let liveManifest = try Data(contentsOf: fixture.paths.manifestURL)
        let liveStore = try Data(contentsOf: fixture.paths.wallpaperStoreURL)

        XCTAssertEqual(try integration.currentInstallation().state, .needsRepair)
        XCTAssertThrowsError(try integration.uninstall()) { error in
            guard case NativeAerialIntegrationError.inconsistentBackups = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
        XCTAssertEqual(try Data(contentsOf: fixture.paths.manifestURL), liveManifest)
        XCTAssertEqual(try Data(contentsOf: fixture.paths.wallpaperStoreURL), liveStore)
        XCTAssertEqual(try Data(contentsOf: fixture.storeBackupURL), changedBackupData)
        XCTAssertTrue(FileManager.default.fileExists(atPath: installed.installedVideoURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: installed.installedPreviewURL.path))
    }

    func testStatusDetectsSemanticallyDamagedManifestAndStoreRegistrations() throws {
        for damage in 0..<5 {
            let fixture = try NativeAerialFixture()
            defer { fixture.remove() }
            let integration = NativeAerialIntegration(paths: fixture.paths)
            let installed = try integration.install(
                fixture.makeAsset(id: UUID(), name: "Installed", video: "video", preview: "preview"))

            if damage < 4 {
                var manifest = try fixture.manifest()
                var assets = manifest["assets"] as! [[String: Any]]
                var categories = manifest["categories"] as! [[String: Any]]
                let assetIndex = try XCTUnwrap(
                    assets.firstIndex { $0["id"] as? String == installed.assetID })
                let categoryIndex = try XCTUnwrap(
                    categories.firstIndex {
                        $0["id"] as? String == NativeAerialIntegration.categoryIdentifier
                    })
                switch damage {
                case 0:
                    assets[assetIndex]["url-4K-SDR-240FPS"] = "file:///wrong.mov"
                case 1:
                    categories[categoryIndex]["representativeAssetID"] = UUID().uuidString
                case 2:
                    var subcategories = categories[categoryIndex]["subcategories"] as! [[String: Any]]
                    subcategories[0]["representativeAssetID"] = UUID().uuidString
                    categories[categoryIndex]["subcategories"] = subcategories
                default:
                    assets.append(assets[assetIndex])
                }
                manifest["assets"] = assets
                manifest["categories"] = categories
                try fixture.writeManifest(manifest)
            } else {
                var store = try fixture.wallpaperStore()
                var selection = store["AllSpacesAndDisplays"] as! [String: Any]
                var linked = selection["Linked"] as! [String: Any]
                var content = linked["Content"] as! [String: Any]
                var choices = content["Choices"] as! [[String: Any]]
                choices[0]["Files"] = ["unexpected"]
                content["Choices"] = choices
                linked["Content"] = content
                selection["Linked"] = linked
                store["AllSpacesAndDisplays"] = selection
                try fixture.writeStore(store)
                XCTAssertTrue(try integration.wallpaperStoreSelectsInstalledAsset())
            }

            XCTAssertEqual(try integration.currentInstallation().state, .needsRepair, "damage \(damage)")
        }
    }

    func testOverlappingExplicitStoreAndMediaDestinationIsRejectedBeforeMutation() throws {
        let fixture = try NativeAerialFixture()
        defer { fixture.remove() }
        let identifier = UUID(uuidString: "11111111-2222-4333-8444-555555555555")!
        let collidingStore = fixture.paths.mediaDirectoryURL.appendingPathComponent(
            "\(identifier.uuidString).mov")
        try FileManager.default.createDirectory(
            at: collidingStore.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fixture.originalStoreData.write(to: collidingStore)
        let explicitPaths = NativeAerialIntegrationPaths(
            wallpaperRootURL: fixture.paths.wallpaperRootURL,
            manifestURL: fixture.paths.manifestURL,
            wallpaperStoreURL: collidingStore,
            mediaDirectoryURL: fixture.paths.mediaDirectoryURL,
            thumbnailDirectoryURL: fixture.paths.thumbnailDirectoryURL,
            backupDirectoryURL: fixture.paths.backupDirectoryURL
        )
        let asset = try fixture.makeAsset(
            id: identifier, name: "Collision", video: "video", preview: "preview")

        XCTAssertThrowsError(try NativeAerialIntegration(paths: explicitPaths).install(asset)) { error in
            guard case NativeAerialIntegrationError.unsafePathConfiguration = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
        XCTAssertEqual(try Data(contentsOf: fixture.paths.manifestURL), fixture.originalManifestData)
        XCTAssertEqual(try Data(contentsOf: collidingStore), fixture.originalStoreData)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.receiptURL.path))
    }

    func testLifecycleLockRejectsAConcurrentWriterBeforeItCanMutate() throws {
        let fixture = try NativeAerialFixture()
        defer { fixture.remove() }
        let firstAsset = try fixture.makeAsset(
            id: UUID(), name: "First", video: "first-video", preview: "first-preview")
        let secondAsset = try fixture.makeAsset(
            id: UUID(), name: "Second", video: "second-video", preview: "second-preview")
        let secondIntegration = NativeAerialIntegration(paths: fixture.paths)
        var concurrentError: Error?
        let firstIntegration = NativeAerialIntegration(paths: fixture.paths) { point in
            guard point == .writeManifestBackup else { return }
            do {
                _ = try secondIntegration.install(secondAsset)
            } catch {
                concurrentError = error
            }
        }

        _ = try firstIntegration.install(firstAsset)
        guard let concurrentError,
            case NativeAerialIntegrationError.operationInProgress = concurrentError
        else {
            return XCTFail("Expected an operation-in-progress error, got \(String(describing: concurrentError))")
        }
        XCTAssertEqual(try firstIntegration.currentInstallation().state, .active)
    }

    func testAbandonedOwnedTransactionWorkspaceIsReportedAndReclaimed() throws {
        let fixture = try NativeAerialFixture()
        defer { fixture.remove() }
        let integration = NativeAerialIntegration(paths: fixture.paths)
        let asset = try fixture.makeAsset(
            id: UUID(), name: "Installed", video: "video", preview: "preview")
        _ = try integration.install(asset)

        let workspace = fixture.paths.backupDirectoryURL.appendingPathComponent(
            ".transaction", isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: false)
        try Data(NativeAerialIntegration.ownerIdentifier.utf8).write(
            to: workspace.appendingPathComponent(".owner"))
        try Data("private-snapshot".utf8).write(
            to: workspace.appendingPathComponent(UUID().uuidString))

        XCTAssertEqual(try integration.currentInstallation().state, .needsRepair)
        _ = try integration.install(asset)
        XCTAssertFalse(FileManager.default.fileExists(atPath: workspace.path))
        XCTAssertEqual(try integration.currentInstallation().state, .active)

        _ = try integration.uninstall()
        let preparing = fixture.paths.backupDirectoryURL.appendingPathComponent(
            ".transaction.prepare-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: preparing, withIntermediateDirectories: false)
        XCTAssertEqual(try integration.currentInstallation().state, .needsRepair)
        XCTAssertFalse(try integration.uninstall().removedInstallation)
        XCTAssertFalse(FileManager.default.fileExists(atPath: preparing.path))
        XCTAssertEqual(try integration.currentInstallation().state, .notInstalled)

        let reclaim = fixture.paths.backupDirectoryURL.appendingPathComponent(
            ".transaction.reclaim-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: reclaim, withIntermediateDirectories: false)
        try Data(NativeAerialIntegration.ownerIdentifier.utf8).write(
            to: reclaim.appendingPathComponent(".owner"))
        try Data("snapshot".utf8).write(to: reclaim.appendingPathComponent(UUID().uuidString))
        XCTAssertEqual(try integration.currentInstallation().state, .needsRepair)
        XCTAssertFalse(try integration.uninstall().removedInstallation)
        XCTAssertFalse(FileManager.default.fileExists(atPath: reclaim.path))

        let stagedMarker = fixture.paths.backupDirectoryURL.appendingPathComponent(
            ".transaction.marker-\(UUID().uuidString)")
        try Data(NativeAerialIntegration.ownerIdentifier.utf8).write(to: stagedMarker)
        XCTAssertEqual(try integration.currentInstallation().state, .needsRepair)
        XCTAssertFalse(try integration.uninstall().removedInstallation)
        XCTAssertFalse(FileManager.default.fileExists(atPath: stagedMarker.path))
    }

    func testUnownedTransactionWorkspaceCollisionIsNeverDeleted() throws {
        let fixture = try NativeAerialFixture()
        defer { fixture.remove() }
        try FileManager.default.createDirectory(
            at: fixture.paths.backupDirectoryURL, withIntermediateDirectories: true)
        let workspace = fixture.paths.backupDirectoryURL.appendingPathComponent(
            ".transaction", isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: false)
        let foreign = workspace.appendingPathComponent(".owner")
        try Data("partial-or-foreign-marker".utf8).write(to: foreign)

        XCTAssertThrowsError(
            try NativeAerialIntegration(paths: fixture.paths).install(
                fixture.makeAsset(id: UUID(), name: "Unsafe", video: "video", preview: "preview"))
        ) { error in
            guard case NativeAerialIntegrationError.ownershipCollision = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
        XCTAssertEqual(try Data(contentsOf: foreign), Data("partial-or-foreign-marker".utf8))
        XCTAssertEqual(try Data(contentsOf: fixture.paths.manifestURL), fixture.originalManifestData)
    }

    func testUnreceiptedBackupOrTaggedManifestStateNeedsRepair() throws {
        do {
            let fixture = try NativeAerialFixture()
            defer { fixture.remove() }
            let integration = NativeAerialIntegration(paths: fixture.paths)
            XCTAssertEqual(try integration.currentInstallation().state, .notInstalled)
            try FileManager.default.createDirectory(
                at: fixture.paths.backupDirectoryURL, withIntermediateDirectories: true)
            try fixture.originalManifestData.write(to: fixture.manifestBackupURL)
            XCTAssertEqual(try integration.currentInstallation().state, .needsRepair)
        }

        do {
            let fixture = try NativeAerialFixture()
            defer { fixture.remove() }
            var manifest = try fixture.manifest()
            var assets = manifest["assets"] as! [[String: Any]]
            let identifier = UUID().uuidString.uppercased()
            assets.append([
                "id": identifier,
                "source": NativeAerialIntegration.ownerIdentifier,
                "motionpaperInstallationID": UUID().uuidString.uppercased(),
            ])
            manifest["assets"] = assets
            try fixture.writeManifest(manifest)
            let status = try NativeAerialIntegration(paths: fixture.paths).currentInstallation()
            XCTAssertEqual(status.state, .needsRepair)
            XCTAssertEqual(status.assetID, identifier)
        }
    }

    func testSymlinkedDestinationComponentIsRejected() throws {
        let fixture = try NativeAerialFixture()
        defer { fixture.remove() }
        let aerials = fixture.paths.mediaDirectoryURL.deletingLastPathComponent()
        let realVideos = fixture.directory.appendingPathComponent("real-videos", isDirectory: true)
        try FileManager.default.createDirectory(at: realVideos, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: fixture.paths.mediaDirectoryURL,
            withDestinationURL: realVideos
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: aerials.path))
        let asset = try fixture.makeAsset(id: UUID(), name: "Unsafe", video: "video", preview: "preview")

        XCTAssertThrowsError(try NativeAerialIntegration(paths: fixture.paths).install(asset)) { error in
            guard case NativeAerialIntegrationError.unsafePathConfiguration = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
        XCTAssertEqual(try Data(contentsOf: fixture.paths.manifestURL), fixture.originalManifestData)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: realVideos.path), [])
    }

    func testSymlinkedBackupRootIsRejectedWithoutWritingThroughIt() throws {
        let fixture = try NativeAerialFixture()
        defer { fixture.remove() }
        let realBackup = fixture.directory.appendingPathComponent("real-backup", isDirectory: true)
        try FileManager.default.createDirectory(at: realBackup, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: fixture.paths.backupDirectoryURL, withDestinationURL: realBackup)

        XCTAssertThrowsError(
            try NativeAerialIntegration(paths: fixture.paths).install(
                fixture.makeAsset(id: UUID(), name: "Unsafe", video: "video", preview: "preview"))
        ) { error in
            guard case NativeAerialIntegrationError.unsafePathConfiguration = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: realBackup.path), [])
        XCTAssertEqual(try Data(contentsOf: fixture.paths.manifestURL), fixture.originalManifestData)
    }
}

private final class NativeAerialFixture {
    static let foreignAssetID = "00000000-0000-4000-8000-000000000001"
    static let foreignCategoryID = "00000000-0000-4000-8000-000000000002"

    let directory: URL
    let paths: NativeAerialIntegrationPaths
    let originalManifestData: Data
    let originalStoreData: Data
    let encodedOptions = Data("existing-encoded-options".utf8)

    var manifestBackupURL: URL { paths.backupDirectoryURL.appendingPathComponent("entries.original.json") }
    var storeBackupURL: URL { paths.backupDirectoryURL.appendingPathComponent("Index.original.plist") }
    var receiptURL: URL { paths.backupDirectoryURL.appendingPathComponent("ownership.json") }

    init() throws {
        let fileManager = FileManager.default
        let temporaryDirectory = fileManager.temporaryDirectory
        let canonicalTemporaryDirectory =
            temporaryDirectory.path.hasPrefix("/var/")
            ? URL(fileURLWithPath: "/private" + temporaryDirectory.path, isDirectory: true)
            : temporaryDirectory.resolvingSymlinksInPath()
        self.directory =
            canonicalTemporaryDirectory
            .appendingPathComponent("Motionpaper-NativeAerialTests-\(UUID().uuidString)", isDirectory: true)
        let wallpaperRoot = directory.appendingPathComponent("com.apple.wallpaper", isDirectory: true)
        let backupRoot = directory.appendingPathComponent("Motionpaper Backups", isDirectory: true)
        self.paths = NativeAerialIntegrationPaths(
            wallpaperRootURL: wallpaperRoot,
            backupDirectoryURL: backupRoot
        )
        try fileManager.createDirectory(
            at: paths.manifestURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fileManager.createDirectory(
            at: paths.wallpaperStoreURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        let manifest: [String: Any] = [
            "version": 1,
            "futureRoot": ["keep": "yes", "number": 17],
            "categories": [
                [
                    "id": Self.foreignCategoryID,
                    "localizedNameKey": "Foreign",
                    "representativeAssetID": Self.foreignAssetID,
                    "subcategories": [["id": "FOREIGN-SUBCATEGORY", "future": true]],
                    "futureCategoryValue": ["nested": "kept"],
                ]
            ],
            "assets": [
                [
                    "id": Self.foreignAssetID,
                    "shotID": "FOREIGN",
                    "futureAssetValue": ["nested": "kept"],
                ]
            ],
        ]
        self.originalManifestData = try JSONSerialization.data(
            withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
        try originalManifestData.write(to: paths.manifestURL)

        let store: [String: Any] = [
            "AllSpacesAndDisplays": Self.makeIndividualRecord(
                marker: "original-all", encodedOptions: encodedOptions),
            "SystemDefault": Self.makeIndividualRecord(
                marker: "original-default", encodedOptions: encodedOptions),
            "Displays": ["display-1": ["future": "original-display"]],
            "Spaces": ["space-1": ["future": "original-space"]],
            "FutureStore": ["keep": "yes", "number": 23],
        ]
        self.originalStoreData = try PropertyListSerialization.data(
            fromPropertyList: store, format: .binary, options: 0)
        try originalStoreData.write(to: paths.wallpaperStoreURL)
    }

    func remove() {
        try? FileManager.default.removeItem(at: directory)
    }

    func makeAsset(
        id: UUID,
        name: String,
        video: String,
        preview: String,
        sourceFingerprint: String? = nil
    ) throws -> NativeAerialAsset {
        let prepared = directory.appendingPathComponent("Prepared", isDirectory: true)
        try FileManager.default.createDirectory(at: prepared, withIntermediateDirectories: true)
        let token = UUID().uuidString
        let videoURL = prepared.appendingPathComponent("\(token).mov")
        let previewURL = prepared.appendingPathComponent("\(token).png")
        try Data(video.utf8).write(to: videoURL)
        try Data(preview.utf8).write(to: previewURL)
        return NativeAerialAsset(
            identifier: id,
            displayName: name,
            preparedVideoURL: videoURL,
            preparedPreviewURL: previewURL,
            sourceFingerprint: sourceFingerprint
        )
    }

    func manifest() throws -> [String: Any] {
        try json(at: paths.manifestURL)
    }

    func json(at url: URL) throws -> [String: Any] {
        try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    func writeManifest(_ manifest: [String: Any]) throws {
        try writeJSON(manifest, to: paths.manifestURL)
    }

    func writeJSON(_ object: [String: Any], to url: URL) throws {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: url)
    }

    func wallpaperStore() throws -> [String: Any] {
        try plist(from: Data(contentsOf: paths.wallpaperStoreURL))
    }

    func plist(from data: Data) throws -> [String: Any] {
        try XCTUnwrap(
            PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any])
    }

    func writeStore(_ store: [String: Any]) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: store, format: .binary, options: 0)
        try data.write(to: paths.wallpaperStoreURL)
    }

    func individualRecord(marker: String) -> [String: Any] {
        Self.makeIndividualRecord(marker: marker, encodedOptions: encodedOptions)
    }

    private static func makeIndividualRecord(marker: String, encodedOptions: Data) -> [String: Any] {
        let configuration = Data("configuration-\(marker)".utf8)
        let section: [String: Any] = [
            "Content": [
                "Choices": [
                    [
                        "Provider": "com.apple.wallpaper.choice.color",
                        "Files": [Any](),
                        "Configuration": configuration,
                    ]
                ],
                "EncodedOptionValues": encodedOptions,
                "Shuffle": "$null",
            ],
            "LastSet": Date(timeIntervalSince1970: 1_700_000_000),
            "LastUse": Date(timeIntervalSince1970: 1_700_000_001),
        ]
        return ["Type": "individual", "Desktop": section, "Idle": section]
    }

    func dictionary(id: String, in root: [String: Any], key: String) -> [String: Any]? {
        (root[key] as? [[String: Any]])?.first { $0["id"] as? String == id }
    }

    func linkedAssetID(in store: [String: Any], key: String) throws -> String {
        let value = try XCTUnwrap(store[key] as? [String: Any])
        XCTAssertEqual(value["Type"] as? String, "linked")
        let linked = try XCTUnwrap(value["Linked"] as? [String: Any])
        let content = try XCTUnwrap(linked["Content"] as? [String: Any])
        let choices = try XCTUnwrap(content["Choices"] as? [[String: Any]])
        let choice = try XCTUnwrap(choices.first)
        XCTAssertEqual(choice["Provider"] as? String, "com.apple.wallpaper.choice.aerials")
        XCTAssertEqual(choice["Files"] as? [String], [])
        let configuration = try XCTUnwrap(choice["Configuration"] as? Data)
        let decoded = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: configuration, options: [], format: nil)
                as? [String: Any])
        return try XCTUnwrap(decoded["assetID"] as? String)
    }

    func linkedEncodedOptions(in store: [String: Any]) throws -> Data {
        let value = try XCTUnwrap(store["AllSpacesAndDisplays"] as? [String: Any])
        let linked = try XCTUnwrap(value["Linked"] as? [String: Any])
        let content = try XCTUnwrap(linked["Content"] as? [String: Any])
        return try XCTUnwrap(content["EncodedOptionValues"] as? Data)
    }

    func permissions(at url: URL) throws -> NSNumber? {
        try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
    }

    func propertyListsEqual(_ lhs: Any, _ rhs: Any) -> Bool {
        (lhs as AnyObject).isEqual(rhs)
    }
}
