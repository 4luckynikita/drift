import AppKit
import MotionpaperCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: AppModel
    let showOnboarding: () -> Void

    var body: some View {
        FormPage(title: "Settings") {
            Section {
                Toggle(
                    "Open at login",
                    isOn: Binding(
                        get: { model.state.preferences.launchAtLogin },
                        set: { model.setLaunchAtLogin($0) }
                    )
                )
            }

            Section {
                Picker(
                    "Energy",
                    selection: Binding(
                        get: { model.state.preferences.energyProfile },
                        set: { model.setEnergyProfile($0) }
                    )
                ) {
                    ForEach(EnergyProfile.allCases) { profile in
                        Text(profile.label).tag(profile)
                    }
                }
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
                Toggle(
                    "Pause when Reduce Motion is on",
                    isOn: Binding(
                        get: { model.state.preferences.honorReduceMotion },
                        set: { model.setHonorReduceMotion($0) }
                    )
                )
            } header: {
                Text("Playback")
            } footer: {
                Text(model.state.preferences.energyProfile.detail)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Section("Help") {
                Button("Show Welcome Again") { showOnboarding() }
                Button("Export Diagnostics…") { model.exportDiagnostics() }
                Link(
                    "Privacy",
                    destination: URL(string: "https://github.com/4luckynikita/motionpaper/blob/main/docs/PRIVACY.md")!)
            }

            Section {
                AboutRow()
            }
        }
    }
}

private struct AboutRow: View {
    private var version: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "dev"
        return "Version \(short) (\(build))"
    }

    var body: some View {
        HStack(spacing: 14) {
            AppLogo(size: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text("Motionpaper").font(.headline)
                Text(version).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Spacer()
            Link("GitHub", destination: URL(string: "https://github.com/4luckynikita/motionpaper")!)
            Link("Updates", destination: URL(string: "https://github.com/4luckynikita/motionpaper/releases")!)
        }
        .padding(.vertical, 4)
    }
}
