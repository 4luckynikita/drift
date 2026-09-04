import AppKit
import SwiftUI

@MainActor
final class StatusBarController: NSObject {
    private let item: NSStatusItem
    private let popover = NSPopover()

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
        popover.contentSize = NSSize(width: 350, height: 520)
        popover.contentViewController = NSHostingController(
            rootView: MenuBarView(
                model: model,
                openStudio: openStudio,
                showOnboarding: showOnboarding,
                closePopover: { [weak popover] in popover?.performClose(nil) }
            )
        )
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
