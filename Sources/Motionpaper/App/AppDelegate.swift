import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = AppModel()
    private var statusBarController: StatusBarController?
    private var studioWindowController: StudioWindowController?
    private var onboardingWindowController: OnboardingWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        configureMainMenu()

        statusBarController = StatusBarController(
            model: model,
            openStudio: { [weak self] section in self?.showStudio(section: section) },
            showOnboarding: { [weak self] in self?.showOnboarding() }
        )
        model.start()

        if model.isFirstLaunch {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
                self?.showOnboarding()
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { showStudio(section: .library) }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.stop()
    }

    @objc private func openStudioFromMenu() { showStudio(section: .library) }
    @objc private func showAboutFromMenu() { showStudio(section: .about) }
    @objc private func importFromMenu() { model.importUsingPanel() }
    @objc private func togglePlaybackFromMenu() { model.togglePause() }
    @objc private func showPreferencesFromMenu() { showStudio(section: .general) }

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
        NSApp.setActivationPolicy(.regular)
        studioWindowController?.showWindow(nil)
        studioWindowController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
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
        NSApp.setActivationPolicy(.regular)
        onboardingWindowController?.showWindow(nil)
        onboardingWindowController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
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
