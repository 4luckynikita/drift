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
            button.image = Self.menuBarImage(Self.idleSymbol)
            button.toolTip = "Drift — \(model.playbackStatus.label)"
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
                button?.toolTip = "Drift — \(notice.title)"
            } else {
                symbol = status.isFailure ? "exclamationmark.triangle.fill" : Self.idleSymbol
                button?.toolTip = "Drift — \(status.label)"
            }
            button?.image = Self.menuBarImage(symbol)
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

    private static let idleSymbol = "drift.dunes"

    /// The app icon in miniature: three stacked dunes in a rounded tile, as a template image.
    private static let dunesImage: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            let tile = NSBezierPath(
                roundedRect: NSRect(x: 2, y: 2, width: 14, height: 14), xRadius: 3.5, yRadius: 3.5)
            NSGraphicsContext.saveGraphicsState()
            tile.addClip()
            for (top, alpha) in [(CGFloat(7.5), 0.35), (10.3, 0.65), (13, 1.0)] {
                let dune = NSBezierPath()
                dune.move(to: NSPoint(x: 2, y: top + 0.8))
                dune.curve(
                    to: NSPoint(x: 16, y: top - 0.4),
                    controlPoint1: NSPoint(x: 6.5, y: top - 1.6),
                    controlPoint2: NSPoint(x: 10.5, y: top + 2.2))
                dune.line(to: NSPoint(x: 16, y: 16))
                dune.line(to: NSPoint(x: 2, y: 16))
                dune.close()
                NSColor.black.withAlphaComponent(alpha).setFill()
                dune.fill()
            }
            NSGraphicsContext.restoreGraphicsState()
            tile.lineWidth = 1.3
            NSColor.black.setStroke()
            tile.stroke()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Drift"
        return image
    }()

    /// Menu bar symbols at the size system status items use; the default
    /// configuration renders noticeably smaller than its neighbors.
    private static func menuBarImage(_ symbol: String) -> NSImage? {
        if symbol == idleSymbol { return dunesImage }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Drift")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
        image?.isTemplate = true
        return image
    }
}

private extension PlaybackStatus {
    var isFailure: Bool {
        if case .failed = self { return true }
        return false
    }

}
