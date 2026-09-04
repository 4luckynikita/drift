import AVFoundation
import AppKit
import Foundation
import MotionpaperCore

@MainActor
final class ThumbnailService {
    static let shared = ThumbnailService()
    private var memory: [UUID: NSImage] = [:]

    func image(for item: WallpaperItem) async -> NSImage? {
        if let cached = memory[item.id] { return cached }
        guard case .video(let reference) = item.source else { return nil }
        let access = BookmarkAccess.resolve(reference)
        defer { withExtendedLifetime(access) {} }
        let url = access.url
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 720, height: 480)
        do {
            let result = try await generator.image(at: CMTime(seconds: 0.25, preferredTimescale: 600))
            let image = NSImage(cgImage: result.image, size: .zero)
            memory[item.id] = image
            return image
        } catch {
            DiagnosticsLog.shared.record("warning", "Thumbnail generation failed")
            return nil
        }
    }

    func evict(_ id: UUID) {
        memory[id] = nil
    }
}
