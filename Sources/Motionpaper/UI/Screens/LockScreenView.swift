import MotionpaperCore
import SwiftUI

struct LockScreenView: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var nativeManager: NativeLockScreenManager
    @ObservedObject private var screenSaverManager: LockScreenManager

    @State private var confirmNativeEnable = false
    @State private var confirmNativeRestore = false
    @State private var confirmSaverInstall = false
    @State private var confirmSaverUninstall = false

    init(model: AppModel) {
        self.model = model
        self.nativeManager = model.nativeLockScreenManager
        self.screenSaverManager = model.lockScreenManager
    }

    private var nativeIsSupported: Bool {
        if case .supported = nativeManager.availability { return true }
        return false
    }

    private var nativeStatus: (label: String, symbol: String, color: Color) {
        if nativeManager.isRefreshing {
            return ("Checking installation…", "arrow.trianglehead.2.clockwise.rotate.90", .secondary)
        }
        if nativeManager.isWorking {
            return (nativeManager.operation.label, "clock.arrow.circlepath", MotionpaperStyle.accent)
        }
        if case .unsupported = nativeManager.availability {
            return nativeManager.hasInstallation
                ? (
                    "Installed on an unsupported macOS version · restore available", "exclamationmark.circle.fill",
                    .orange
                )
                : ("Unavailable on this macOS version", "nosign", .secondary)
        }
        switch nativeManager.status.state {
        case .notInstalled:
            return ("Not enabled", "circle.dashed", .secondary)
        case .active where nativeManager.isActive:
            return ("Enabled · native selection active", "checkmark.seal.fill", .green)
        case .active:
            return ("Installed, but no longer selected", "exclamationmark.circle.fill", .orange)
        case .needsRepair:
            return ("Needs attention · restore or diagnose", "wrench.and.screwdriver.fill", .orange)
        }
    }

    private var nativeEnableLabel: String {
        guard nativeManager.hasInstallation else { return "Review & Enable…" }
        return nativeManager.isActive ? "Update Native Copy…" : "Re-enable…"
    }

    private var nativeEnableDialogTitle: String {
        guard nativeManager.hasInstallation else { return "Enable Native Lock Screen?" }
        return nativeManager.isActive ? "Update the native wallpaper copy?" : "Re-enable Native Lock Screen?"
    }

    private var nativeEnableDisabled: Bool {
        !nativeIsSupported || nativeManager.isWorking || nativeManager.isRefreshing
    }

    private var nativeRestoreDisabled: Bool {
        nativeManager.isWorking || nativeManager.isRefreshing
    }

    private var anyOperationIsBusy: Bool {
        nativeManager.isWorking || screenSaverManager.isSynchronizing
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                SectionHeader(
                    title: "Lock Screen",
                    subtitle: "Carry your wallpaper into macOS's authenticated lock experience."
                )

                nativeLockScreenCard
                screenSaverFallbackCard
                testingInstructions

                Text(
                    "Neither route can animate FileVault, cold-boot, or logged-out login screens. Your original wallpaper media is never altered."
                )
                .font(.caption)
                .foregroundStyle(.tertiary)
            }
            .padding(28)
            .frame(maxWidth: 880, alignment: .leading)
        }
        .confirmationDialog(
            nativeEnableDialogTitle,
            isPresented: $confirmNativeEnable,
            titleVisibility: .visible
        ) {
            Button(nativeManager.hasInstallation ? "Continue & Replace Native Copy" : "Enable Native Lock Screen") {
                model.enableNativeLockScreen()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(nativeEnableDisclosure)
        }
        .onAppear {
            // Avoid publishing manager state during SwiftUI's active update pass.
            DispatchQueue.main.async {
                model.refreshNativeLockScreenStatus()
            }
        }
        .confirmationDialog(
            "Restore the original wallpaper setup?",
            isPresented: $confirmNativeRestore,
            titleVisibility: .visible
        ) {
            Button("Remove Native Integration & Restore", role: .destructive) {
                model.restoreNativeLockScreen()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "Motionpaper will remove only the Aerial manifest entries and media it owns. It restores saved wallpaper nodes only when they still contain Motionpaper without a newer choice mixed into the same node. Newer choices are preserved; an ambiguous mixed state stops without changing files and asks you to select one normal wallpaper first. Motionpaper's receipt and eligible backups are then removed."
            )
        }
        .confirmationDialog(
            screenSaverManager.isInstalled
                ? "Update the Screen Saver companion?" : "Install the Screen Saver companion?",
            isPresented: $confirmSaverInstall,
            titleVisibility: .visible
        ) {
            Button(screenSaverManager.isInstalled ? "Update for This User" : "Install for This User") {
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
            isPresented: $confirmSaverUninstall,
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

    private var nativeLockScreenCard: some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: "lock.laptopcomputer")
                        .font(.system(size: 31, weight: .medium))
                        .foregroundStyle(MotionpaperStyle.accent)
                        .frame(width: 42)

                    VStack(alignment: .leading, spacing: 5) {
                        Text("Native Lock Screen (Tahoe 26.5.1 · 25F80)")
                            .font(.title3.bold())
                        HStack(spacing: 6) {
                            Image(systemName: nativeStatus.symbol)
                            Text(nativeStatus.label)
                        }
                        .font(.callout.weight(.medium))
                        .foregroundStyle(nativeStatus.color)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("Native Lock Screen status: \(nativeStatus.label)")
                    }

                    Spacer(minLength: 12)

                    Text(nativeIsSupported ? "OPT-IN EXPERIMENT" : "UNAVAILABLE")
                        .font(.caption2.bold())
                        .foregroundStyle(nativeIsSupported ? Color.orange : Color.secondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(
                            (nativeIsSupported ? Color.orange : Color.secondary).opacity(0.12),
                            in: Capsule()
                        )
                }

                HStack(alignment: .top, spacing: 11) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.title3)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("HARDWARE-VALIDATED · PRIVATE macOS INTEGRATION")
                            .font(.system(size: 17, weight: .heavy, design: .rounded))
                        Text(
                            "Verified on a 2023 14-inch M3 Pro MacBook Pro running Tahoe 26.5.1 (25F80) across repeated Control–Command–Q, Power/Touch ID, and lid close/wake cycles. The integration remains private, experimental, and build-specific."
                        )
                        .font(.callout)
                        .foregroundStyle(.primary.opacity(0.86))
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .foregroundStyle(.orange)
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color.orange.opacity(0.30))
                }
                .accessibilityElement(children: .combine)

                if case .unsupported(let reason) = nativeManager.availability {
                    Label(reason, systemImage: "info.circle.fill")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(
                        "Motionpaper prepares the current wallpaper in Apple's Aerial format, then selects it through Tahoe's per-user wallpaper store. It is intended to use the same native animation path macOS shows on its own lock screen."
                    )
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }

                VStack(alignment: .leading, spacing: 9) {
                    Text("WHAT ENABLE CHANGES")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                    PathDisclosure(
                        symbol: "film.stack",
                        text:
                            "Creates prepared files in ~/Library/Application Support/Motionpaper/Native Lock Screen/Prepared"
                    )
                    PathDisclosure(
                        symbol: "archivebox",
                        text:
                            "Stores backups and its ownership receipt in ~/Library/Application Support/Motionpaper/Native Lock Screen/Backups"
                    )
                    PathDisclosure(
                        symbol: "sparkles.tv",
                        text:
                            "Inserts Motionpaper-owned manifest entries and media in ~/Library/Application Support/com.apple.wallpaper/aerials"
                    )
                    PathDisclosure(
                        symbol: "rectangle.3.group",
                        text:
                            "Rewrites the per-user Store/Index.plist to Apple's linked Aerial topology, temporarily replacing the desktop wallpaper, selected screen saver, and per-display/per-Space choices"
                    )
                    PathDisclosure(
                        symbol: "arrow.clockwise",
                        text:
                            "During activation and restore, briefly pauses the per-user WallpaperAgent and Aerial extension under an independent crash watchdog, terminates only those frozen instances, requests a non-forcing launchd start, and verifies a fresh trusted agent plus the committed state"
                    )
                    PathDisclosure(
                        symbol: "arrow.trianglehead.2.clockwise.rotate.90",
                        text:
                            "While active, changing Motionpaper's all-display wallpaper automatically prepares a new native copy and repeats the guarded service-coordination and verification cycle; a newer macOS wallpaper choice is never overwritten automatically"
                    )
                    PathDisclosure(
                        symbol: "power",
                        text:
                            "The registered native Aerial remains selected if Motionpaper quits and can appear behind the desktop until you use Restore Original Setup"
                    )
                    PathDisclosure(
                        symbol: "checkmark.shield",
                        text:
                            "Uses no root access, SIP changes, authentication hooks, input interception, protected-system write, or system-volume modification"
                    )
                }

                if nativeManager.status.state == .needsRepair && !nativeManager.hasInstallation {
                    Label(
                        "Motionpaper found native working data it cannot safely attribute to an active installation. It will not modify that data. Keep the Backups folder intact and export diagnostics from About before filing an issue.",
                        systemImage: "exclamationmark.shield.fill"
                    )
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                }

                if nativeManager.isWorking {
                    VStack(alignment: .leading, spacing: 7) {
                        ProgressView(value: nativeManager.progress, total: 1)
                            .tint(MotionpaperStyle.accent)
                            .accessibilityLabel(nativeManager.operation.label)
                            .accessibilityValue("\(Int(nativeManager.progress * 100)) percent")
                        Text(nativeManager.operation.label)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                HStack(spacing: 10) {
                    Button {
                        confirmNativeEnable = true
                    } label: {
                        Label(
                            nativeEnableLabel,
                            systemImage: nativeManager.hasInstallation
                                ? "arrow.trianglehead.2.clockwise" : "lock.open.fill"
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(MotionpaperStyle.accent)
                    .disabled(nativeEnableDisabled)

                    if nativeManager.hasInstallation {
                        Button("Restore Original Setup…", role: .destructive) {
                            confirmNativeRestore = true
                        }
                        .disabled(nativeRestoreDisabled)
                    }

                    Spacer()

                    if nativeManager.isRefreshing && !nativeManager.isWorking {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityLabel("Checking Native Lock Screen installation")
                    }
                }
            }
            .padding(20)
        }
    }

    private var screenSaverFallbackCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Screen Saver Companion")
                        .font(.headline)
                    Text("Verified fallback · starts only when the screen saver runs")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Label(
                    screenSaverManager.isInstalled ? "Installed" : "Not installed",
                    systemImage: screenSaverManager.isInstalled ? "checkmark.circle.fill" : "circle.dashed"
                )
                .font(.caption.weight(.medium))
                .foregroundStyle(screenSaverManager.isInstalled ? .green : .secondary)
            }

            Text(
                "This Universal ScreenSaver framework companion works in preview and through Start Selected Screen Saver. Tahoe's direct lock shortcuts may bypass it and show the current system wallpaper instead. The GitHub build is ad-hoc signed and unnotarized."
            )
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 8) {
                PathDisclosure(
                    symbol: "arrow.down.app",
                    text: "Installs only to ~/Library/Screen Savers/Motionpaper.saver"
                )
                PathDisclosure(
                    symbol: "film",
                    text:
                        "Stages the selected wallpaper animation at ~/Library/Application Support/Motionpaper/Lock Screen/current.mov"
                )
                PathDisclosure(
                    symbol: "hand.raised",
                    text:
                        "Never changes password policy, SIP, loginwindow, authorization rules, or wallpaper databases"
                )
            }

            HStack(spacing: 10) {
                if screenSaverManager.isInstalled {
                    Button {
                        model.startSelectedScreenSaver()
                    } label: {
                        Label("Start Selected Screen Saver", systemImage: "lock.display")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.secondary)
                    .disabled(anyOperationIsBusy)

                    Button("Open Wallpaper Settings") {
                        screenSaverManager.openSystemSettings()
                    }
                    .disabled(anyOperationIsBusy)

                    if screenSaverManager.needsUpdate {
                        Button("Update Companion…") { confirmSaverInstall = true }
                            .disabled(anyOperationIsBusy)
                    }

                    Button("Uninstall…", role: .destructive) {
                        confirmSaverUninstall = true
                    }
                    .disabled(anyOperationIsBusy)
                } else {
                    Button("Install Fallback…") { confirmSaverInstall = true }
                        .disabled(anyOperationIsBusy)
                }

                Spacer()

                if screenSaverManager.isSynchronizing {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("Preparing screen saver video")
                    Text("Preparing video…")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            if screenSaverManager.compatibilityCopySize > 0 {
                Text(
                    "Compatibility media: \(ByteCountFormatter.string(fromByteCount: screenSaverManager.compatibilityCopySize, countStyle: .file))"
                )
                .font(.caption2)
                .foregroundStyle(.tertiary)
            }
        }
        .padding(18)
        .background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.primary.opacity(0.08))
        }
    }

    private var testingInstructions: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("HOW TO TEST")
                .font(.caption.bold())
                .foregroundStyle(.secondary)
            InstructionRow(
                number: 1,
                text:
                    "Close System Settings, choose the wallpaper you want in Motionpaper, click Review & Enable, read the complete disclosure, and wait for Enabled · native selection active."
            )
            InstructionRow(
                number: 2,
                text:
                    "Press Control–Command–Q. Confirm that the selected Motionpaper animation appears behind the authentication UI, leave it running for at least 80 seconds to cross at least two full loops (prepared loops can last up to 40 seconds), then unlock normally."
            )
            InstructionRow(
                number: 3,
                text:
                    "Complete at least five lock/unlock cycles, including the Power/Touch ID button and lid close/open. Report any static frame, black background, delay, or failure to unlock."
            )
            InstructionRow(
                number: 4,
                text:
                    "If the private route misbehaves, unlock, export diagnostics from About, then choose Restore Original Setup. Motionpaper removes only what it owns and conditionally restores the first activation's captured wallpaper selection."
            )
            InstructionRow(
                number: 5,
                text:
                    "To test the fallback, install its companion and select Motionpaper under System Settings › Wallpaper › Screen Saver."
            )
            InstructionRow(
                number: 6,
                text:
                    "Use Start Selected Screen Saver above. macOS requests authentication according to System Settings › Lock Screen › Require Password; Motionpaper does not change that policy."
            )
            InstructionRow(
                number: 7,
                text:
                    "Before uninstalling the fallback, select and preview a different screen saver so macOS does not cache a removed legacy module."
            )
        }
        .padding(.horizontal, 4)
    }

    private var nativeEnableDisclosure: String {
        """
        This private, experimental Tahoe integration will:

        • create prepared media in ~/Library/Application Support/Motionpaper/Native Lock Screen/Prepared
        • store backups and an ownership receipt in …/Native Lock Screen/Backups
        • insert Motionpaper-owned entries and media in ~/Library/Application Support/com.apple.wallpaper/aerials
        • rewrite ~/Library/Application Support/com.apple.wallpaper/Store/Index.plist to a linked Aerial layout, temporarily replacing the desktop wallpaper, selected screen saver, and per-display/per-Space choices
        • briefly SIGSTOP the current user's WallpaperAgent and WallpaperAerialsExtension under an independent watchdog, then SIGKILL only those frozen identities and make a non-forcing launchd start request; if Motionpaper exits or crashes during the write, the watchdog still performs that cleanup, and success requires a different trusted WallpaperAgent plus the expected committed selection
        • after activation, leave lock and unlock lifecycle management to macOS without observing lock-state events or restarting wallpaper processes at lock time
        • while the native selection remains active, automatically prepare and install a new copy when you change Motionpaper's all-display wallpaper; long videos can require substantial temporary disk space and each update repeats the guarded service-coordination and verification cycle
        • leave the native Aerial selected if Motionpaper quits, until you use Restore Original Setup

        Automatic updates stop rather than overwrite a newer wallpaper or per-display override chosen in macOS. The screen-saver companion remains installed independently, but may need to be selected again after switching routes. The restore baseline is captured on the first enable and is not replaced by Update or Re-enable; explicitly re-enabling over a newer macOS wallpaper replaces that newer choice without making it the restore point. It uses no administrator access, SIP changes, authentication hooks, input interception, protected-system writes, or system-volume changes.
        """
    }
}

private struct PathDisclosure: View {
    let symbol: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: symbol)
                .foregroundStyle(MotionpaperStyle.accent)
                .frame(width: 18)
                .accessibilityHidden(true)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct InstructionRow: View {
    let number: Int
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.caption.bold())
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(MotionpaperStyle.accent, in: Circle())
                .accessibilityHidden(true)
            Text(text)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Step \(number). \(text)")
    }
}
