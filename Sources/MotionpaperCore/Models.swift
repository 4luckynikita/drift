import Foundation

public enum ProceduralScene: String, Codable, CaseIterable, Identifiable, Sendable {
    case aurora
    case horizon
    case tide
    case obsidian
    case graphite
    case noir
    case moonlight
    case ember
    case blackGlass

    public static let colorCollection: [ProceduralScene] = [.aurora, .horizon, .tide]
    public static let darkCollection: [ProceduralScene] = [
        .obsidian, .graphite, .noir, .moonlight, .ember, .blackGlass,
    ]

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .aurora: "Aurora"
        case .horizon: "Afterglow"
        case .tide: "Moon Tide"
        case .obsidian: "Obsidian"
        case .graphite: "Graphite"
        case .noir: "Noir"
        case .moonlight: "Moonlight"
        case .ember: "Ember"
        case .blackGlass: "Black Glass"
        }
    }

    public var subtitle: String {
        switch self {
        case .aurora: "Violet light, slowly folding"
        case .horizon: "A warm horizon after sunset"
        case .tide: "Deep blue currents in moonlight"
        case .obsidian: "Soft silver drifting through black"
        case .graphite: "Cool slate with a brushed-metal glow"
        case .noir: "High-contrast light in pure monochrome"
        case .moonlight: "Blue-gray light across a midnight sky"
        case .ember: "Banked embers moving under charcoal"
        case .blackGlass: "Ink-black depth with cool reflections"
        }
    }

    /// Stable identity for the immutable library item represented by this scene.
    /// Persisted display assignments store this UUID, so existing values must
    /// never be renumbered even when the built-in catalog grows.
    public var wallpaperID: UUID {
        switch self {
        case .aurora: UUID(uuidString: "E8DA0AF4-3137-4EF8-83EE-65C8A3A32B01")!
        case .horizon: UUID(uuidString: "E8DA0AF4-3137-4EF8-83EE-65C8A3A32B02")!
        case .tide: UUID(uuidString: "E8DA0AF4-3137-4EF8-83EE-65C8A3A32B03")!
        case .obsidian: UUID(uuidString: "E8DA0AF4-3137-4EF8-83EE-65C8A3A32B04")!
        case .graphite: UUID(uuidString: "E8DA0AF4-3137-4EF8-83EE-65C8A3A32B05")!
        case .noir: UUID(uuidString: "E8DA0AF4-3137-4EF8-83EE-65C8A3A32B06")!
        case .moonlight: UUID(uuidString: "E8DA0AF4-3137-4EF8-83EE-65C8A3A32B07")!
        case .ember: UUID(uuidString: "E8DA0AF4-3137-4EF8-83EE-65C8A3A32B08")!
        case .blackGlass: UUID(uuidString: "E8DA0AF4-3137-4EF8-83EE-65C8A3A32B09")!
        }
    }
}

public struct VideoReference: Codable, Equatable, Sendable {
    public var bookmark: Data?
    public var originalPath: String

    public init(bookmark: Data?, originalPath: String) {
        self.bookmark = bookmark
        self.originalPath = originalPath
    }
}

public enum WallpaperSource: Codable, Equatable, Sendable {
    case procedural(ProceduralScene)
    case customGradient(ProceduralGradientDefinition)
    case video(VideoReference)

    public var proceduralDefinition: ProceduralGradientDefinition? {
        switch self {
        case .procedural(let scene):
            scene.definition
        case .customGradient(let definition):
            definition
        case .video:
            nil
        }
    }
}

public struct VideoMetadata: Codable, Equatable, Sendable {
    public var duration: Double
    public var width: Int
    public var height: Int
    public var nominalFrameRate: Double
    public var codec: String
    public var fileSize: Int64

    public init(
        duration: Double,
        width: Int,
        height: Int,
        nominalFrameRate: Double,
        codec: String,
        fileSize: Int64
    ) {
        self.duration = duration
        self.width = width
        self.height = height
        self.nominalFrameRate = nominalFrameRate
        self.codec = codec
        self.fileSize = fileSize
    }
}

public struct WallpaperItem: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var source: WallpaperSource
    public var metadata: VideoMetadata?
    public var dateAdded: Date

    public init(
        id: UUID = UUID(),
        title: String,
        source: WallpaperSource,
        metadata: VideoMetadata? = nil,
        dateAdded: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.source = source
        self.metadata = metadata
        self.dateAdded = dateAdded
    }

    public var isBuiltIn: Bool {
        if case .procedural = source { return true }
        return false
    }

    public static let auroraID = ProceduralScene.aurora.wallpaperID
    public static let horizonID = ProceduralScene.horizon.wallpaperID
    public static let tideID = ProceduralScene.tide.wallpaperID
    public static let obsidianID = ProceduralScene.obsidian.wallpaperID
    public static let graphiteID = ProceduralScene.graphite.wallpaperID
    public static let noirID = ProceduralScene.noir.wallpaperID
    public static let moonlightID = ProceduralScene.moonlight.wallpaperID
    public static let emberID = ProceduralScene.ember.wallpaperID
    public static let blackGlassID = ProceduralScene.blackGlass.wallpaperID

    public static let builtIns: [WallpaperItem] = ProceduralScene.allCases.map { scene in
        WallpaperItem(
            id: scene.wallpaperID,
            title: scene.name,
            source: .procedural(scene),
            dateAdded: .distantPast
        )
    }
}

public enum WallpaperScaleMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case fill
    case fit

    public var id: String { rawValue }
    public var label: String { self == .fill ? "Fill" : "Fit" }
}

public struct NormalizedPoint: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double = 0.5, y: Double = 0.5) {
        self.x = min(max(x, 0), 1)
        self.y = min(max(y, 0), 1)
    }

    public static let center = NormalizedPoint()
}

public struct DisplayAssignment: Codable, Equatable, Sendable {
    public static let zoomRange = 1.0...1.8

    public var wallpaperID: UUID
    public var scaleMode: WallpaperScaleMode
    public var focalPoint: NormalizedPoint
    public var fitBackgroundHex: String
    public var zoom: Double

    public init(
        wallpaperID: UUID,
        scaleMode: WallpaperScaleMode = .fill,
        focalPoint: NormalizedPoint = .center,
        fitBackgroundHex: String = "090A12",
        zoom: Double = 1
    ) {
        self.wallpaperID = wallpaperID
        self.scaleMode = scaleMode
        self.focalPoint = focalPoint
        self.fitBackgroundHex = fitBackgroundHex
        self.zoom = Self.repairedZoom(zoom)
    }

    private enum CodingKeys: String, CodingKey {
        case wallpaperID
        case scaleMode
        case focalPoint
        case fitBackgroundHex
        case zoom
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        wallpaperID = try container.decode(UUID.self, forKey: .wallpaperID)
        scaleMode = try container.decode(WallpaperScaleMode.self, forKey: .scaleMode)
        focalPoint = try container.decode(NormalizedPoint.self, forKey: .focalPoint)
        fitBackgroundHex = try container.decode(String.self, forKey: .fitBackgroundHex)
        zoom = Self.repairedZoom(try container.decodeIfPresent(Double.self, forKey: .zoom) ?? 1)
    }

    private static func repairedZoom(_ value: Double) -> Double {
        guard value.isFinite else { return 1 }
        return min(max(value, zoomRange.lowerBound), zoomRange.upperBound)
    }
}

public enum EnergyProfile: String, Codable, CaseIterable, Identifiable, Sendable {
    case automatic
    case batterySaver
    case maximum

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .automatic: "Automatic"
        case .batterySaver: "Battery Saver"
        case .maximum: "Maximum"
        }
    }

    public var detail: String {
        switch self {
        case .automatic: "Smooth motion that eases off when your Mac is busy or hot."
        case .batterySaver: "Lower frame rate, and pauses in Low Power Mode."
        case .maximum: "Full frame rate, up to your display's refresh rate."
        }
    }
}

public struct AppPreferences: Codable, Equatable, Sendable {
    public var energyProfile: EnergyProfile
    public var playbackSpeed: Double
    public var linkDisplays: Bool
    public var honorReduceMotion: Bool
    public var launchAtLogin: Bool
    public var isPaused: Bool
    /// Keeps the Mac's own wallpaper, which Tahoe shows behind the lock
    /// screen, set to a still of the Motionpaper wallpaper.
    public var matchesSystemWallpaper: Bool

    public init(
        energyProfile: EnergyProfile = .automatic,
        playbackSpeed: Double = 1,
        linkDisplays: Bool = true,
        honorReduceMotion: Bool = true,
        launchAtLogin: Bool = false,
        isPaused: Bool = false,
        matchesSystemWallpaper: Bool = true
    ) {
        self.energyProfile = energyProfile
        self.playbackSpeed = playbackSpeed
        self.linkDisplays = linkDisplays
        self.honorReduceMotion = honorReduceMotion
        self.launchAtLogin = launchAtLogin
        self.isPaused = isPaused
        self.matchesSystemWallpaper = matchesSystemWallpaper
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        energyProfile = try container.decode(EnergyProfile.self, forKey: .energyProfile)
        playbackSpeed = try container.decode(Double.self, forKey: .playbackSpeed)
        linkDisplays = try container.decode(Bool.self, forKey: .linkDisplays)
        honorReduceMotion = try container.decode(Bool.self, forKey: .honorReduceMotion)
        launchAtLogin = try container.decode(Bool.self, forKey: .launchAtLogin)
        isPaused = try container.decode(Bool.self, forKey: .isPaused)
        matchesSystemWallpaper = try container.decodeIfPresent(Bool.self, forKey: .matchesSystemWallpaper) ?? true
    }
}

public struct PersistedState: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 2

    public var schemaVersion: Int
    public var importedWallpapers: [WallpaperItem]
    public var globalAssignment: DisplayAssignment
    public var displayAssignments: [String: DisplayAssignment]
    public var preferences: AppPreferences
    public var didCompleteOnboarding: Bool

    public init(
        schemaVersion: Int = currentSchemaVersion,
        importedWallpapers: [WallpaperItem] = [],
        globalAssignment: DisplayAssignment = DisplayAssignment(wallpaperID: WallpaperItem.auroraID),
        displayAssignments: [String: DisplayAssignment] = [:],
        preferences: AppPreferences = AppPreferences(),
        didCompleteOnboarding: Bool = false
    ) {
        self.schemaVersion = schemaVersion
        self.importedWallpapers = importedWallpapers
        self.globalAssignment = globalAssignment
        self.displayAssignments = displayAssignments
        self.preferences = preferences
        self.didCompleteOnboarding = didCompleteOnboarding
    }

    public var allWallpapers: [WallpaperItem] {
        WallpaperItem.builtIns + importedWallpapers
    }

    public func wallpaper(id: UUID) -> WallpaperItem? {
        allWallpapers.first { $0.id == id }
    }

    /// Repairs user-editable or older JSON without discarding the whole library.
    /// Codable initializers do not re-run value-clamping initializers, so this is
    /// also the trust boundary for persisted numeric and referential values.
    public func repaired() -> PersistedState {
        var result = self
        let usedLegacyLinkedDisplaySemantics =
            schemaVersion < 2 && preferences.linkDisplays
        result.schemaVersion = Self.currentSchemaVersion

        var seen = Set(WallpaperItem.builtIns.map(\.id))
        result.importedWallpapers = importedWallpapers.compactMap { item in
            guard !seen.contains(item.id) else { return nil }
            var repaired = item
            switch item.source {
            case .video:
                repaired.metadata = item.metadata?.repaired()
            case .customGradient(let definition):
                repaired.source = .customGradient(definition.repaired())
                repaired.metadata = nil
            case .procedural:
                // Built-in scenes are supplied by this binary under stable IDs.
                // Persisted procedural entries would otherwise impersonate them.
                return nil
            }
            seen.insert(item.id)
            return repaired
        }

        let validIDs = Set(result.allWallpapers.map(\.id))
        if !validIDs.contains(result.globalAssignment.wallpaperID) {
            result.globalAssignment.wallpaperID = WallpaperItem.auroraID
        }
        result.globalAssignment = result.globalAssignment.repaired()
        result.displayAssignments = result.displayAssignments.mapValues { assignment in
            var repaired = assignment.repaired()
            if !validIDs.contains(repaired.wallpaperID) {
                repaired.wallpaperID = result.globalAssignment.wallpaperID
            }
            // Before schema 2, linked displays used every property from the global
            // assignment. Copy that visible framing into each known display so the
            // upgrade to independently adjustable framing cannot resurrect stale
            // per-display crop settings.
            if usedLegacyLinkedDisplaySemantics {
                repaired.scaleMode = result.globalAssignment.scaleMode
                repaired.focalPoint = result.globalAssignment.focalPoint
                repaired.fitBackgroundHex = result.globalAssignment.fitBackgroundHex
                repaired.zoom = result.globalAssignment.zoom
            }
            return repaired
        }
        result.preferences.playbackSpeed = min(max(result.preferences.playbackSpeed, 0.5), 2)
        return result
    }
}

private extension VideoMetadata {
    func repaired() -> VideoMetadata {
        var result = self
        let maximumReasonableDuration = 315_576_000.0  // Ten years.
        result.duration =
            duration.isFinite && (0...maximumReasonableDuration).contains(duration) ? duration : 0
        result.width = min(max(width, 0), 1_000_000)
        result.height = min(max(height, 0), 1_000_000)
        result.nominalFrameRate =
            nominalFrameRate.isFinite && (0...1_000).contains(nominalFrameRate) ? nominalFrameRate : 0
        result.fileSize = max(fileSize, 0)
        let trimmedCodec = codec.trimmingCharacters(in: .whitespacesAndNewlines)
        result.codec = trimmedCodec.isEmpty ? "Unknown" : String(trimmedCodec.prefix(64))
        return result
    }
}

private extension DisplayAssignment {
    func repaired() -> DisplayAssignment {
        var result = self
        result.focalPoint = NormalizedPoint(x: focalPoint.x, y: focalPoint.y)
        let candidate = fitBackgroundHex.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let isHex =
            candidate.count == 6
            && candidate.unicodeScalars.allSatisfy {
                CharacterSet(charactersIn: "0123456789ABCDEF").contains($0)
            }
        result.fitBackgroundHex = isHex ? candidate : "090A12"
        result.zoom = min(
            max(zoom.isFinite ? zoom : 1, DisplayAssignment.zoomRange.lowerBound),
            DisplayAssignment.zoomRange.upperBound
        )
        return result
    }
}

public enum PlaybackStatus: Equatable, Sendable {
    case stopped
    case preparing
    case playing
    case paused
    case resting(String)
    case failed(String)

    public var label: String {
        switch self {
        case .stopped: "Not applied"
        case .preparing: "Preparing"
        case .playing: "Playing"
        case .paused: "Paused"
        case .resting(let reason): reason
        case .failed: "Needs attention"
        }
    }
}
