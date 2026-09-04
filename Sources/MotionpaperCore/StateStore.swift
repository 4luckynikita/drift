import Foundation

public final class StateStore {
    public enum StoreError: LocalizedError {
        case unsupportedSchema(Int)

        public var errorDescription: String? {
            switch self {
            case .unsupportedSchema(let version):
                "This state file was created by a newer Motionpaper version (schema \(version))."
            }
        }
    }

    public let directoryURL: URL
    public let stateURL: URL
    private let fileManager: FileManager
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(directoryURL: URL? = nil, fileManager: FileManager = .default) {
        self.fileManager = fileManager
        let base =
            directoryURL
            ?? fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Motionpaper", isDirectory: true)
        self.directoryURL = base
        self.stateURL = base.appendingPathComponent("state.json")
        self.encoder = JSONEncoder()
        self.encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        self.encoder.dateEncodingStrategy = .iso8601
        self.decoder = JSONDecoder()
        self.decoder.dateDecodingStrategy = .iso8601
    }

    public func load() throws -> PersistedState {
        guard fileManager.fileExists(atPath: stateURL.path) else { return PersistedState() }

        do {
            let data = try Data(contentsOf: stateURL)
            // Read the version before decoding the full shape. A future schema may
            // introduce enum cases or required fields this binary cannot decode;
            // it is newer, not corrupt, and must remain untouched on disk.
            let envelope = try decoder.decode(SchemaEnvelope.self, from: data)
            guard envelope.schemaVersion <= PersistedState.currentSchemaVersion else {
                throw StoreError.unsupportedSchema(envelope.schemaVersion)
            }
            let state = try decoder.decode(PersistedState.self, from: data)
            return state.repaired()
        } catch let error as StoreError {
            throw error
        } catch {
            try preserveCorruptState()
            throw error
        }
    }

    public func save(_ state: PersistedState) throws {
        try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let data = try encoder.encode(state)
        try data.write(to: stateURL, options: [.atomic, .completeFileProtectionUnlessOpen])
    }

    public func diagnosticsDirectory() throws -> URL {
        let url = directoryURL.appendingPathComponent("Diagnostics", isDirectory: true)
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func preserveCorruptState() throws {
        guard fileManager.fileExists(atPath: stateURL.path) else { return }
        let formatter = ISO8601DateFormatter()
        let stamp = formatter.string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let backup = directoryURL.appendingPathComponent(
            "state.corrupt.\(stamp).\(UUID().uuidString).json")
        try fileManager.moveItem(at: stateURL, to: backup)
    }
}

private struct SchemaEnvelope: Decodable {
    let schemaVersion: Int
}

public enum BookmarkAccess {
    public static func makeBookmark(for url: URL) -> Data? {
        do {
            return try url.bookmarkData(
                options: [.withSecurityScope],
                includingResourceValuesForKeys: [.fileResourceIdentifierKey, .contentModificationDateKey],
                relativeTo: nil
            )
        } catch {
            return try? url.bookmarkData(
                options: [.minimalBookmark],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
        }
    }

    public static func resolve(_ reference: VideoReference) -> ResolvedFile {
        if let bookmark = reference.bookmark {
            var stale = false
            if let url = try? URL(
                resolvingBookmarkData: bookmark,
                options: [.withSecurityScope, .withoutUI],
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            ) {
                return ResolvedFile(url: url, isStale: stale)
            }
        }
        return ResolvedFile(url: URL(fileURLWithPath: reference.originalPath), isStale: false)
    }
}

public final class ResolvedFile {
    public let url: URL
    public let isStale: Bool
    private let didStartAccessing: Bool

    public init(url: URL, isStale: Bool) {
        self.url = url
        self.isStale = isStale
        self.didStartAccessing = url.startAccessingSecurityScopedResource()
    }

    deinit {
        if didStartAccessing {
            url.stopAccessingSecurityScopedResource()
        }
    }
}
