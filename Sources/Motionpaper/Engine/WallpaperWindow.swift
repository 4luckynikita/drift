import AppKit
import CoreGraphics
import MotionpaperCore

struct DisplaySnapshot: Identifiable, Equatable {
    let id: String
    let displayID: CGDirectDisplayID
    let name: String
    let frame: CGRect
    let pixelSize: CGSize
    let maximumFramesPerSecond: Int
    let isMain: Bool
}

final class WallpaperWindow: NSWindow {
    let displayID: String
    let renderer: WallpaperRenderView
    var renderedWallpaperID: UUID?

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(screen: NSScreen, identity: String) {
        displayID = identity
        renderer = WallpaperRenderView(
            frame: CGRect(origin: .zero, size: screen.frame.size),
            maximumFramesPerSecond: screen.maximumFramesPerSecond
        )
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        contentView = renderer
        setFrame(screen.frame, display: true)
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        backgroundColor = .black
        isOpaque = true
        hasShadow = false
        ignoresMouseEvents = true
        acceptsMouseMovedEvents = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
        sharingType = .readOnly
        isExcludedFromWindowsMenu = true
        setAccessibilityElement(false)
    }

    func attach(to screen: NSScreen) {
        setFrame(screen.frame, display: true)
        renderer.preferredFramesPerSecond = max(30, screen.maximumFramesPerSecond)
        orderFrontRegardless()
    }
}

extension NSScreen {
    var motionpaperDisplayID: CGDirectDisplayID? {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }

    var motionpaperIdentity: String? {
        guard let displayID = motionpaperDisplayID,
            let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue()
        else { return nil }
        return CFUUIDCreateString(nil, uuid) as String
    }

    var motionpaperSnapshot: DisplaySnapshot? {
        guard let displayID = motionpaperDisplayID, let identity = motionpaperIdentity else { return nil }
        let pixelWidth = CGDisplayPixelsWide(displayID)
        let pixelHeight = CGDisplayPixelsHigh(displayID)
        return DisplaySnapshot(
            id: identity,
            displayID: displayID,
            name: localizedName,
            frame: frame,
            pixelSize: CGSize(width: pixelWidth, height: pixelHeight),
            maximumFramesPerSecond: maximumFramesPerSecond,
            isMain: self == NSScreen.main
        )
    }
}
