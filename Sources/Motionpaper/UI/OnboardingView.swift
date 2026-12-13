import MotionpaperCore
import SwiftUI

struct OnboardingView: View {
    @ObservedObject var model: AppModel
    let onFinish: () -> Void

    var body: some View {
        ZStack {
            GradientArtwork(definition: ProceduralScene.aurora.definition)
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
                Text("Live wallpapers for your Mac")
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .tracking(-1.2)
                Text("Pick a gradient or a video. You can change it any time from the menu bar.")
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.76))
                    .padding(.top, 8)

                HStack(spacing: 28) {
                    FeatureLabel(
                        symbol: "display.2", title: "Every display", detail: "Each screen gets its own crop and zoom.")
                    FeatureLabel(
                        symbol: "speaker.slash.fill", title: "Silent",
                        detail: "Video sound is muted and stays out of Now Playing.")
                    FeatureLabel(
                        symbol: "bolt.fill", title: "Up to 120 Hz",
                        detail: "Runs at your display's refresh rate on Maximum.")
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
    }
}
