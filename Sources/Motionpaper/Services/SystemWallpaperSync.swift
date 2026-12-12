import AVFoundation
import AppKit
import CoreImage
import ImageIO
import MotionpaperCore
import UniformTypeIdentifiers

/// Keeps the Mac's own wallpaper set to a still frame of each display's
/// Motionpaper wallpaper. Tahoe draws the system wallpaper behind the lock
/// screen, so this is what people see when they lock, using only public API.
@MainActor
final class SystemWallpaperSync {
    struct Target {
        var screen: NSScreen
        var displayID: String
        var item: WallpaperItem
        var assignment: DisplayAssignment
    }

    private let directory: URL
    /// Checked again right before each wallpaper is set, so a slow render
    /// can't land on top of something that took over meanwhile.
    private let isAllowed: @MainActor () -> Bool
    private var pending: Task<Void, Never>?
    private var appliedSignatures: [String: String] = [:]

    init(directory: URL, isAllowed: @escaping @MainActor () -> Bool) {
        self.directory = directory
        self.isAllowed = isAllowed
    }

    /// Debounced so dragging a focal point or zoom slider renders once, after
    /// the change settles.
    func update(_ targets: [Target]) {
        pending?.cancel()
        let changed = targets.filter { appliedSignatures[$0.displayID] != Self.signature(for: $0) }
        guard !changed.isEmpty else { return }
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            await self?.apply(changed)
        }
    }

    /// Stops pending work and forgets what was applied, so turning the
    /// setting back on always sets the wallpaper again.
    func stop() {
        pending?.cancel()
        pending = nil
        appliedSignatures.removeAll()
    }

    private func apply(_ targets: [Target]) async {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for target in targets {
            let scale = target.screen.backingScaleFactor
            let size = CGSize(
                width: (target.screen.frame.width * scale).rounded(),
                height: (target.screen.frame.height * scale).rounded())
            // macOS caches wallpapers by URL, so every still gets a new name.
            let url = directory.appendingPathComponent("\(target.displayID)-\(UUID().uuidString).png")
            let source = target.item.source
            let assignment = target.assignment
            let rendered = await Task.detached(priority: .utility) {
                (try? await Self.renderStill(source: source, assignment: assignment, size: size, to: url)) != nil
            }.value
            guard rendered, !Task.isCancelled, isAllowed() else {
                try? FileManager.default.removeItem(at: url)
                continue
            }
            do {
                try NSWorkspace.shared.setDesktopImageURL(
                    url, for: target.screen,
                    options: [
                        .imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue,
                        .allowClipping: true,
                    ])
                appliedSignatures[target.displayID] = Self.signature(for: target)
                removeStills(for: target.displayID, keeping: url)
            } catch {
                try? FileManager.default.removeItem(at: url)
                DiagnosticsLog.shared.record(
                    "warning", "Could not set the system wallpaper: \(error.localizedDescription)")
            }
        }
    }

    private func removeStills(for displayID: String, keeping kept: URL) {
        let files =
            (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.lastPathComponent.hasPrefix(displayID + "-") && file != kept {
            try? FileManager.default.removeItem(at: file)
        }
    }

    private static func signature(for target: Target) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let source = (try? encoder.encode(target.item.source)) ?? Data()
        let assignment = (try? encoder.encode(target.assignment)) ?? Data()
        let size = target.screen.frame.size
        return
            "\(source.base64EncodedString())|\(assignment.base64EncodedString())|\(size)|\(target.screen.backingScaleFactor)"
    }

    /// Phase zero matches the screen saver's first frame, so locking and the
    /// saver starting show the same picture.
    nonisolated private static func renderStill(
        source: WallpaperSource, assignment: DisplayAssignment, size: CGSize, to url: URL
    ) async throws {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let fitBackground = CIColor(hex: assignment.fitBackgroundHex)
        let prepared: CIImage
        if let definition = source.proceduralDefinition {
            prepared = WallpaperRenderView.dithered(
                try ProceduralSceneImageRenderer.preparedImage(
                    definition: definition,
                    phase: 0,
                    viewport: size,
                    scaleMode: assignment.scaleMode,
                    focalPoint: assignment.focalPoint,
                    zoom: assignment.zoom,
                    fitBackground: fitBackground
                ))
        } else if case .video(let reference) = source {
            let access = BookmarkAccess.resolve(reference)
            defer { withExtendedLifetime(access) {} }
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: access.url))
            generator.appliesPreferredTrackTransform = true
            let frame = CIImage(cgImage: try await generator.image(at: .zero).image)
            prepared = try ProceduralSceneImageRenderer.placed(
                frame, sourceSize: frame.extent.size, viewport: size, scaleMode: assignment.scaleMode,
                focalPoint: assignment.focalPoint, zoom: assignment.zoom, fitBackground: fitBackground)
        } else {
            throw CocoaError(.fileReadUnknown)
        }
        guard
            let image = CIContext(options: [.cacheIntermediates: false]).createCGImage(
                prepared, from: CGRect(origin: .zero, size: size), format: .RGBA8, colorSpace: colorSpace)
        else { throw CocoaError(.fileWriteUnknown) }

        guard
            let destination = CGImageDestinationCreateWithURL(
                url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }
}
