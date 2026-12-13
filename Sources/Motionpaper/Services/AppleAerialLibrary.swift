import Foundation
import MotionpaperCore

/// One of Apple's Aerial wallpapers that macOS has already downloaded.
struct AppleAerial: Identifiable, Hashable {
    let id: String
    let title: String
    let videoURL: URL
}

/// Lists the Aerial videos macOS has downloaded and copies one into Motionpaper's own folder.
/// The copy matters: macOS deletes these videos whenever it refreshes its Aerial catalog.
enum AppleAerialLibrary {
    static let copiesDirectory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Motionpaper/Videos", isDirectory: true)

    private static let aerialsDirectory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/com.apple.wallpaper/aerials", isDirectory: true)

    static func downloaded() -> [AppleAerial] {
        let manifestURL = aerialsDirectory.appendingPathComponent("manifest/entries.json")
        guard let data = try? Data(contentsOf: manifestURL),
            let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let assets = manifest["assets"] as? [[String: Any]]
        else { return [] }
        return assets.compactMap { asset in
            guard let id = asset["id"] as? String, UUID(uuidString: id) != nil,
                asset["source"] as? String != NativeAerialIntegration.ownerIdentifier,
                let title = asset["accessibilityLabel"] as? String, !title.isEmpty
            else { return nil }
            let videoURL = aerialsDirectory.appendingPathComponent("videos/\(id).mov")
            guard FileManager.default.fileExists(atPath: videoURL.path) else { return nil }
            return AppleAerial(id: id, title: title, videoURL: videoURL)
        }
        .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// Copies the aerial to `Videos/<asset ID>/<title>.mov`, reusing an existing copy. Apple reuses
    /// titles across assets, so the ID keeps them apart while the filename gives the library its name.
    static func copy(_ aerial: AppleAerial) async throws -> URL {
        let safeTitle = aerial.title.replacingOccurrences(of: "/", with: "-")
        let folder = copiesDirectory.appendingPathComponent(aerial.id, isDirectory: true)
        let destination = folder.appendingPathComponent("\(safeTitle).mov")
        try await Task.detached(priority: .userInitiated) {
            let fileManager = FileManager.default
            guard !fileManager.fileExists(atPath: destination.path) else { return }
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            let partial = folder.appendingPathComponent(".\(UUID().uuidString).partial")
            defer { try? fileManager.removeItem(at: partial) }
            try fileManager.copyItem(at: aerial.videoURL, to: partial)
            try fileManager.moveItem(at: partial, to: destination)
        }.value
        return destination
    }

    static func isCopy(_ url: URL) -> Bool {
        url.standardizedFileURL.deletingLastPathComponent().deletingLastPathComponent().path
            == copiesDirectory.standardizedFileURL.path
    }

    /// Deletes a copy, and its per-asset folder once that is empty.
    static func removeCopy(at url: URL) {
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: url)
        let folder = url.standardizedFileURL.deletingLastPathComponent()
        if (try? fileManager.contentsOfDirectory(atPath: folder.path))?.isEmpty == true {
            try? fileManager.removeItem(at: folder)
        }
    }
}
