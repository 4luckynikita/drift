import Foundation

public enum ProceduralScene: String, Codable, CaseIterable, Identifiable, Sendable {
    case aurora
    case horizon
    case tide

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .aurora: "Aurora"
        case .horizon: "Afterglow"
        case .tide: "Moon Tide"
        }
    }

    public var subtitle: String {
        switch self {
        case .aurora: "Violet light, slowly folding"
        case .horizon: "A warm horizon after sunset"
        case .tide: "Deep blue currents in moonlight"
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
    case video(VideoReference)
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

    public static let auroraID = UUID(uuidString: "E8DA0AF4-3137-4EF8-83EE-65C8A3A32B01")!
    public static let horizonID = UUID(uuidString: "E8DA0AF4-3137-4EF8-83EE-65C8A3A32B02")!
    public static let tideID = UUID(uuidString: "E8DA0AF4-3137-4EF8-83EE-65C8A3A32B03")!

    public static let builtIns: [WallpaperItem] = [
        WallpaperItem(
            id: auroraID,
            title: ProceduralScene.aurora.name,
            source: .procedural(.aurora),
            dateAdded: .distantPast
        ),
        WallpaperItem(
            id: horizonID,
            title: ProceduralScene.horizon.name,
            source: .procedural(.horizon),
            dateAdded: .distantPast
        ),
        WallpaperItem(
            id: tideID,
            title: ProceduralScene.tide.name,
            source: .procedural(.tide),
            dateAdded: .distantPast
        ),
    ]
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
    public var wallpaperID: UUID
    public var scaleMode: WallpaperScaleMode
    public var focalPoint: NormalizedPoint
    public var fitBackgroundHex: String

    public init(
        wallpaperID: UUID,
        scaleMode: WallpaperScaleMode = .fill,
        focalPoint: NormalizedPoint = .center,
        fitBackgroundHex: String = "090A12"
    ) {
        self.wallpaperID = wallpaperID
        self.scaleMode = scaleMode
        self.focalPoint = focalPoint
        self.fitBackgroundHex = fitBackgroundHex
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
        case .automatic: "Balances fluid motion with power and thermal conditions."
        case .batterySaver: "Caps rendering at 30 fps and rests in Low Power Mode."
        case .maximum: "Uses the display's full refresh rate whenever it is awake."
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

    public init(
        energyProfile: EnergyProfile = .automatic,
        playbackSpeed: Double = 1,
        linkDisplays: Bool = true,
        honorReduceMotion: Bool = true,
        launchAtLogin: Bool = false,
        isPaused: Bool = false
    ) {
        self.energyProfile = energyProfile
        self.playbackSpeed = playbackSpeed
        self.linkDisplays = linkDisplays
        self.honorReduceMotion = honorReduceMotion
        self.launchAtLogin = launchAtLogin
        self.isPaused = isPaused
    }
}

public struct PersistedState: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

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
