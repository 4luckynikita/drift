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
        nativeManager.availability.allowsActivation
    }

    private var nativeStatus: (label: String, color: Color) {
        if nativeManager.isRefreshing { return ("Checking…", .secondary) }
        if nativeManager.isWorking { return (nativeManager.operation.label, MotionpaperStyle.accent) }
        if case .unsupported = nativeManager.availability {
            return nativeManager.hasInstallation
                ? ("Not available on this macOS · restore available", .orange)
                : ("Needs macOS Tahoe", .secondary)
        }
        switch nativeManager.status.state {
        case .notInstalled: return ("Off", .secondary)
        case .active where nativeManager.isActive: return ("On", .green)
        case .active: return ("Installed, but another wallpaper is selected", .orange)
        case .needsRepair: return ("Needs attention", .orange)
        }
    }

    private var untestedNotice: String {
        guard case .untested(let version) = nativeManager.availability else { return "" }
        return "Not tested on \(version) yet. "
    }

    private var nativeEnableLabel: String {
        guard nativeManager.hasInstallation else { return "Turn On…" }
        return nativeManager.isActive ? "Update…" : "Turn On Again…"
    }

    private var anyOperationIsBusy: Bool {
        nativeManager.isWorking || screenSaverManager.isSynchronizing
    }

    var body: some View {
        FormPage(title: "Lock Screen", subtitle: "Show your wallpaper while your Mac is locked.") {
            stillSection
            screenSaverSection
            nativeSection
        }
        .onAppear {
            // Avoid publishing manager state during SwiftUI's active update pass.
            DispatchQueue.main.async { model.refreshNativeLockScreenStatus() }
        }
        .confirmationDialog(
            nativeManager.hasInstallation ? "Update the lock screen copy?" : "Turn on the native lock screen?",
            isPresented: $confirmNativeEnable,
            titleVisibility: .visible
        ) {
            Button(nativeManager.hasInstallation ? "Update" : "Turn On") { model.enableNativeLockScreen() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                untestedNotice
                    + (nativeManager.hasInstallation
                        ? "This replaces your current desktop wallpaper and screen saver choice with Motionpaper's. The wallpaper service restarts briefly. Restore still returns to the wallpaper you had before you first turned this on."
                        : "This is experimental. Motionpaper adds your wallpaper to macOS's built-in Aerial wallpapers and selects it, which replaces your current desktop wallpaper and screen saver choice. The wallpaper service restarts briefly. Your current setup is backed up, and Restore puts it back.")
            )
        }
        .confirmationDialog(
            "Restore your previous wallpaper?",
            isPresented: $confirmNativeRestore,
            titleVisibility: .visible
        ) {
            Button("Restore", role: .destructive) { model.restoreNativeLockScreen() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "Motionpaper removes only what it added and restores the wallpaper you had before. If you've picked a different wallpaper in System Settings since then, that choice is kept."
            )
        }
        .confirmationDialog(
            screenSaverManager.isInstalled ? "Update the screen saver?" : "Install the screen saver?",
            isPresented: $confirmSaverInstall,
            titleVisibility: .visible
        ) {
            Button(screenSaverManager.isInstalled ? "Update" : "Install") { model.installLockScreenCompanion() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Installs the Motionpaper screen saver for your user account only. No administrator access is needed.")
        }
        .confirmationDialog(
            "Remove the Motionpaper screen saver?",
            isPresented: $confirmSaverUninstall,
            titleVisibility: .visible
        ) {
            Button("Remove", role: .destructive) { model.uninstallLockScreenCompanion() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "Pick a different screen saver in System Settings first, so macOS doesn't keep trying to load this one. Your videos aren't affected."
            )
        }
    }

    private var stillSection: some View {
        Section {
            Toggle(
                "Show your wallpaper on the lock screen",
                isOn: Binding(
                    get: { model.state.preferences.matchesSystemWallpaper },
                    set: { model.setMatchesSystemWallpaper($0) }
                )
            )
            .disabled(nativeManager.hasInstallation)
        } footer: {
            Text(
                nativeManager.hasInstallation
                    ? "Native Lock Screen is handling this right now."
                    : "Sets your Mac's wallpaper to a still of your Motionpaper wallpaper. macOS shows it when you lock."
            )
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var screenSaverSection: some View {
        Section {
            LabeledContent("Motionpaper screen saver") {
                Text(screenSaverManager.isInstalled ? "Installed" : "Not installed")
                    .foregroundStyle(screenSaverManager.isInstalled ? .green : .secondary)
            }

            HStack {
                if screenSaverManager.isInstalled {
                    Button("Start Screen Saver") { model.startSelectedScreenSaver() }
                    Button("Open Screen Saver Settings") { screenSaverManager.openSystemSettings() }
                    if screenSaverManager.needsUpdate {
                        Button("Update…") { confirmSaverInstall = true }
                    }
                    Spacer()
                    Button("Remove…", role: .destructive) { confirmSaverUninstall = true }
                } else {
                    Button("Install…") { confirmSaverInstall = true }
                    Spacer()
                }
            }
            .disabled(anyOperationIsBusy)

            if screenSaverManager.isSynchronizing {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Preparing your wallpaper…").foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Screen Saver")
        } footer: {
            Text(
                "Plays your wallpaper after your Mac sits idle. To turn it on, open Screen Saver Settings, choose Custom, then pick Motionpaper under Other. Locking or closing the lid goes straight to the lock screen instead."
            )
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var nativeSection: some View {
        Section {
            LabeledContent("Lock screen wallpaper") {
                Text(nativeStatus.label).foregroundStyle(nativeStatus.color)
            }
            .accessibilityElement(children: .combine)

            if nativeManager.status.state == .needsRepair && !nativeManager.hasInstallation {
                Text(
                    "Motionpaper found lock screen files it can't safely identify, so it won't touch them. Export diagnostics from Settings if you need help."
                )
                .font(.caption)
                .foregroundStyle(.orange)
            }

            if case .untested(let version) = nativeManager.availability {
                Label(
                    "Not tested on \(version) yet. Motionpaper checks your wallpaper files before changing anything and keeps a backup, so Restore can undo it.",
                    systemImage: "exclamationmark.triangle"
                )
                .font(.caption)
                .foregroundStyle(.orange)
            }

            if nativeManager.isWorking {
                ProgressView(value: nativeManager.progress, total: 1)
                    .tint(MotionpaperStyle.accent)
                    .accessibilityLabel(nativeManager.operation.label)
            }

            HStack {
                Button(nativeEnableLabel) { confirmNativeEnable = true }
                    .disabled(!nativeIsSupported || nativeManager.isWorking || nativeManager.isRefreshing)
                if nativeManager.hasInstallation {
                    Spacer()
                    Button("Restore Previous Wallpaper…", role: .destructive) { confirmNativeRestore = true }
                        .disabled(nativeManager.isWorking || nativeManager.isRefreshing)
                }
            }

            DisclosureGroup("What this changes") {
                VStack(alignment: .leading, spacing: 6) {
                    Text(
                        "• Adds your wallpaper to macOS's Aerial wallpapers and selects it for the desktop and lock screen."
                    )
                    Text(
                        "• Backs up your wallpaper settings the first time you turn it on, so Restore can put them back."
                    )
                    Text("• Briefly restarts the macOS wallpaper service when turning on, updating, or restoring.")
                    Text("• Stays selected if Motionpaper quits, until you restore.")
                    Text("• Never needs administrator access or changes system security settings.")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 4)
            }
        } header: {
            HStack(spacing: 6) {
                Text("Native Lock Screen")
                Text("Experimental")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.orange.opacity(0.15), in: Capsule())
            }
        } footer: {
            Text(
                "Animates the real macOS lock screen. It relies on private macOS behavior that an update can change."
            )
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
