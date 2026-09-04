import AppKit
import Metal
import MotionpaperCore
import SwiftUI

@main
enum MotionpaperMain {
    @MainActor
    static func main() {
        let arguments = CommandLine.arguments
        if arguments.contains("--self-test") {
            Darwin.exit(SelfTest.run())
        }
        if let path = value(after: "--video-self-test", in: arguments) {
            runAsyncCommand { await SelfTest.runVideo(at: URL(fileURLWithPath: path)) }
        }
        if arguments.contains("--native-aerial-self-test") {
            guard let path = value(after: "--native-aerial-self-test", in: arguments) else {
                fputs("--native-aerial-self-test requires an output directory.\n", stderr)
                Darwin.exit(64)
            }
            runAsyncCommand {
                await SelfTest.runNativeAerial(to: URL(fileURLWithPath: path, isDirectory: true))
            }
        }
        if let path = value(after: "--render-readme-screenshot", in: arguments) {
            runAsyncCommand { await SelfTest.renderScreenshot(to: URL(fileURLWithPath: path)) }
        }

        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.run()
    }

    private static func value(after flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else {
            return nil
        }
        return arguments[index + 1]
    }

    @MainActor
    private static func runAsyncCommand(_ operation: @escaping @MainActor () async -> Int32) -> Never {
        let application = NSApplication.shared
        application.setActivationPolicy(.prohibited)
        var result: Int32 = 1
        Task { @MainActor in
            result = await operation()
            application.stop(nil)
            // `stop` takes effect after the next event is dequeued.
            if let wakeEvent = NSEvent.otherEvent(
                with: .applicationDefined,
                location: .zero,
                modifierFlags: [],
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                subtype: 0,
                data1: 0,
                data2: 0
            ) {
                application.postEvent(wakeEvent, atStart: false)
            }
        }
        application.run()
        Darwin.exit(result)
    }
}

private enum SelfTest {
    static func run() -> Int32 {
        let plan = AspectGeometry.plan(
            sourceSize: CGSize(width: 1920, height: 1080),
            viewportSize: CGSize(width: 1000, height: 1000),
            mode: .fill,
            focalPoint: .center
        )
        guard abs(plan.sourceRect.width - 1080) < 0.001,
            plan.destinationRect == CGRect(x: 0, y: 0, width: 1000, height: 1000),
            WallpaperItem.builtIns.count == 3,
            MTLCreateSystemDefaultDevice() != nil
        else {
            fputs("Motionpaper self-test failed.\n", stderr)
            return 1
        }
        print("Motionpaper self-test passed (model, crop geometry, Metal).")
        return 0
    }

    @MainActor
    static func runVideo(at url: URL) async -> Int32 {
        do {
            let access = ResolvedFile(url: url.standardizedFileURL, isStale: false)
            let source = try await SharedVideoSource.prepare(fileAccess: access)
            source.setPlayback(active: true, rate: 1)
            defer { source.setPlayback(active: false, rate: 1) }

            let deadline = Date().addingTimeInterval(5)
            while Date() < deadline {
                try await Task.sleep(nanoseconds: 50_000_000)
                if source.currentPixelBuffer() != nil {
                    print(
                        "Motionpaper video self-test passed (\(Int(source.displaySize.width))×\(Int(source.displaySize.height)), \(String(format: "%.2f", source.nominalFrameRate)) fps, video-only decode)."
                    )
                    return 0
                }
            }
            fputs("Motionpaper video self-test failed: no decoded frame arrived.\n", stderr)
        } catch {
            fputs("Motionpaper video self-test failed: \(error.localizedDescription)\n", stderr)
        }
        return 1
    }

    @MainActor
    static func runNativeAerial(to directoryURL: URL) async -> Int32 {
        do {
            guard let aurora = WallpaperItem.builtIns.first(where: { $0.id == WallpaperItem.auroraID }) else {
                fputs("Motionpaper native Aerial self-test failed: Aurora is unavailable.\n", stderr)
                return 1
            }
            let prepared = try await AerialMediaPreparer.prepare(
                item: aurora,
                in: directoryURL.standardizedFileURL,
                configuration: .validation()
            )
            let report = try await AerialMediaValidator.validate(
                videoURL: prepared.videoURL,
                previewURL: prepared.previewURL,
                maximumLongEdge: 320
            )
            print("Motionpaper native Aerial self-test passed.")
            print("movie=\(prepared.videoURL.path)")
            print("preview=\(prepared.previewURL.path)")
            print(
                "video=\(report.pixelWidth)x\(report.pixelHeight) "
                    + "duration=\(String(format: "%.3f", report.duration))s "
                    + "fps=\(String(format: "%.3f", report.nominalFrameRate)) "
                    + "samples=\(report.videoSampleCount) "
                    + "max-keyframe-interval=\(String(format: "%.3f", report.maximumKeyFrameInterval))s "
                    + "temporal-levels=0...\(report.maximumTemporalLevel) "
                    + "sub-layer-access=\(report.hasTemporalSubLayerAccess)"
            )
            return 0
        } catch {
            fputs("Motionpaper native Aerial self-test failed: \(error.localizedDescription)\n", stderr)
            return 1
        }
    }

    @MainActor
    static func renderScreenshot(to url: URL) async -> Int32 {
        let temporaryState = FileManager.default.temporaryDirectory
            .appendingPathComponent("Motionpaper-Screenshot-\(UUID().uuidString)", isDirectory: true)
        let store = StateStore(directoryURL: temporaryState)
        try? store.save(PersistedState(didCompleteOnboarding: true))
        let model = AppModel(store: store, initialPlaybackStatus: .playing)
        model.selectedSection = .library

        let size = CGSize(width: 1_080, height: 700)
        let rootView = StudioView(model: model, showOnboarding: {})
            .environment(\.controlActiveState, .key)
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.frame = CGRect(origin: .zero, size: size)
        hostingView.appearance = NSAppearance(named: .darkAqua)

        let window = NSWindow(
            contentRect: hostingView.bounds,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = hostingView
        window.setFrameOrigin(CGPoint(x: -20_000, y: -20_000))
        window.orderFrontRegardless()
        try? await Task.sleep(nanoseconds: 750_000_000)
        hostingView.layoutSubtreeIfNeeded()
        hostingView.displayIfNeeded()

        defer {
            window.close()
            try? FileManager.default.removeItem(at: temporaryState)
        }
        guard let bitmap = hostingView.bitmapImageRepForCachingDisplay(in: hostingView.bounds) else {
            fputs("Could not allocate the README screenshot bitmap.\n", stderr)
            return 1
        }
        hostingView.cacheDisplay(in: hostingView.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            fputs("Could not encode the README screenshot.\n", stderr)
            return 1
        }

        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            print("Rendered README screenshot: \(url.path)")
            return 0
        } catch {
            fputs("Could not write the README screenshot: \(error.localizedDescription)\n", stderr)
            return 1
        }
    }

}
