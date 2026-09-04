import MotionpaperCore
import SwiftUI

struct LockScreenView: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var manager: LockScreenManager
    @State private var confirmInstall = false
    @State private var confirmUninstall = false

    init(model: AppModel) {
        self.model = model
        self.manager = model.lockScreenManager
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                SectionHeader(
                    title: "Lock Screen",
                    subtitle: "Carry your wallpaper into macOS's authenticated lock experience."
                )

                HStack(alignment: .top, spacing: 13) {
                    Image(systemName: "testtube.2").font(.title2)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("EXPERIMENTAL · MANUAL LOCK AND LID-WAKE UNTESTED ON macOS 26.5.1")
                            .font(.caption.bold())
                        Text(
                            "On Tahoe, Control–Command–Q may keep showing the static system wallpaper. Start Selected Screen Saver is the deterministic experimental path: it launches the selected saver through macOS, which locks according to your Require Password setting. Authentication presentation and lid-wake still need physical confirmation."
                        )
                        .font(.callout)
                    }
                }
                .foregroundStyle(.orange)
                .padding(16)
                .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 14))
                .overlay { RoundedRectangle(cornerRadius: 14).stroke(Color.orange.opacity(0.28)) }

                GlassPanel {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Motionpaper Screen Saver").font(.title3.bold())
                                Text(manager.isInstalled ? "Installed for this user" : "Not installed")
                                    .font(.callout).foregroundStyle(manager.isInstalled ? .green : .secondary)
                            }
                            Spacer()
                            Image(systemName: manager.isInstalled ? "checkmark.seal.fill" : "lock.desktopcomputer")
                                .font(.system(size: 30))
                                .foregroundStyle(manager.isInstalled ? .green : MotionpaperStyle.accent)
                        }

                        Text(
                            "The companion is a Universal `.saver` bundle built with Apple's ScreenSaver framework. The v1.0.0 community build is ad-hoc signed and unnotarized. It strips audio before playback; multi-display presentation is OS-dependent and untested on macOS 26."
                        )
                        .font(.callout).foregroundStyle(.secondary)

                        VStack(alignment: .leading, spacing: 8) {
                            PathDisclosure(
                                symbol: "arrow.down.app",
                                text: "Installs only to ~/Library/Screen Savers/Motionpaper.saver")
                            PathDisclosure(
                                symbol: "film",
                                text:
                                    "Stages the active video at ~/Library/Application Support/Motionpaper/Lock Screen/current.mov"
                            )
                            PathDisclosure(
                                symbol: "person.crop.circle.badge.xmark",
                                text: "Cannot animate FileVault, cold-boot, or logged-out login screens")
                            PathDisclosure(
                                symbol: "hand.raised",
                                text:
                                    "Never modifies SIP, loginwindow, authorization rules, or system wallpaper databases"
                            )
                        }

                        HStack {
                            if manager.isInstalled {
                                Button {
                                    model.startSelectedScreenSaver()
                                } label: {
                                    Label("Start Selected Screen Saver", systemImage: "lock.display")
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(MotionpaperStyle.accent)
                                Button("Open Wallpaper Settings") { manager.openSystemSettings() }
                                if manager.needsUpdate {
                                    Button("Update Companion…") { confirmInstall = true }
                                }
                                Button("Uninstall…", role: .destructive) { confirmUninstall = true }
                            } else {
                                Button("Review & Install…") { confirmInstall = true }
                                    .buttonStyle(.borderedProminent)
                                    .tint(MotionpaperStyle.accent)
                            }
                            Spacer()
                            if manager.isSynchronizing {
                                ProgressView()
                                    .controlSize(.small)
                                Text("Preparing video…")
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                            if manager.compatibilityCopySize > 0 {
                                Text(
                                    "Compatibility media: \(ByteCountFormatter.string(fromByteCount: manager.compatibilityCopySize, countStyle: .file))"
                                )
                                .font(.caption2).foregroundStyle(.tertiary)
                            }
                        }
                    }
                    .padding(20)
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text("HOW TO TEST").font(.caption.bold()).foregroundStyle(.secondary)
                    InstructionRow(
                        number: 1,
                        text:
                            "Install the companion, then select Motionpaper in System Settings › Wallpaper › Screen Saver."
                    )
                    InstructionRow(
                        number: 2,
                        text:
                            "Choose the all-displays video in Motionpaper and wait for preparation to finish. It is staged at the disclosed compatibility location."
                    )
                    InstructionRow(
                        number: 3,
                        text:
                            "Click Start Selected Screen Saver above. This asks Apple's ScreenSaverEngine to start whichever saver is selected; it does not modify your password policy."
                    )
                    InstructionRow(
                        number: 4,
                        text:
                            "macOS requires authentication according to System Settings › Lock Screen › Require Password. This test Mac is set to Immediately."
                    )
                    InstructionRow(
                        number: 5,
                        text:
                            "Test Control–Command–Q separately. Tahoe may show the static system wallpaper there even when the explicit screen-saver path works."
                    )
                    InstructionRow(
                        number: 6,
                        text:
                            "After verifying the explicit path, close and reopen the lid to test the separately unverified wake path."
                    )
                    InstructionRow(
                        number: 7,
                        text:
                            "Before uninstalling, select and preview a different screen saver to avoid macOS caching a removed legacy module."
                    )
                }
                .padding(.horizontal, 4)

                Text(
                    "Uninstalling moves the companion to Trash and removes Motionpaper's staged lock-screen video. Your original video is never altered."
                )
                .font(.caption).foregroundStyle(.tertiary)
            }
            .padding(28)
            .frame(maxWidth: 880, alignment: .leading)
        }
        .confirmationDialog(
            manager.isInstalled
                ? "Update experimental Lock Screen companion?" : "Install experimental Lock Screen companion?",
            isPresented: $confirmInstall,
            titleVisibility: .visible
        ) {
            Button(manager.isInstalled ? "Update for This User" : "Install for This User") {
                model.installLockScreenCompanion()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "This copies Motionpaper.saver into your user Library only. No administrator access or protected-system modification is used. Video preparation continues in the background."
            )
        }
        .confirmationDialog(
            "Did you choose a replacement screen saver?",
            isPresented: $confirmUninstall,
            titleVisibility: .visible
        ) {
            Button("Replacement Chosen — Uninstall", role: .destructive) {
                model.uninstallLockScreenCompanion()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "Open Wallpaper Settings and select a different screen saver first. Motionpaper will then move its companion to Trash and remove only its staged video; your original media remains untouched."
            )
        }
    }
}

private struct PathDisclosure: View {
    let symbol: String
    let text: String
    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: symbol).foregroundStyle(MotionpaperStyle.accent).frame(width: 18)
            Text(text).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
        }
    }
}

private struct InstructionRow: View {
    let number: Int
    let text: String
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)").font(.caption.bold()).foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(MotionpaperStyle.accent, in: Circle())
            Text(text).font(.callout).foregroundStyle(.secondary)
        }
    }
}
