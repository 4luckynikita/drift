import AVFoundation
import AppKit
import Foundation
import MotionpaperCore

@MainActor
final class ThumbnailService {
    static let shared = ThumbnailService()
    private let memory = NSCache<NSUUID, NSImage>()
    private var inFlight: [UUID: InFlightThumbnail] = [:]

    private init() {
        // A decoded 720x480 thumbnail is roughly 1.3 MiB. Keep the library
        // responsive without allowing a large collection to grow forever.
        memory.countLimit = 96
        memory.totalCostLimit = 192 * 1_024 * 1_024
    }

    func image(for item: WallpaperItem) async -> NSImage? {
        let cacheKey = item.id as NSUUID
        if let cached = memory.object(forKey: cacheKey) { return cached }
        if let existing = inFlight[item.id] {
            let generated = await existing.task.value
            return memory.object(forKey: cacheKey) ?? generated?.image
        }
        guard case .video(let reference) = item.source else { return nil }

        let token = UUID()
        let task = Task { @MainActor in
            await Self.generate(reference: reference)
        }
        inFlight[item.id] = InFlightThumbnail(token: token, task: task)
        let generated = await task.value

        // `evict` may have canceled this request because the item was removed
        // or relocated while generation was suspended.
        guard inFlight[item.id]?.token == token else {
            return memory.object(forKey: cacheKey)
        }
        inFlight[item.id] = nil
        guard let generated else { return nil }
        memory.setObject(generated.image, forKey: cacheKey, cost: generated.cost)
        return generated.image
    }

    func evict(_ id: UUID) {
        memory.removeObject(forKey: id as NSUUID)
        inFlight.removeValue(forKey: id)?.task.cancel()
    }

    private static func generate(reference: VideoReference) async -> GeneratedThumbnail? {
        let access = BookmarkAccess.resolve(reference)
        defer { withExtendedLifetime(access) {} }
        let asset = AVURLAsset(url: access.url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 720, height: 480)
        do {
            let result = try await generator.image(at: CMTime(seconds: 0.25, preferredTimescale: 600))
            guard !Task.isCancelled else { return nil }
            let image = NSImage(cgImage: result.image, size: .zero)
            let cost = result.image.bytesPerRow * result.image.height
            return GeneratedThumbnail(image: image, cost: cost)
        } catch is CancellationError {
            return nil
        } catch {
            DiagnosticsLog.shared.record("warning", "Thumbnail generation failed")
            return nil
        }
    }
}

private struct InFlightThumbnail {
    let token: UUID
    let task: Task<GeneratedThumbnail?, Never>
}

private struct GeneratedThumbnail {
    let image: NSImage
    let cost: Int
}
