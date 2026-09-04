import AppKit
import Combine
import MotionpaperCore
import SwiftUI

@MainActor
final class StatusBarController: NSObject {
    private let item: NSStatusItem
    private let popover = NSPopover()
    private var statusObservation: AnyCancellable?

    var noticeWindow: NSWindow? {
        popover.isShown ? popover.contentViewController?.view.window : nil
    }

    init(
        model: AppModel,
        openStudio: @escaping (StudioSection) -> Void,
        showOnboarding: @escaping () -> Void
    ) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        if let button = item.button {
            let image = NSImage(systemSymbolName: "wave.3.right.circle.fill", accessibilityDescription: "Motionpaper")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "Motionpaper — \(model.playbackStatus.label)"
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        popover.behavior = .transient
        popover.animates = true
        let hostingController = NSHostingController(
            rootView: MenuBarView(
                model: model,
                openStudio: openStudio,
                showOnboarding: showOnboarding,
                closePopover: { [weak popover] in popover?.performClose(nil) }
            )
        )
        hostingController.sizingOptions = [.preferredContentSize]
        popover.contentViewController = hostingController
        statusObservation = model.$notice.combineLatest(model.$playbackStatus).sink {
            [weak button = item.button] notice, status in
            let symbol: String
            if let notice {
                switch notice.kind {
                case .info: symbol = "info.circle.fill"
                case .warning, .error: symbol = "exclamationmark.triangle.fill"
                }
                button?.toolTip = "Motionpaper — \(notice.title)"
            } else {
                symbol = status.isFailure ? "exclamationmark.triangle.fill" : "wave.3.right.circle.fill"
                button?.toolTip = "Motionpaper — \(status.label)"
            }
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Motionpaper")
            image?.isTemplate = true
            button?.image = image
        }
    }

    @objc private func togglePopover(_ sender: Any?) {
        guard let button = item.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }
}

private extension PlaybackStatus {
    var isFailure: Bool {
        if case .failed = self { return true }
        return false
    }
}
