import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation
import MotionpaperCore
import QuartzCore

final class SharedVideoSource: @unchecked Sendable {
    let url: URL
    let displaySize: CGSize
    let preferredTransform: CGAffineTransform
    let duration: CMTime
    let nominalFrameRate: Double
    var onFailure: ((String) -> Void)?

    private let player: AVPlayer
    private let output: AVPlayerItemVideoOutput
    // Keep the security-scoped access alive for as long as AVFoundation may read
    // the file. This is harmless for the current non-sandboxed distribution and
    // makes the source lifetime correct if sandboxing is added later.
    private let fileAccess: ResolvedFile
    private let lock = NSLock()
    private var cachedPixelBuffer: CVPixelBuffer?
    private var endObserver: NSObjectProtocol?
    private var failureObserver: NSObjectProtocol?
    private var wantsPlayback = false
    private var playbackRate: Float = 1

    private init(
        url: URL,
        displaySize: CGSize,
        preferredTransform: CGAffineTransform,
        duration: CMTime,
        nominalFrameRate: Double,
        player: AVPlayer,
        output: AVPlayerItemVideoOutput,
        fileAccess: ResolvedFile
    ) {
        self.url = url
        self.displaySize = displaySize
        self.preferredTransform = preferredTransform
        self.duration = duration
        self.nominalFrameRate = nominalFrameRate
        self.player = player
        self.output = output
        self.fileAccess = fileAccess

        player.isMuted = true
        player.volume = 0
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.actionAtItemEnd = .none

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: player.currentItem,
            queue: .main
        ) { [weak self] _ in
            self?.restartAtBeginning()
        }
        failureObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: player.currentItem,
            queue: .main
        ) { [weak self] note in
            let reason =
                (note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?.localizedDescription
                ?? "Unknown decoder error"
            DiagnosticsLog.shared.record("error", "Video playback failed")
            self?.onFailure?(reason)
        }
    }

    deinit {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        if let failureObserver { NotificationCenter.default.removeObserver(failureObserver) }
        player.pause()
    }

    @MainActor
    static func prepare(fileAccess: ResolvedFile) async throws -> SharedVideoSource {
        let url = fileAccess.url
        let inspected = try await VideoInspector.inspect(url)
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let sourceTracks = try await asset.loadTracks(withMediaType: .video)
        guard let sourceTrack = sourceTracks.first else { throw VideoInspectionError.noVideoTrack }
        let (trackRange, transform) = try await sourceTrack.load(.timeRange, .preferredTransform)
        let duration = trackRange.duration
        guard duration.isNumeric, duration.seconds > 0 else { throw VideoInspectionError.emptyVideo }

        // Deliberately construct a video-only asset. Muting an AVPlayer is not enough:
        // retaining an audio track can still register a media session with Control Center.
        let composition = AVMutableComposition()
        guard
            let videoTrack = composition.addMutableTrack(
                withMediaType: .video,
                preferredTrackID: kCMPersistentTrackID_Invalid
            )
        else {
            throw VideoInspectionError.notPlayable
        }
        try videoTrack.insertTimeRange(trackRange, of: sourceTrack, at: .zero)
        videoTrack.preferredTransform = transform

        let item = AVPlayerItem(asset: composition)
        item.preferredForwardBufferDuration = min(6, max(0, duration.seconds))
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ])
        output.suppressesPlayerRendering = true
        item.add(output)

        let player = AVPlayer(playerItem: item)
        player.allowsExternalPlayback = false
        player.automaticallyWaitsToMinimizeStalling = true
        let source = SharedVideoSource(
            url: url,
            displaySize: CGSize(width: inspected.metadata.width, height: inspected.metadata.height),
            preferredTransform: transform,
            duration: duration,
            nominalFrameRate: inspected.metadata.nominalFrameRate,
            player: player,
            output: output,
            fileAccess: fileAccess
        )
        try await source.prime()
        return source
    }

    func setPlayback(active: Bool, rate: Double) {
        wantsPlayback = active
        playbackRate = Float(rate)
        if active {
            if player.currentTime() >= duration {
                player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
            }
            player.playImmediately(atRate: playbackRate)
        } else {
            player.pause()
        }
    }

    func currentPixelBuffer(hostTime: CFTimeInterval = CACurrentMediaTime()) -> CVPixelBuffer? {
        lock.lock()
        defer { lock.unlock() }
        let itemTime = output.itemTime(forHostTime: hostTime)
        if output.hasNewPixelBuffer(forItemTime: itemTime),
            let buffer = output.copyPixelBuffer(forItemTime: itemTime, itemTimeForDisplay: nil)
        {
            cachedPixelBuffer = buffer
        }
        return cachedPixelBuffer
    }

    private func restartAtBeginning() {
        player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            guard let self, finished, self.wantsPlayback else { return }
            self.player.playImmediately(atRate: self.playbackRate)
        }
    }

    @MainActor
    private func prime() async throws {
        player.playImmediately(atRate: 1)
        defer { player.pause() }

        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline {
            if currentPixelBuffer() != nil { return }
            if player.currentItem?.status == .failed {
                throw player.currentItem?.error ?? VideoInspectionError.notPlayable
            }
            try await Task.sleep(nanoseconds: 16_000_000)
        }
        throw player.currentItem?.error ?? VideoInspectionError.notPlayable
    }
}
