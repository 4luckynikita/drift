import MotionpaperCore
import SwiftUI

struct OnboardingView: View {
    @ObservedObject var model: AppModel
    let onFinish: () -> Void

    var body: some View {
        ZStack {
            SceneArtwork(scene: .aurora)
                .ignoresSafeArea()
            LinearGradient(
                colors: [.black.opacity(0.08), .black.opacity(0.58), .black.opacity(0.86)],
                startPoint: .top,
                endPoint: .bottom
            )
            VStack(spacing: 0) {
                Spacer(minLength: 74)
                Image(systemName: "wave.3.right.circle.fill")
                    .font(.system(size: 34, weight: .medium))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, Color.white.opacity(0.35))
                    .padding(.bottom, 17)
                Text("Your desktop, in motion.")
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .tracking(-1.2)
                Text("Fluid live wallpapers, built for your Mac—not your attention.")
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.76))
                    .padding(.top, 8)

                HStack(spacing: 28) {
                    FeatureLabel(
                        symbol: "display.2", title: "Every display", detail: "Individually cropped. Never stretched.")
                    FeatureLabel(
                        symbol: "speaker.slash.fill", title: "Actually silent",
                        detail: "No audio track. No Now Playing clutter.")
                    FeatureLabel(
                        symbol: "bolt.fill", title: "ProMotion ready",
                        detail: "Up to your display's native refresh rate.")
                }
                .foregroundStyle(.white)
                .frame(maxWidth: 680)
                .padding(.top, 42)

                Spacer()

                VStack(spacing: 13) {
                    HStack(spacing: 12) {
                        Button {
                            model.importUsingPanel(andApply: true)
                        } label: {
                            Label(model.isImporting ? "Checking Video…" : "Choose a Video…", systemImage: "plus")
                                .frame(minWidth: 150)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(MotionpaperStyle.accent)
                        .controlSize(.large)
                        .disabled(model.isImporting)

                        Button {
                            if let aurora = model.state.wallpaper(id: WallpaperItem.auroraID) {
                                model.completeOnboarding(with: aurora)
                                onFinish()
                            }
                        } label: {
                            Label("Use Aurora", systemImage: "sparkles")
                                .frame(minWidth: 130)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                    }

                    Toggle(
                        "Launch Motionpaper at login",
                        isOn: Binding(
                            get: { model.state.preferences.launchAtLogin },
                            set: { model.setLaunchAtLogin($0) }
                        )
                    )
                    .toggleStyle(.checkbox)
                    .font(.caption)

                    Text("Nothing changes until you choose a wallpaper. Motionpaper stays in your menu bar.")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.56))
                }
                .padding(.bottom, 34)
            }
            .padding(.horizontal, 52)
        }
        .preferredColorScheme(.dark)
        .onChange(of: model.state.didCompleteOnboarding) { _, completed in
            if completed { onFinish() }
        }
        .alert(item: $model.notice) { notice in
            Alert(title: Text(notice.title), message: Text(notice.message), dismissButton: .default(Text("OK")))
        }
    }
}
