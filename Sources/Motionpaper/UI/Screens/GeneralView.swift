import AppKit
import MotionpaperCore
import SwiftUI

struct GeneralView: View {
    @ObservedObject var model: AppModel
    let showOnboarding: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                SectionHeader(title: "General", subtitle: "Keep Motionpaper available while staying out of the way.")

                GlassPanel {
                    VStack(spacing: 0) {
                        SettingsRow(
                            symbol: "power",
                            title: "Launch at Login",
                            detail: "Restore your live wallpaper when you sign in."
                        ) {
                            Toggle(
                                "",
                                isOn: Binding(
                                    get: { model.state.preferences.launchAtLogin },
                                    set: { model.setLaunchAtLogin($0) }
                                )
                            )
                            .labelsHidden()
                            .toggleStyle(.switch)
                        }
                        Divider().padding(.leading, 52)
                        SettingsRow(
                            symbol: "menubar.rectangle",
                            title: "Menu bar app",
                            detail: "Motionpaper leaves the Dock and app switcher when this window closes."
                        ) {
                            Text("ALWAYS ON").font(.caption2.bold()).foregroundStyle(.green)
                        }
                    }
                    .padding(.horizontal, 18)
                }

                GlassPanel {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack(alignment: .top, spacing: 13) {
                            Image(systemName: "hand.raised.fill")
                                .font(.title2)
                                .foregroundStyle(MotionpaperStyle.accent)
                            VStack(alignment: .leading, spacing: 5) {
                                Text("Private by default").font(.headline)
                                Text(
                                    "No analytics, accounts, network requests, or uploads. Imported videos remain where they are; Motionpaper stores only a persistent local reference."
                                )
                                .font(.callout).foregroundStyle(.secondary)
                            }
                        }
                        HStack {
                            Button("Read Privacy Notes") {
                                if let url = URL(
                                    string: "https://github.com/4luckynikita/motionpaper/blob/main/docs/PRIVACY.md")
                                {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                            Spacer()
                            Button("Replay Welcome") { showOnboarding() }
                        }
                    }
                    .padding(20)
                }

                GlassPanel {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Keyboard shortcuts").font(.headline)
                        ShortcutRow(keys: "⌘ I", action: "Import a video")
                        ShortcutRow(keys: "Space", action: "Play or pause")
                        ShortcutRow(keys: "⌘ ,", action: "Open General settings")
                        ShortcutRow(keys: "⌘ Q", action: "Quit and reveal the system wallpaper")
                    }
                    .padding(20)
                }
            }
            .padding(28)
            .frame(maxWidth: 840, alignment: .leading)
        }
    }
}

private struct SettingsRow<Accessory: View>: View {
    let symbol: String
    let title: String
    let detail: String
    @ViewBuilder let accessory: Accessory

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(MotionpaperStyle.accent)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            accessory
        }
        .padding(.vertical, 16)
    }
}

private struct ShortcutRow: View {
    let keys: String
    let action: String

    var body: some View {
        HStack {
            Text(keys)
                .font(.system(.caption, design: .monospaced).weight(.semibold))
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 5))
            Text(action).font(.callout).foregroundStyle(.secondary)
            Spacer()
        }
    }
}
