import AppKit
import Metal
import MotionpaperCore
import QuartzCore
import ScreenCaptureKit
import SwiftUI

@main
enum MotionpaperMain {
    @MainActor
    static func main() {
        let arguments = CommandLine.arguments
        if arguments.contains("--self-test") {
            Darwin.exit(SelfTest.run())
        }
        if arguments.contains("--benchmark-gradients") {
            Darwin.exit(ProceduralRenderBenchmark.run())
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
        if arguments.contains("--render-gradient-editor-screenshot") {
            guard let path = value(after: "--render-gradient-editor-screenshot", in: arguments) else {
                fputs("--render-gradient-editor-screenshot requires an output path.\n", stderr)
                Darwin.exit(64)
            }
            runAsyncCommand {
                await SelfTest.renderGradientEditorScreenshot(to: URL(fileURLWithPath: path))
            }
        }
        if arguments.contains("--render-dark-presets-screenshot") {
            guard let path = value(after: "--render-dark-presets-screenshot", in: arguments) else {
                fputs("--render-dark-presets-screenshot requires an output path.\n", stderr)
                Darwin.exit(64)
            }
            runAsyncCommand {
                await SelfTest.renderDarkPresetsScreenshot(to: URL(fileURLWithPath: path))
            }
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
            WallpaperItem.builtIns.count == ProceduralScene.allCases.count,
            zip(WallpaperItem.builtIns, ProceduralScene.allCases).allSatisfy({ item, scene in
                item.id == scene.wallpaperID && item.source == .procedural(scene)
            }),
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
            guard
                let aurora = WallpaperItem.builtIns.first(where: { $0.id == WallpaperItem.auroraID }),
                let blackGlass = WallpaperItem.builtIns.first(where: {
                    $0.id == WallpaperItem.blackGlassID
                })
            else {
                fputs("Motionpaper native Aerial self-test failed: a built-in is unavailable.\n", stderr)
                return 1
            }

            var slowDefinition = ProceduralScene.aurora.definition
            slowDefinition.fields = [slowDefinition.fields[0]]
            slowDefinition.motionSpeed = 0.25
            slowDefinition.motionSeed = 17

            var fastDefinition = ProceduralScene.tide.definition
            var fastFields: [ProceduralGradientField] = []
            for index in 0..<8 {
                let red = Double(index) / 8
                let green = 0.25 + Double(index % 3) * 0.2
                let blue = 1 - Double(index) / 10
                let strength = 0.48 + Double(index % 4) * 0.12
                let spread = 0.7 + Double(index % 4) * 0.25
                fastFields.append(
                    ProceduralGradientField(
                        color: ProceduralRGBA(
                            red: red,
                            green: green,
                            blue: blue,
                            alpha: 1
                        ),
                        strength: strength,
                        spread: spread
                    )
                )
            }
            fastDefinition.fields = fastFields
            fastDefinition.motionSpeed = 3
            fastDefinition.motionSeed = 0xC0FFEE

            var equivalentAurora = ProceduralScene.aurora.definition
            equivalentAurora.fields = equivalentAurora.fields.map { field in
                var field = field
                field.id = UUID()
                return field
            }

            let cases: [(String, WallpaperItem, AerialMediaPreparationConfiguration, Bool)] = [
                ("built-in", aurora, .validation(duration: 0.5), true),
                // Same pixels/configuration under a different item identity must
                // consume the validated process-local derivative, not encode a
                // second movie for the compatibility companion.
                (
                    "built-in-reuse",
                    WallpaperItem(
                        title: "Renamed Aurora",
                        source: .customGradient(equivalentAurora)
                    ),
                    .validation(duration: 0.5),
                    false
                ),
                ("dark-built-in", blackGlass, .validation(duration: 0.5), true),
                (
                    "custom-slow-1-field",
                    WallpaperItem(title: "Slow Field", source: .customGradient(slowDefinition)),
                    .validation(duration: 0.5),
                    true
                ),
                (
                    "custom-fast-8-fields",
                    WallpaperItem(title: "Fast Fields", source: .customGradient(fastDefinition)),
                    .validation(duration: 1),
                    true
                ),
            ]

            for (name, item, configuration, expectsEncoding) in cases {
                let caseDirectory = directoryURL.standardizedFileURL.appendingPathComponent(
                    name,
                    isDirectory: true
                )
                let phases = AerialPreparationPhaseRecorder()
                let prepared = try await AerialMediaPreparer.prepare(
                    item: item,
                    in: caseDirectory,
                    configuration: configuration,
                    progress: { phases.record($0.phase) }
                )
                let report = try await AerialMediaValidator.validate(
                    videoURL: prepared.videoURL,
                    previewURL: prepared.previewURL,
                    maximumLongEdge: configuration.maximumLongEdge
                )
                guard let definition = item.source.proceduralDefinition else {
                    fputs("Motionpaper native Aerial self-test failed: missing procedural definition.\n", stderr)
                    return 1
                }
                let expectedDuration = configuration.proceduralDuration / definition.motionSpeed
                let frameTolerance = 1 / Double(configuration.proceduralFrameRate) + 0.001
                guard abs(report.duration - expectedDuration) <= frameTolerance,
                    report.videoSampleCount >= 2,
                    report.maximumTemporalLevel >= 1,
                    report.hasTemporalSubLayerAccess,
                    phases.contains(.encoding) == expectsEncoding
                else {
                    fputs(
                        "Motionpaper native Aerial self-test failed: \(name) timing/profile mismatch.\n",
                        stderr
                    )
                    return 1
                }
                print(
                    "\(name): \(report.pixelWidth)x\(report.pixelHeight), "
                        + "\(String(format: "%.3f", report.duration))s, "
                        + "\(report.videoSampleCount) samples"
                )
            }
            print(
                "Motionpaper native Aerial self-test passed (color/dark built-ins and custom extremes)."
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
        defer { try? FileManager.default.removeItem(at: temporaryState) }
        let store = StateStore(directoryURL: temporaryState)
        try? store.save(
            PersistedState(
                globalAssignment: DisplayAssignment(wallpaperID: WallpaperItem.obsidianID),
                didCompleteOnboarding: true
            )
        )
        let model = AppModel(store: store, initialPlaybackStatus: .playing)
        model.selectedSection = .library
        model.selectedWallpaperID = WallpaperItem.obsidianID

        let rootView = StudioView(model: model, showOnboarding: {})
            .environment(\.controlActiveState, .key)
        return await captureScreenshot(
            rootView,
            size: CGSize(width: 1_080, height: 700),
            to: url,
            label: "README"
        )
    }

    @MainActor
    static func renderGradientEditorScreenshot(to url: URL) async -> Int32 {
        let configuration = GradientEditorConfiguration(
            replacingItemID: nil,
            title: "Prism Drift",
            definition: showcaseGradientDefinition,
            originLabel: "Four-field custom gradient · created locally",
            honorReduceMotion: false
        )
        let rootView = GradientEditorView(configuration: configuration) { _, _, _ in }
            .environment(\.controlActiveState, .key)
        return await captureScreenshot(
            rootView,
            size: CGSize(width: 1_120, height: 800),
            to: url,
            label: "Gradient editor",
            animationLeadIn: 2.75
        )
    }

    @MainActor
    static func renderDarkPresetsScreenshot(to url: URL) async -> Int32 {
        let rootView = DarkPresetGalleryView()
            .environment(\.controlActiveState, .key)
        return await captureScreenshot(
            rootView,
            size: CGSize(width: 1_200, height: 800),
            to: url,
            label: "Dark presets",
            animationLeadIn: 2.75
        )
    }

    private static var showcaseGradientDefinition: ProceduralGradientDefinition {
        ProceduralGradientDefinition(
            background: ProceduralRGBA(
                red: 0.012,
                green: 0.020,
                blue: 0.070,
                alpha: 1
            ),
            fields: [
                ProceduralGradientField(
                    id: UUID(uuidString: "52D67288-37F4-4E70-A69E-000000000001")!,
                    color: ProceduralRGBA(
                        red: 0.36,
                        green: 0.07,
                        blue: 0.92,
                        alpha: 1
                    ),
                    strength: 0.52,
                    spread: 0.82
                ),
                ProceduralGradientField(
                    id: UUID(uuidString: "52D67288-37F4-4E70-A69E-000000000002")!,
                    color: ProceduralRGBA(
                        red: 0,
                        green: 0.62,
                        blue: 1,
                        alpha: 1
                    ),
                    strength: 0.62,
                    spread: 0.84
                ),
                ProceduralGradientField(
                    id: UUID(uuidString: "52D67288-37F4-4E70-A69E-000000000003")!,
                    color: ProceduralRGBA(
                        red: 1,
                        green: 0.17,
                        blue: 0.32,
                        alpha: 1
                    ),
                    strength: 0.48,
                    spread: 0.82
                ),
                ProceduralGradientField(
                    id: UUID(uuidString: "52D67288-37F4-4E70-A69E-000000000004")!,
                    color: ProceduralRGBA(
                        red: 1,
                        green: 0.50,
                        blue: 0.06,
                        alpha: 1
                    ),
                    strength: 0.50,
                    spread: 0.80
                ),
            ],
            motionSpeed: 0.90,
            motionAmount: 1.05,
            fieldScale: 0.90,
            motionSeed: 0
        )
    }

    @MainActor
    private static func captureScreenshot<Content: View>(
        _ rootView: Content,
        size: CGSize,
        to url: URL,
        label: String,
        animationLeadIn: TimeInterval = 0
    ) async -> Int32 {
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
        // SwiftUI and layer-backed AppKit views may resolve geometry against
        // their containing screen. A far-offscreen origin can therefore leak
        // into cacheDisplay and clip/offset most of the rendered hierarchy.
        // This developer-only command uses a valid screen coordinate; the app
        // still has a prohibited activation policy and never takes focus.
        window.center()
        window.orderFrontRegardless()
        defer { window.close() }

        let discoveryDeadline = Date().addingTimeInterval(3)
        var visibleRenderers: [WallpaperRenderView] = []
        repeat {
            hostingView.layoutSubtreeIfNeeded()
            hostingView.displayIfNeeded()
            visibleRenderers = descendantRenderers(in: hostingView).filter {
                $0.bounds.width > 1 && $0.bounds.height > 1
            }
            if !visibleRenderers.isEmpty { break }
            try? await Task.sleep(nanoseconds: 50_000_000)
        } while Date() < discoveryDeadline

        guard !visibleRenderers.isEmpty else {
            fputs("\(label) screenshot failed: no procedural preview was laid out.\n", stderr)
            return 1
        }

        if animationLeadIn > 0 {
            hostingView.displayIfNeeded()
            window.displayIfNeeded()
            CATransaction.flush()
            try? await Task.sleep(
                nanoseconds: UInt64((animationLeadIn * 1_000_000_000).rounded())
            )
        }

        let freezeHostTime = CACurrentMediaTime()
        let previewDeadline = Date().addingTimeInterval(3)
        repeat {
            hostingView.layoutSubtreeIfNeeded()
            hostingView.displayIfNeeded()
            visibleRenderers = descendantRenderers(in: hostingView).filter {
                $0.bounds.width > 1 && $0.bounds.height > 1
            }
            // Documentation captures are intentionally still. CAMetalLayer contents are
            // not guaranteed to participate in AppKit's offscreen cacheDisplay,
            // so explicitly request each renderer's exact one-frame CGImage
            // presentation even when that preview normally animates.
            for renderer in visibleRenderers {
                renderer.setAnimation(
                    active: false,
                    frameRateLimit: 1,
                    playbackRate: 1,
                    hostTime: freezeHostTime
                )
            }
            if !visibleRenderers.isEmpty,
                visibleRenderers.allSatisfy({
                    $0.hasPausedSnapshot && $0.pausedSnapshotHasColorVariation
                })
            {
                break
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        } while Date() < previewDeadline

        guard !visibleRenderers.isEmpty,
            visibleRenderers.allSatisfy({
                $0.hasPausedSnapshot && $0.pausedSnapshotHasColorVariation
            })
        else {
            fputs("\(label) screenshot failed: a procedural preview was blank.\n", stderr)
            return 1
        }

        hostingView.displayIfNeeded()
        window.displayIfNeeded()
        CATransaction.flush()
        try? await Task.sleep(nanoseconds: 100_000_000)

        // `cacheDisplay` does not faithfully composite SwiftUI's layer tree or
        // CAMetal-backed descendants on every macOS release. Capture this
        // process's real, on-screen borderless window after the exact paused
        // snapshots have been flushed through AppKit instead.
        let bitmap: NSBitmapImageRep
        do {
            bitmap = try await ScreenshotWindowCapture.bitmap(of: window)
        } catch {
            fputs(
                "Could not capture the \(label.lowercased()) screenshot window: \(error.localizedDescription)\n",
                stderr
            )
            return 1
        }
        guard
            screenshotPixelsAreValid(
                bitmap,
                renderers: visibleRenderers,
                rootView: hostingView
            )
        else {
            if let failedData = bitmap.representation(using: .png, properties: [:]) {
                try? failedData.write(
                    to: FileManager.default.temporaryDirectory.appendingPathComponent(
                        "Motionpaper-Failed-Screenshot.png"
                    ),
                    options: .atomic
                )
            }
            fputs(
                "\(label) screenshot failed: the final AppKit bitmap was clipped or contained a flat procedural preview.\n",
                stderr
            )
            return 1
        }
        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            fputs("Could not encode the \(label.lowercased()) screenshot.\n", stderr)
            return 1
        }

        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            print("Rendered \(label.lowercased()) screenshot: \(url.path)")
            return 0
        } catch {
            fputs(
                "Could not write the \(label.lowercased()) screenshot: \(error.localizedDescription)\n",
                stderr
            )
            return 1
        }
    }

    @MainActor
    private static func descendantRenderers(in view: NSView) -> [WallpaperRenderView] {
        var result: [WallpaperRenderView] = []
        if let renderer = view as? WallpaperRenderView {
            result.append(renderer)
        }
        for subview in view.subviews {
            result.append(contentsOf: descendantRenderers(in: subview))
        }
        return result
    }

    @MainActor
    private static func screenshotPixelsAreValid(
        _ bitmap: NSBitmapImageRep,
        renderers: [WallpaperRenderView],
        rootView: NSView
    ) -> Bool {
        guard bitmap.pixelsWide > 1, bitmap.pixelsHigh > 1,
            rootView.bounds.width > 1, rootView.bounds.height > 1
        else { return false }

        // The app background is opaque edge to edge. Sampling the whole output
        // catches the historical far-offscreen-window failure, where most of
        // the PNG was transparent and the UI was shifted into one corner.
        var opaqueSamples = 0
        var coverageSamples = 0
        for yStep in 0...6 {
            for xStep in 0...8 {
                // A desktop-independent ScreenCaptureKit image can retain a
                // one-pixel transparent fringe around a borderless window.
                // Sample evenly through the interior instead of treating that
                // compositor edge as clipped application content.
                let x = min(
                    bitmap.pixelsWide - 1,
                    bitmap.pixelsWide * (xStep * 2 + 1) / 18
                )
                let y = min(
                    bitmap.pixelsHigh - 1,
                    bitmap.pixelsHigh * (yStep * 2 + 1) / 14
                )
                coverageSamples += 1
                if let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                    color.alphaComponent >= 0.95
                {
                    opaqueSamples += 1
                }
            }
        }
        guard opaqueSamples >= coverageSamples * 9 / 10 else {
            fputs(
                "README screenshot coverage audit failed: \(opaqueSamples)/\(coverageSamples) "
                    + "samples were opaque.\n",
                stderr
            )
            return false
        }

        let rootBounds = rootView.bounds
        let scaleX = CGFloat(bitmap.pixelsWide) / rootBounds.width
        let scaleY = CGFloat(bitmap.pixelsHigh) / rootBounds.height
        return renderers.allSatisfy { renderer in
            let requiredChannelSeparation: CGFloat
            switch renderer.renderSource {
            case .procedural(let definition):
                let background = definition.background
                let backgroundSeparation =
                    max(background.red, background.green, background.blue)
                    - min(background.red, background.green, background.blue)
                let fieldSeparation =
                    definition.fields.map { field in
                        let color = field.color
                        return
                            (max(color.red, color.green, color.blue)
                            - min(color.red, color.green, color.blue))
                            * color.alpha * field.strength
                    }.max() ?? 0
                let designedSeparation = max(backgroundSeparation, fieldSeparation)
                requiredChannelSeparation =
                    designedSeparation < 0.04
                    ? 0
                    : min(0.08, CGFloat(designedSeparation * 0.35))
            case .video:
                requiredChannelSeparation = 0
            }

            let rect = renderer.convert(renderer.bounds, to: rootView)
                .intersection(rootView.bounds)
            guard rect.width > 1, rect.height > 1 else { return false }

            func gradientPixelAudit(flipY: Bool) -> (
                valid: Bool, luminanceRange: CGFloat, channelSeparation: CGFloat, samples: Int
            ) {
                var minimumLuminance = CGFloat.greatestFiniteMagnitude
                var maximumLuminance = -CGFloat.greatestFiniteMagnitude
                var maximumChannelSeparation: CGFloat = 0
                var samples = 0
                for yStep in 1...7 {
                    for xStep in 1...7 {
                        let pointX = rect.minX + rect.width * CGFloat(xStep) / 8
                        let pointY = rect.minY + rect.height * CGFloat(yStep) / 8
                        let pixelX = min(
                            bitmap.pixelsWide - 1,
                            max(0, Int((pointX - rootBounds.minX) * scaleX))
                        )
                        let rootPixelY = (pointY - rootBounds.minY) * scaleY
                        let pixelY = min(
                            bitmap.pixelsHigh - 1,
                            max(
                                0,
                                flipY
                                    ? bitmap.pixelsHigh - 1 - Int(rootPixelY)
                                    : Int(rootPixelY)
                            )
                        )
                        guard
                            let color = bitmap.colorAt(x: pixelX, y: pixelY)?.usingColorSpace(
                                .sRGB
                            ),
                            color.alphaComponent >= 0.9
                        else { continue }
                        let red = color.redComponent
                        let green = color.greenComponent
                        let blue = color.blueComponent
                        let luminance = red * 0.2126 + green * 0.7152 + blue * 0.0722
                        minimumLuminance = min(minimumLuminance, luminance)
                        maximumLuminance = max(maximumLuminance, luminance)
                        maximumChannelSeparation = max(
                            maximumChannelSeparation,
                            max(red, green, blue) - min(red, green, blue)
                        )
                        samples += 1
                    }
                }
                let luminanceRange = maximumLuminance - minimumLuminance
                return (
                    samples >= 24
                        && luminanceRange >= 0.04
                        && maximumChannelSeparation >= requiredChannelSeparation,
                    luminanceRange,
                    maximumChannelSeparation,
                    samples
                )
            }
            // ScreenCaptureKit and NSBitmapImageRep expose opposite row origins
            // on some SDK/OS combinations. Validate the renderer's exact root
            // rect under both conventions; global coverage above still catches
            // any actual offset or clipping.
            let direct = gradientPixelAudit(flipY: false)
            let flipped = gradientPixelAudit(flipY: true)
            if !direct.valid && !flipped.valid {
                fputs(
                    "README screenshot renderer audit failed for \(NSStringFromRect(rect)): "
                        + "required color=\(requiredChannelSeparation), "
                        + "direct range=\(direct.luminanceRange), color=\(direct.channelSeparation), "
                        + "samples=\(direct.samples); flipped range=\(flipped.luminanceRange), "
                        + "color=\(flipped.channelSeparation), samples=\(flipped.samples).\n",
                    stderr
                )
            }
            return direct.valid || flipped.valid
        }
    }

}

private struct DarkPresetGalleryView: View {
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 18), count: 3)

    var body: some View {
        ZStack {
            MotionBackground()
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("THE DARK COLLECTION")
                        .font(.caption.weight(.bold))
                        .tracking(1.4)
                        .foregroundStyle(MotionpaperStyle.accent)
                    Text("Low light. Full motion.")
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                    Text("Six built-in gradients, each ready to use or make your own.")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }

                LazyVGrid(columns: columns, spacing: 18) {
                    ForEach(ProceduralScene.darkCollection) { scene in
                        VStack(alignment: .leading, spacing: 0) {
                            GradientArtwork(
                                definition: scene.definition,
                                honorReduceMotion: false
                            )
                            .aspectRatio(16 / 9, contentMode: .fit)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(scene.name)
                                    .font(.headline)
                                Text(scene.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .padding(13)
                        }
                        .background(MotionpaperStyle.panel)
                        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 15, style: .continuous)
                                .stroke(MotionpaperStyle.border, lineWidth: 1)
                        }
                    }
                }
            }
            .padding(32)
        }
        .preferredColorScheme(.dark)
    }
}

enum ScreenshotWindowCapture {
    enum CaptureError: LocalizedError {
        case unsupported
        case windowUnavailable

        var errorDescription: String? {
            switch self {
            case .unsupported:
                "The screenshot command requires macOS 14.4 or newer."
            case .windowUnavailable:
                "ScreenCaptureKit did not publish Motionpaper's window."
            }
        }
    }

    @MainActor
    static func bitmap(of window: NSWindow) async throws -> NSBitmapImageRep {
        guard #available(macOS 14.4, *) else { throw CaptureError.unsupported }
        let content = try await SCShareableContent.currentProcess
        guard
            let shareableWindow = content.windows.first(where: {
                $0.windowID == CGWindowID(window.windowNumber)
            })
        else { throw CaptureError.windowUnavailable }

        let filter = SCContentFilter(desktopIndependentWindow: shareableWindow)
        let configuration = SCStreamConfiguration()
        configuration.width = max(1, Int(window.contentLayoutRect.width.rounded()))
        configuration.height = max(1, Int(window.contentLayoutRect.height.rounded()))
        configuration.showsCursor = false
        configuration.ignoreShadowsSingleWindow = true
        let image = try await SCScreenshotManager.captureImage(
            contentFilter: filter,
            configuration: configuration
        )
        return NSBitmapImageRep(cgImage: image)
    }
}

private final class AerialPreparationPhaseRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var phases: Set<AerialMediaPreparationPhase> = []

    func record(_ phase: AerialMediaPreparationPhase) {
        lock.lock()
        phases.insert(phase)
        lock.unlock()
    }

    func contains(_ phase: AerialMediaPreparationPhase) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return phases.contains(phase)
    }
}
