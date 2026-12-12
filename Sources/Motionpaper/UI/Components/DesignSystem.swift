import AppKit
import MotionpaperCore
import QuartzCore
import SwiftUI

enum MotionpaperStyle {
    static let accent = Color(red: 0.53, green: 0.35, blue: 1.0)
    static let panel = Color.white.opacity(0.065)
    static let border = Color.white.opacity(0.11)
}

struct MotionBackground: View {
    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            LinearGradient(
                colors: [
                    Color(red: 0.08, green: 0.06, blue: 0.17).opacity(0.58),
                    Color.clear,
                    Color(red: 0.05, green: 0.12, blue: 0.18).opacity(0.30),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        .ignoresSafeArea()
    }
}

struct GlassPanel<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(MotionpaperStyle.border, lineWidth: 1)
            }
    }
}

/// Embeds the same Metal/Core Image renderer used by desktop wallpaper windows.
/// This keeps cards, inspectors, and the gradient editor pixel-identical to the
/// saved wallpaper instead of maintaining a second SwiftUI approximation.
struct GradientArtwork: NSViewRepresentable {
    let definition: ProceduralGradientDefinition
    var isPaused = false
    var honorReduceMotion = true
    var playbackRate = 1.0
    var scaleMode: WallpaperScaleMode = .fill
    var focalPoint: NormalizedPoint = .center
    var zoom = 1.0
    var fitBackgroundHex = "090A12"

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    final class Coordinator {
        var definition: ProceduralGradientDefinition?
        var isActive: Bool?
        var playbackRate: Double?
        var scaleMode: WallpaperScaleMode?
        var focalPoint: NormalizedPoint?
        var zoom: Double?
        var fitBackgroundHex: String?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WallpaperRenderView {
        WallpaperRenderView(frame: .zero, maximumFramesPerSecond: 45)
    }

    func updateNSView(_ view: WallpaperRenderView, context: Context) {
        let repaired = definition.repaired()
        let isActive = !isPaused && !(honorReduceMotion && reduceMotion)
        view.performConfigurationUpdates {
            if context.coordinator.definition != repaired {
                view.renderSource = .procedural(repaired)
                context.coordinator.definition = repaired
            }
            if context.coordinator.scaleMode != scaleMode {
                view.scaleMode = scaleMode
                context.coordinator.scaleMode = scaleMode
            }
            if context.coordinator.focalPoint != focalPoint {
                view.focalPoint = focalPoint
                context.coordinator.focalPoint = focalPoint
            }
            if context.coordinator.zoom != zoom {
                view.zoom = zoom
                context.coordinator.zoom = zoom
            }
            if context.coordinator.fitBackgroundHex != fitBackgroundHex {
                view.fitBackgroundHex = fitBackgroundHex
                context.coordinator.fitBackgroundHex = fitBackgroundHex
            }
        }
        if context.coordinator.isActive != isActive
            || context.coordinator.playbackRate != playbackRate
        {
            view.setAnimation(
                active: isActive,
                frameRateLimit: 45,
                playbackRate: playbackRate,
                hostTime: CACurrentMediaTime()
            )
            context.coordinator.isActive = isActive
            context.coordinator.playbackRate = playbackRate
        }
    }

    static func dismantleNSView(_ view: WallpaperRenderView, coordinator: Coordinator) {
        view.setAnimation(
            active: false,
            frameRateLimit: 1,
            playbackRate: coordinator.playbackRate ?? 1,
            hostTime: CACurrentMediaTime()
        )
    }
}

/// Applies the production crop plan to a video's decoded poster frame. The
/// preview remains still, but its fit/fill, focal point, zoom, and letterbox
/// color match what the live pixel-buffer renderer will do on that display.
private struct VideoThumbnailArtwork: NSViewRepresentable {
    let image: NSImage
    let scaleMode: WallpaperScaleMode
    let focalPoint: NormalizedPoint
    let zoom: Double
    let fitBackgroundHex: String

    func makeNSView(context: Context) -> VideoThumbnailRenderView {
        VideoThumbnailRenderView()
    }

    func updateNSView(_ view: VideoThumbnailRenderView, context: Context) {
        view.image = image
        view.scaleMode = scaleMode
        view.focalPoint = focalPoint
        view.zoom = zoom
        view.fitBackgroundHex = fitBackgroundHex
        view.needsDisplay = true
    }
}

private final class VideoThumbnailRenderView: NSView {
    var image: NSImage?
    var scaleMode: WallpaperScaleMode = .fill
    var focalPoint: NormalizedPoint = .center
    var zoom = 1.0
    var fitBackgroundHex = "090A12"

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(motionpaperHex: fitBackgroundHex).setFill()
        bounds.fill()
        guard let image, image.size.width > 0, image.size.height > 0 else { return }

        let plan = AspectGeometry.plan(
            sourceSize: image.size,
            viewportSize: bounds.size,
            mode: scaleMode,
            focalPoint: focalPoint,
            zoom: zoom
        )
        guard plan.sourceRect.width > 0, plan.sourceRect.height > 0,
            plan.destinationRect.width > 0, plan.destinationRect.height > 0
        else { return }

        NSGraphicsContext.current?.imageInterpolation = .high
        // NSImage's source rectangle remains bottom-left based even when the
        // destination view is flipped, matching the Core Image runtime plan.
        image.draw(
            in: plan.destinationRect,
            from: plan.sourceRect,
            operation: .sourceOver,
            fraction: 1,
            respectFlipped: true,
            hints: nil
        )
    }
}

struct WallpaperArtwork: View {
    let item: WallpaperItem
    var isPaused = false
    var honorReduceMotion = true
    var scaleMode: WallpaperScaleMode = .fill
    var focalPoint: NormalizedPoint = .center
    var zoom = 1.0
    var fitBackgroundHex = "090A12"
    @State private var thumbnail: NSImage?
    @State private var thumbnailLoadCompleted = false

    var body: some View {
        ZStack {
            switch item.source {
            case .procedural(let scene):
                GradientArtwork(
                    definition: scene.definition,
                    isPaused: isPaused,
                    honorReduceMotion: honorReduceMotion,
                    scaleMode: scaleMode,
                    focalPoint: focalPoint,
                    zoom: zoom,
                    fitBackgroundHex: fitBackgroundHex
                )
                .accessibilityLabel("\(scene.name) animated wallpaper preview")
            case .customGradient(let definition):
                GradientArtwork(
                    definition: definition,
                    isPaused: isPaused,
                    honorReduceMotion: honorReduceMotion,
                    scaleMode: scaleMode,
                    focalPoint: focalPoint,
                    zoom: zoom,
                    fitBackgroundHex: fitBackgroundHex
                )
                .accessibilityLabel("\(item.title) animated wallpaper preview")
            case .video:
                if let thumbnail {
                    VideoThumbnailArtwork(
                        image: thumbnail,
                        scaleMode: scaleMode,
                        focalPoint: focalPoint,
                        zoom: zoom,
                        fitBackgroundHex: fitBackgroundHex
                    )
                } else {
                    GradientArtwork(
                        definition: ProceduralScene.aurora.definition,
                        isPaused: true,
                        honorReduceMotion: honorReduceMotion,
                        scaleMode: scaleMode,
                        focalPoint: focalPoint,
                        zoom: zoom,
                        fitBackgroundHex: fitBackgroundHex
                    )
                    .overlay {
                        if thumbnailLoadCompleted {
                            Image(systemName: "video.slash.fill")
                                .font(.title2)
                                .foregroundStyle(.white.opacity(0.72))
                                .accessibilityLabel("Video preview unavailable")
                        } else {
                            ProgressView()
                                .controlSize(.small)
                                .accessibilityLabel("Loading video preview")
                        }
                    }
                }
            }
        }
        .clipped()
        .task(id: item.source) {
            if case .video = item.source {
                thumbnail = nil
                thumbnailLoadCompleted = false
                let loadedThumbnail = await ThumbnailService.shared.image(for: item)
                guard !Task.isCancelled else { return }
                thumbnail = loadedThumbnail
                thumbnailLoadCompleted = true
            } else {
                thumbnail = nil
                thumbnailLoadCompleted = false
            }
        }
    }
}

private extension NSColor {
    convenience init(motionpaperHex hex: String) {
        let candidate = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = candidate.count == 6 ? UInt64(candidate, radix: 16) ?? 0x090A12 : 0x090A12
        self.init(
            srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: 1
        )
    }
}

struct StatusPill: View {
    let status: PlaybackStatus

    private var color: Color {
        switch status {
        case .playing: .green
        case .preparing: .blue
        case .failed: .red
        case .resting: .orange
        case .paused, .stopped: .secondary
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(status.label)
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(.thinMaterial, in: Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Wallpaper status: \(status.label)")
    }
}

/// A titled settings-style page: the page header above a grouped form.
struct FormPage<Content: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: title, subtitle: subtitle)
                .padding(.horizontal, 28)
                .padding(.top, 24)
            Form { content }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 8)
        }
        .frame(maxWidth: 720, maxHeight: .infinity, alignment: .topLeading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SectionHeader: View {
    let title: String
    var subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 28, weight: .bold, design: .rounded))
            if let subtitle {
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct FeatureLabel: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(MotionpaperStyle.accent)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

extension VideoMetadata {
    var compactDescription: String {
        let dimensions = "\(width)×\(height)"
        let fps = nominalFrameRate > 0 ? " · \(String(format: "%.0f", nominalFrameRate)) fps" : ""
        return "\(dimensions)\(fps) · \(codec) · \(duration.motionpaperDuration)"
    }
}

private extension Double {
    var motionpaperDuration: String {
        guard isFinite, self >= 0, self <= 315_576_000 else { return "Unknown duration" }
        let total = Int(rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// The full-color app icon. The system's icon image follows the user's icon
/// tint setting, so this loads the bundled artwork instead.
struct AppLogo: View {
    let size: CGFloat

    private static let image: NSImage =
        Bundle.main.url(forResource: "AppIcon", withExtension: "png").flatMap(NSImage.init(contentsOf:))
        ?? NSApplication.shared.applicationIconImage

    var body: some View {
        Image(nsImage: Self.image)
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
