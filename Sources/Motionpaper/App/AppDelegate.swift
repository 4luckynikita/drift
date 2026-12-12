import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = AppModel()
    private var statusBarController: StatusBarController?
    private var noticePresenter: AppNoticePresenter?
    private var studioWindowController: StudioWindowController?
    private var onboardingWindowController: OnboardingWindowController?
    private var isWaitingForNativeOperationBeforeTermination = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        configureMainMenu()

        statusBarController = StatusBarController(
            model: model,
            openStudio: { [weak self] section in self?.showStudio(section: section) },
            showOnboarding: { [weak self] in self?.showOnboarding() }
        )
        noticePresenter = AppNoticePresenter(model: model) { [weak self] in
            guard let self else { return [] }
            return [
                self.studioWindowController?.window,
                self.onboardingWindowController?.window,
                self.statusBarController?.noticeWindow,
            ].compactMap { $0 }
        }
        model.start()

        if model.isFirstLaunch {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
                self?.showOnboarding()
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationDidBecomeActive(_ notification: Notification) {
        // Login Items can be approved or disabled while System Settings owns
        // focus. Reconcile the toggle whenever Motionpaper becomes active again.
        model.refreshLaunchAtLoginStatus()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model.hasNativeLockScreenWork else { return .terminateNow }
        guard !isWaitingForNativeOperationBeforeTermination else { return .terminateLater }

        isWaitingForNativeOperationBeforeTermination = true
        Task { @MainActor [weak self] in
            guard let self else {
                sender.reply(toApplicationShouldTerminate: true)
                return
            }
            let canTerminate = await self.model.prepareForTermination()
            self.isWaitingForNativeOperationBeforeTermination = false
            sender.reply(toApplicationShouldTerminate: canTerminate)
        }
        return .terminateLater
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // `flag` includes Motionpaper's always-visible wallpaper windows. Using it
        // directly can therefore make a Finder/Dock reopen do nothing even when
        // every product window is closed or miniaturized.
        if let onboardingWindowController {
            bringProductWindowForward(onboardingWindowController)
        } else if let studioWindowController {
            bringProductWindowForward(studioWindowController)
        } else {
            showStudio(section: .library)
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.stop()
    }

    @objc private func openStudioFromMenu() { showStudio(section: .library) }
    @objc private func showAboutFromMenu() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(nil)
    }
    @objc private func importFromMenu() { model.importUsingPanel() }
    @objc private func togglePlaybackFromMenu() { model.togglePause() }
    @objc private func showPreferencesFromMenu() { showStudio(section: .settings) }

    private func showStudio(section: StudioSection) {
        model.selectedSection = section
        if studioWindowController == nil {
            studioWindowController = StudioWindowController(
                model: model,
                showOnboarding: { [weak self] in self?.showOnboarding() },
                onClose: { [weak self] in
                    self?.studioWindowController = nil
                    self?.returnToAccessoryModeIfPossible()
                }
            )
        }
        if let studioWindowController {
            bringProductWindowForward(studioWindowController)
        }
    }

    private func showOnboarding() {
        if onboardingWindowController == nil {
            onboardingWindowController = OnboardingWindowController(
                model: model,
                onFinish: { [weak self] in
                    self?.onboardingWindowController?.close()
                    self?.onboardingWindowController = nil
                    self?.returnToAccessoryModeIfPossible()
                },
                onClose: { [weak self] in
                    self?.onboardingWindowController = nil
                    self?.returnToAccessoryModeIfPossible()
                }
            )
        }
        if let onboardingWindowController {
            bringProductWindowForward(onboardingWindowController)
        }
    }

    private func returnToAccessoryModeIfPossible() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let hasVisibleProductWindow = [
                self.studioWindowController?.window,
                self.onboardingWindowController?.window,
            ].compactMap { $0 }.contains { $0.isVisible }
            if !hasVisibleProductWindow {
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }

    private func bringProductWindowForward(_ controller: NSWindowController) {
        NSApp.setActivationPolicy(.regular)
        if controller.window?.isMiniaturized == true {
            controller.window?.deminiaturize(nil)
        }
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        noticePresenter?.presentIfPossible()
    }

    private func configureMainMenu() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        let about = appMenu.addItem(
            withTitle: "About Motionpaper", action: #selector(showAboutFromMenu), keyEquivalent: "")
        about.target = self
        appMenu.addItem(.separator())
        let settings = appMenu.addItem(
            withTitle: "Settings…", action: #selector(showPreferencesFromMenu), keyEquivalent: ",")
        settings.target = self
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "Quit Motionpaper", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let fileItem = NSMenuItem()
        mainMenu.addItem(fileItem)
        let fileMenu = NSMenu(title: "File")
        let importItem = fileMenu.addItem(
            withTitle: "Import Video…", action: #selector(importFromMenu), keyEquivalent: "i")
        importItem.target = self
        fileMenu.addItem(.separator())
        let openItem = fileMenu.addItem(
            withTitle: "Open Motionpaper", action: #selector(openStudioFromMenu), keyEquivalent: "0")
        openItem.target = self
        fileItem.submenu = fileMenu

        let playbackItem = NSMenuItem()
        mainMenu.addItem(playbackItem)
        let playbackMenu = NSMenu(title: "Playback")
        let toggle = playbackMenu.addItem(
            withTitle: "Play or Pause", action: #selector(togglePlaybackFromMenu), keyEquivalent: " ")
        toggle.target = self
        playbackItem.submenu = playbackMenu
        NSApp.mainMenu = mainMenu
    }
}
