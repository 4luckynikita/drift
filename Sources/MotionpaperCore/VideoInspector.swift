import AVFoundation
import CoreMedia
import Foundation

public struct InspectedVideo: Sendable {
    public let url: URL
    public let metadata: VideoMetadata
    public let preferredTransform: CGAffineTransform

    public init(url: URL, metadata: VideoMetadata, preferredTransform: CGAffineTransform) {
        self.url = url
        self.metadata = metadata
        self.preferredTransform = preferredTransform
    }
}

public enum VideoInspectionError: LocalizedError, Equatable {
    case missing
    case unreadable
    case notPlayable
    case protectedContent
    case noVideoTrack
    case emptyVideo

    public var errorDescription: String? {
        switch self {
        case .missing: "The file could not be found. Reconnect its drive or locate it again."
        case .unreadable: "Motionpaper cannot read this file. Check its permissions or download it from iCloud first."
        case .notPlayable: "This movie cannot be decoded by macOS. Try an H.264 or HEVC MP4, MOV, or M4V file."
        case .protectedContent: "Protected movies cannot be used as wallpapers."
        case .noVideoTrack: "This file contains no video track."
        case .emptyVideo: "This movie has no playable duration."
        }
    }
}

public enum VideoInspector {
    public static func inspect(_ url: URL) async throws -> InspectedVideo {
        let values = try? url.resourceValues(forKeys: [
            .isReadableKey, .fileSizeKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey,
        ])
        guard FileManager.default.fileExists(atPath: url.path) else { throw VideoInspectionError.missing }
        guard values?.isReadable != false else { throw VideoInspectionError.unreadable }

        let asset = AVURLAsset(
            url: url,
            options: [AVURLAssetPreferPreciseDurationAndTimingKey: true]
        )
        let (isPlayable, protectedContent, duration) = try await asset.load(
            .isPlayable, .hasProtectedContent, .duration)
        guard isPlayable else { throw VideoInspectionError.notPlayable }
        guard !protectedContent else { throw VideoInspectionError.protectedContent }
        guard duration.isNumeric, duration.seconds > 0 else { throw VideoInspectionError.emptyVideo }

        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard let track = tracks.first else { throw VideoInspectionError.noVideoTrack }
        let (size, transform, frameRate, descriptions) = try await track.load(
            .naturalSize,
            .preferredTransform,
            .nominalFrameRate,
            .formatDescriptions
        )
        let transformed = CGRect(origin: .zero, size: size).applying(transform)
        let codec = descriptions.first.map { fourCC(CMFormatDescriptionGetMediaSubType($0)) } ?? "Unknown"
        let metadata = VideoMetadata(
            duration: duration.seconds,
            width: Int(abs(transformed.width).rounded()),
            height: Int(abs(transformed.height).rounded()),
            nominalFrameRate: Double(frameRate),
            codec: codec,
            fileSize: Int64(values?.fileSize ?? 0)
        )
        return InspectedVideo(url: url, metadata: metadata, preferredTransform: transform)
    }

    private static func fourCC(_ value: FourCharCode) -> String {
        let bytes: [UInt8] = [
            UInt8((value >> 24) & 0xff), UInt8((value >> 16) & 0xff),
            UInt8((value >> 8) & 0xff), UInt8(value & 0xff),
        ]
        let readable = bytes.map { (32...126).contains($0) ? Character(UnicodeScalar($0)) : "?" }
        return String(readable)
    }
}
