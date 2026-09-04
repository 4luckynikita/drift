import AppKit
import SwiftUI

@MainActor
final class StudioWindowController: NSWindowController, NSWindowDelegate {
    private let onClose: () -> Void

    init(model: AppModel, showOnboarding: @escaping () -> Void, onClose: @escaping () -> Void) {
        self.onClose = onClose
        let root = StudioView(model: model, showOnboarding: showOnboarding)
        let hosting = NSHostingController(rootView: root)
        let window = NSWindow(contentViewController: hosting)
        window.title = "Motionpaper"
        window.setContentSize(NSSize(width: 1_080, height: 700))
        window.minSize = NSSize(width: 860, height: 560)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .visible
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
        window.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func windowWillClose(_ notification: Notification) { onClose() }
}

@MainActor
final class OnboardingWindowController: NSWindowController, NSWindowDelegate {
    private let onClose: () -> Void

    init(model: AppModel, onFinish: @escaping () -> Void, onClose: @escaping () -> Void) {
        self.onClose = onClose
        let root = OnboardingView(model: model, onFinish: onFinish)
        let hosting = NSHostingController(rootView: root)
        let window = NSWindow(contentViewController: hosting)
        window.title = "Welcome to Motionpaper"
        window.setContentSize(NSSize(width: 820, height: 640))
        window.minSize = NSSize(width: 720, height: 560)
        window.styleMask = [.titled, .closable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
        window.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func windowWillClose(_ notification: Notification) { onClose() }
}
