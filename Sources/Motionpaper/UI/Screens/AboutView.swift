import AppKit
import SwiftUI

struct AboutView: View {
    @ObservedObject var model: AppModel

    private var version: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "dev"
        return "Version \(short) (\(build))"
    }

    private var appIcon: NSImage? {
        guard let url = Bundle.main.url(forResource: "AppIcon", withExtension: "png") else { return nil }
        return NSImage(contentsOf: url)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                Spacer(minLength: 12)
                if let appIcon {
                    Image(nsImage: appIcon)
                        .resizable()
                        .frame(width: 126, height: 126)
                        .shadow(color: .black.opacity(0.42), radius: 20, y: 10)
                        .accessibilityLabel("Motionpaper app icon")
                } else {
                    Image(systemName: "wave.3.right.circle.fill").font(.system(size: 90))
                }
                VStack(spacing: 6) {
                    Text("Motionpaper").font(.system(size: 34, weight: .bold, design: .rounded))
                    Text("Bring your Mac's wallpaper to life.")
                        .font(.title3).foregroundStyle(.secondary)
                    Text(version).font(.caption).foregroundStyle(.tertiary).textSelection(.enabled)
                }

                HStack(spacing: 12) {
                    Link(destination: URL(string: "https://github.com/4luckynikita/motionpaper")!) {
                        Label("GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                    .buttonStyle(.borderedProminent).tint(MotionpaperStyle.accent)
                    Link(destination: URL(string: "https://github.com/4luckynikita/motionpaper/releases")!) {
                        Label("Check for Releases", systemImage: "arrow.down.circle")
                    }
                    .buttonStyle(.bordered)
                }

                GlassPanel {
                    VStack(alignment: .leading, spacing: 15) {
                        FeatureLabel(
                            symbol: "swift", title: "Native from edge to edge",
                            detail:
                                "Swift, SwiftUI, AppKit, AVFoundation, Core Image, and Metal. Zero third-party runtime dependencies."
                        )
                        Divider()
                        FeatureLabel(
                            symbol: "rectangle.3.group", title: "Decode once, crop everywhere",
                            detail:
                                "Linked displays share decoded frames while rendering independently at native scale.")
                        Divider()
                        FeatureLabel(
                            symbol: "network.slash", title: "No network by default",
                            detail: "The release check above opens GitHub only when you ask.")
                    }
                    .padding(20)
                }
                .frame(maxWidth: 620)

                Button {
                    model.exportDiagnostics()
                } label: {
                    Label("Export Redacted Diagnostics…", systemImage: "stethoscope")
                }

                Text("Made for people who think the desktop deserves better.")
                    .font(.caption).foregroundStyle(.tertiary)
                    .padding(.bottom, 20)
            }
            .padding(28)
            .frame(maxWidth: .infinity)
        }
    }
}
