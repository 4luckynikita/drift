import AppKit
import MotionpaperCore
import SwiftUI

enum MotionpaperStyle {
    static let accent = Color(red: 0.53, green: 0.35, blue: 1.0)
    static let coral = Color(red: 1.0, green: 0.38, blue: 0.45)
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

struct SceneArtwork: View {
    let scene: ProceduralScene
    var isPaused = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if isPaused || reduceMotion {
                canvas(time: 0)
            } else {
                TimelineView(.animation(minimumInterval: 1 / 45)) { timeline in
                    canvas(time: timeline.date.timeIntervalSinceReferenceDate)
                }
            }
        }
        .overlay {
            LinearGradient(colors: [.clear, .black.opacity(0.16)], startPoint: .top, endPoint: .bottom)
        }
        .accessibilityLabel("\(scene.name) animated wallpaper preview")
    }

    private func canvas(time: Double) -> some View {
        Canvas(opaque: true, colorMode: .extendedLinear, rendersAsynchronously: true) { context, size in
            SceneArtworkRenderer.draw(
                in: &context,
                size: size,
                time: time,
                palette: scene.swiftUIPalette
            )
        }
    }
}

private struct ScenePalette {
    let background: Color
    let glows: [Color]
}

private enum SceneArtworkRenderer {
    static func draw(
        in context: inout GraphicsContext,
        size: CGSize,
        time: Double,
        palette: ScenePalette
    ) {
        let bounds = Path(CGRect(origin: .zero, size: size))
        drawBackground(in: &context, bounds: bounds, size: size, color: palette.background)

        for (index, color) in palette.glows.enumerated() {
            drawGlow(
                in: &context,
                bounds: bounds,
                size: size,
                time: time,
                index: index,
                color: color
            )
        }
    }

    private static func drawBackground(
        in context: inout GraphicsContext,
        bounds: Path,
        size: CGSize,
        color: Color
    ) {
        let gradient = Gradient(colors: [color, color.opacity(0.86), .black])
        let endPoint = CGPoint(x: size.width, y: size.height)
        context.fill(
            bounds,
            with: .linearGradient(gradient, startPoint: .zero, endPoint: endPoint)
        )
    }

    private static func drawGlow(
        in context: inout GraphicsContext,
        bounds: Path,
        size: CGSize,
        time: Double,
        index: Int,
        color: Color
    ) {
        let offset = Double(index)
        let phase = time * (0.08 + offset * 0.013) + offset * 2.2
        let center = CGPoint(
            x: size.width * (0.5 + 0.42 * sin(phase * 1.11 + offset)),
            y: size.height * (0.5 + 0.44 * cos(phase * 0.87 + offset))
        )
        let radius = max(size.width, size.height) * (0.68 + offset * 0.10)
        let gradient = Gradient(colors: [color, color.opacity(0)])
        context.fill(
            bounds,
            with: .radialGradient(
                gradient,
                center: center,
                startRadius: 0,
                endRadius: radius
            )
        )
    }
}

struct WallpaperArtwork: View {
    let item: WallpaperItem
    var isPaused = false
    @State private var thumbnail: NSImage?
    @State private var thumbnailLoadCompleted = false

    var body: some View {
        ZStack {
            switch item.source {
            case .procedural(let scene):
                SceneArtwork(scene: scene, isPaused: isPaused)
            case .video:
                if let thumbnail {
                    Image(nsImage: thumbnail)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    SceneArtwork(scene: .aurora, isPaused: true)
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

struct SectionHeader: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 28, weight: .bold, design: .rounded))
            Text(subtitle).font(.callout).foregroundStyle(.secondary)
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

extension ProceduralScene {
    fileprivate var swiftUIPalette: ScenePalette {
        switch self {
        case .aurora:
            return ScenePalette(
                background: Color(red: 0.025, green: 0.028, blue: 0.09),
                glows: [
                    Color(red: 0.48, green: 0.22, blue: 1.0).opacity(0.84),
                    Color(red: 0.08, green: 0.58, blue: 1.0).opacity(0.68),
                    Color(red: 1.0, green: 0.28, blue: 0.42).opacity(0.52),
                ]
            )
        case .horizon:
            return ScenePalette(
                background: Color(red: 0.06, green: 0.02, blue: 0.07),
                glows: [
                    Color(red: 1.0, green: 0.22, blue: 0.14).opacity(0.78),
                    Color(red: 1.0, green: 0.68, blue: 0.14).opacity(0.62),
                    Color(red: 0.52, green: 0.17, blue: 0.92).opacity(0.55),
                ]
            )
        case .tide:
            return ScenePalette(
                background: Color(red: 0.008, green: 0.024, blue: 0.06),
                glows: [
                    Color(red: 0.02, green: 0.48, blue: 0.74).opacity(0.70),
                    Color(red: 0.22, green: 0.82, blue: 0.9).opacity(0.50),
                    Color(red: 0.30, green: 0.20, blue: 0.82).opacity(0.62),
                ]
            )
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
