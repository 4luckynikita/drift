import MotionpaperCore
import SwiftUI

struct PlaybackView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                SectionHeader(
                    title: "Playback",
                    subtitle: "Tune motion and energy use without compromising your desktop."
                )

                VStack(alignment: .leading, spacing: 12) {
                    Text("ENERGY PROFILE").font(.caption.bold()).foregroundStyle(.secondary)
                    HStack(spacing: 12) {
                        ForEach(EnergyProfile.allCases) { profile in
                            EnergyProfileCard(
                                profile: profile,
                                isSelected: model.state.preferences.energyProfile == profile,
                                select: { model.setEnergyProfile(profile) }
                            )
                        }
                    }
                }

                GlassPanel {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Desktop speed multiplier").font(.headline)
                                Text("Multiplies video playback and each gradient's saved speed on the desktop.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Picker(
                                "Speed",
                                selection: Binding(
                                    get: { model.state.preferences.playbackSpeed },
                                    set: { model.setPlaybackSpeed($0) }
                                )
                            ) {
                                Text("0.5×").tag(0.5)
                                Text("1×").tag(1.0)
                                Text("1.5×").tag(1.5)
                                Text("2×").tag(2.0)
                            }
                            .labelsHidden()
                            .frame(width: 110)
                        }

                        Divider()

                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "lock.display")
                                .foregroundStyle(.secondary)
                            Text(
                                "Native Lock Screen and screen-saver copies use the speed saved inside each gradient. The desktop multiplier remains a session-wide playback preference."
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        }

                        Divider()

                        Toggle(
                            isOn: Binding(
                                get: { model.state.preferences.honorReduceMotion },
                                set: { model.setHonorReduceMotion($0) }
                            )
                        ) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Honor Reduce Motion").font(.headline)
                                Text("Freeze on the latest frame when macOS Reduce Motion is enabled.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .toggleStyle(.switch)

                        Divider()

                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: "speaker.slash.circle.fill")
                                .font(.title2)
                                .foregroundStyle(MotionpaperStyle.accent)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Silent by construction").font(.headline)
                                Text(
                                    "Motionpaper builds a video-only playback composition. Audio is never decoded, no remote commands are registered, and nothing is published to Now Playing."
                                )
                                .font(.callout).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(20)
                }

                GlassPanel {
                    HStack(spacing: 16) {
                        Image(systemName: "gauge.with.dots.needle.67percent")
                            .font(.system(size: 28))
                            .foregroundStyle(MotionpaperStyle.accent)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Source-aware timing").font(.headline)
                            Text(
                                "Motionpaper polls for the newest decoded frame at a source-aware cadence—up to 120 fps for 120 fps media on ProMotion—without inventing interpolated frames."
                            )
                            .font(.callout).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(model.displays.map(\.maximumFramesPerSecond).max().map { "UP TO \($0) HZ" } ?? "AUTO")
                            .font(.caption.bold()).foregroundStyle(.green)
                    }
                    .padding(20)
                }
            }
            .padding(28)
            .frame(maxWidth: 940, alignment: .leading)
        }
    }
}

private struct EnergyProfileCard: View {
    let profile: EnergyProfile
    let isSelected: Bool
    let select: () -> Void

    private var symbol: String {
        switch profile {
        case .automatic: "wand.and.stars"
        case .batterySaver: "leaf.fill"
        case .maximum: "bolt.fill"
        }
    }

    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: symbol).font(.title2)
                    Spacer()
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                }
                .foregroundStyle(isSelected ? MotionpaperStyle.accent : .secondary)
                Text(profile.label).font(.headline)
                Text(profile.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 145, alignment: .leading)
            .background(MotionpaperStyle.panel)
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .stroke(
                        isSelected ? MotionpaperStyle.accent : MotionpaperStyle.border, lineWidth: isSelected ? 2 : 1)
            }
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
