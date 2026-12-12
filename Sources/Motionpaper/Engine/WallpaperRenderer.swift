import CoreImage
import MetalKit
import MotionpaperCore
import QuartzCore

enum ActiveRenderSource {
    case procedural(ProceduralGradientDefinition)
    case video(SharedVideoSource)

    /// A procedural field with no motion or no visible glows is a genuinely
    /// static image. Keeping MTKView's display link alive for it would spend a
    /// full display-rate render loop producing identical pixels.
    var requiresContinuousFrames: Bool {
        switch self {
        case .procedural(let definition):
            definition.motionAmount > 0.0001
                && definition.fields.contains {
                    $0.strength * $0.color.alpha > 0.0001
                }
        case .video:
            true
        }
    }
}

/// Renders decoded videos and canonical built-in scenes into the view's Metal
/// drawable. A lightweight Core Animation scene covers startup and video-loading
/// gaps until the first real frame is ready.
final class WallpaperRenderView: MTKView, MTKViewDelegate {
    private static let proceduralEpoch = CACurrentMediaTime()
    private static let maximumProceduralDrawableLongEdge = max(
        ProceduralSceneGeometry.canonicalSize.width,
        ProceduralSceneGeometry.canonicalSize.height
    )

    private let commandQueue: MTLCommandQueue
    private let coreImageContext: CIContext
    private let proceduralWorkspace = ProceduralSceneRenderWorkspace()
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private let ambientLayer = CALayer()
    private let pausedSnapshotView = PausedSnapshotView()
    private var glowLayers: [CAGradientLayer] = []
    private let shadeLayer = CAGradientLayer()
    private var ambientIsPaused = false
    private var proceduralElapsedAtAnchor = 0.0
    private var proceduralAnchorHostTime = WallpaperRenderView.proceduralEpoch
    private var proceduralPlaybackRate = 1.0
    private var proceduralClockIsRunning = true
    private var oneFrameRequestIsScheduled = false
    private var requestedAnimationActive = false
    private var pausedSnapshotImage: CGImage?
    private var configurationDeferralDepth = 0
    private var hasDeferredFrameRequest = false

    /// Used by the deterministic screenshot command to verify that a paused,
    /// offscreen SwiftUI preview has produced canonical pixels without relying
    /// on CAMetalLayer readback support.
    private(set) var hasPausedSnapshot = false
    var pausedSnapshotHasColorVariation: Bool {
        guard let image = pausedSnapshotImage,
            let data = image.dataProvider?.data,
            let bytes = CFDataGetBytePtr(data),
            image.bitsPerPixel >= 32,
            image.width > 1,
            image.height > 1
        else { return false }

        var minimum = UInt8.max
        var maximum = UInt8.min
        let bytesPerPixel = image.bitsPerPixel / 8
        for yStep in 1...7 {
            let y = min(image.height - 1, image.height * yStep / 8)
            for xStep in 1...7 {
                let x = min(image.width - 1, image.width * xStep / 8)
                let offset = y * image.bytesPerRow + x * bytesPerPixel
                for component in 0..<3 {
                    minimum = min(minimum, bytes[offset + component])
                    maximum = max(maximum, bytes[offset + component])
                }
            }
        }
        return Int(maximum) - Int(minimum) >= 8
    }

    var renderSource: ActiveRenderSource = .procedural(ProceduralScene.aurora.definition) {
        didSet { updateSourceAppearance() }
    }
    var scaleMode: WallpaperScaleMode = .fill {
        didSet {
            if scaleMode != oldValue { requestOneFrame() }
        }
    }
    var focalPoint: NormalizedPoint = .center {
        didSet {
            if focalPoint != oldValue { requestOneFrame() }
        }
    }
    var zoom = 1.0 {
        didSet {
            if zoom != oldValue { requestOneFrame() }
        }
    }
    var fitBackgroundHex = "090A12" {
        didSet {
            if fitBackgroundHex != oldValue { requestOneFrame() }
        }
    }

    init(frame: CGRect, maximumFramesPerSecond: Int) {
        guard let device = MTLCreateSystemDefaultDevice(),
            let queue = device.makeCommandQueue()
        else {
            fatalError("Motionpaper requires a Metal-capable Mac")
        }
        commandQueue = queue
        coreImageContext = CIContext(
            mtlDevice: device,
            options: [
                .cacheIntermediates: false,
                .priorityRequestLow: false,
            ])
        super.init(frame: frame, device: device)
        delegate = self
        framebufferOnly = false
        // Core Image already encodes into `colorspace`; an `_srgb` drawable would
        // encode a second time and wash out every midtone.
        colorPixelFormat = .bgra8Unorm
        colorspace = colorSpace
        autoResizeDrawable = false
        enableSetNeedsDisplay = false
        isPaused = true
        preferredFramesPerSecond = max(30, maximumFramesPerSecond)
        clearColor = MTLClearColorMake(0.035, 0.039, 0.071, 1)
        layerContentsRedrawPolicy = .duringViewResize
        setAccessibilityElement(false)
        buildAmbientLayers()
        buildPausedSnapshotView()
        configureAmbient(definition: ProceduralScene.aurora.definition)
        updateDrawableSize()
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ambientLayer.frame = bounds
        glowLayers.forEach { $0.frame = ambientLayer.bounds }
        shadeLayer.frame = ambientLayer.bounds
        CATransaction.commit()
        pausedSnapshotView.frame = bounds
        updateDrawableSize()
        scheduleOneFrameAfterLayoutIfNeeded()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateDrawableSize()
        scheduleOneFrameAfterLayoutIfNeeded()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateDrawableSize()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        autoreleasepool {
            guard drawableSize.width > 0, drawableSize.height > 0 else { return }

            let viewport = CGSize(width: drawableSize.width, height: drawableSize.height)
            let bounds = CGRect(origin: .zero, size: viewport)
            let image: CIImage
            switch renderSource {
            case .procedural(let definition):
                let elapsed = proceduralElapsed(at: CACurrentMediaTime())
                // ActiveRenderSource stores a repaired definition, so avoid the
                // allocating repair path on every display frame.
                let phase = ProceduralSceneGeometry.phase(
                    elapsed: elapsed * definition.motionSpeed
                )
                guard
                    let proceduralImage = try? ProceduralSceneImageRenderer.preparedImage(
                        definition: definition,
                        phase: phase,
                        viewport: viewport,
                        scaleMode: scaleMode,
                        focalPoint: focalPoint,
                        zoom: zoom,
                        fitBackground: CIColor(hex: fitBackgroundHex),
                        workspace: proceduralWorkspace
                    )
                else { return }
                image = proceduralImage

            case .video(let source):
                guard let buffer = source.currentPixelBuffer() else { return }
                image = preparedVideoImage(buffer: buffer, source: source, viewport: viewport)
            }

            if isPaused, case .procedural = renderSource {
                updatePausedSnapshot(with: image, bounds: bounds)
            }

            guard let drawable = currentDrawable,
                let commandBuffer = commandQueue.makeCommandBuffer()
            else { return }
            coreImageContext.render(
                image.cropped(to: bounds),
                to: drawable.texture,
                commandBuffer: commandBuffer,
                bounds: bounds,
                colorSpace: colorSpace
            )
            commandBuffer.present(drawable)
            commandBuffer.commit()
            if !ambientLayer.isHidden {
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.ambientLayer.isHidden = true
                    self.setAmbientAnimation(active: false)
                }
            }
        }
    }

    func setAnimation(
        active: Bool,
        frameRateLimit: Int,
        playbackRate: Double,
        hostTime: CFTimeInterval
    ) {
        preferredFramesPerSecond = max(1, frameRateLimit)
        requestedAnimationActive = active
        updateProceduralClock(active: active, playbackRate: playbackRate, hostTime: hostTime)
        let shouldAnimate = active && renderSource.requiresContinuousFrames
        switch renderSource {
        case .procedural:
            isPaused = !shouldAnimate
            setAmbientAnimation(active: false)
            if shouldAnimate {
                hidePausedSnapshot()
            } else {
                requestOneFrame()
            }
        case .video:
            isPaused = !shouldAnimate
            setAmbientAnimation(active: shouldAnimate)
            hidePausedSnapshot()
            if !shouldAnimate { requestOneFrame() }
        }
    }

    /// Coalesces source/framing mutations into one paused render. Display
    /// assignment updates commonly change crop, focus, zoom, and fit color in
    /// one transaction; rendering after every individual property would create
    /// four redundant full-size CI→CGImage snapshots per display.
    func performConfigurationUpdates(_ updates: () -> Void) {
        configurationDeferralDepth += 1
        updates()
        configurationDeferralDepth -= 1
        if configurationDeferralDepth == 0, hasDeferredFrameRequest {
            hasDeferredFrameRequest = false
            requestOneFrame()
        }
    }

    private func updateSourceAppearance() {
        updateDrawableSize()
        switch renderSource {
        case .procedural(let definition):
            configureAmbient(definition: definition)
            ambientLayer.isHidden = false
            isPaused = !(requestedAnimationActive && renderSource.requiresContinuousFrames)
            if !isPaused {
                hidePausedSnapshot()
            }
            requestOneFrame()
        case .video:
            configureAmbient(definition: ProceduralScene.aurora.definition)
            ambientLayer.isHidden = false
            // Give a newly prepared decoder a chance to publish its first
            // frame. The coordinator immediately applies the real playback
            // policy (and pauses this again when appropriate).
            isPaused = false
            hidePausedSnapshot()
        }
    }

    private func requestOneFrame() {
        guard configurationDeferralDepth == 0 else {
            hasDeferredFrameRequest = true
            return
        }
        guard isPaused else { return }
        draw()
    }

    private func updateDrawableSize() {
        let backingSize = convertToBacking(bounds).size
        guard backingSize.width > 0, backingSize.height > 0 else { return }

        let scale: CGFloat
        switch renderSource {
        case .procedural:
            scale = min(
                1,
                Self.maximumProceduralDrawableLongEdge / max(backingSize.width, backingSize.height)
            )
        case .video:
            scale = 1
        }
        let size = CGSize(
            width: max(1, (backingSize.width * scale).rounded()),
            height: max(1, (backingSize.height * scale).rounded())
        )
        if drawableSize != size {
            drawableSize = size
            scheduleOneFrameAfterLayoutIfNeeded()
        }
    }

    private func scheduleOneFrameAfterLayoutIfNeeded() {
        guard configurationDeferralDepth == 0 else {
            hasDeferredFrameRequest = true
            return
        }
        guard isPaused, !oneFrameRequestIsScheduled,
            bounds.width > 0, bounds.height > 0
        else { return }
        oneFrameRequestIsScheduled = true
        // Paused library/editor previews are frequently configured before
        // AppKit supplies a window/currentDrawable. Draw after layout unwinds;
        // viewDidMoveToWindow schedules again if an earlier attempt had no
        // drawable, without recursively entering MTKView layout.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.oneFrameRequestIsScheduled = false
            guard self.window != nil else { return }
            self.requestOneFrame()
        }
    }

    private func proceduralElapsed(at hostTime: CFTimeInterval) -> Double {
        guard proceduralClockIsRunning else { return proceduralElapsedAtAnchor }
        return proceduralElapsedAtAnchor
            + max(0, hostTime - proceduralAnchorHostTime) * proceduralPlaybackRate
    }

    private func updateProceduralClock(
        active: Bool,
        playbackRate: Double,
        hostTime: CFTimeInterval
    ) {
        proceduralElapsedAtAnchor = proceduralElapsed(at: hostTime)
        proceduralAnchorHostTime = hostTime
        proceduralPlaybackRate = max(0.05, playbackRate)
        proceduralClockIsRunning = active
    }

    private func preparedVideoImage(
        buffer: CVPixelBuffer,
        source: SharedVideoSource,
        viewport: CGSize
    ) -> CIImage {
        var image = CIImage(cvPixelBuffer: buffer).transformed(by: source.preferredTransform)
        let transformedExtent = image.extent
        image = image.transformed(
            by: CGAffineTransform(
                translationX: -transformedExtent.minX,
                y: -transformedExtent.minY
            ))
        let sourceSize = CGSize(width: image.extent.width, height: image.extent.height)
        let plan = AspectGeometry.plan(
            sourceSize: sourceSize,
            viewportSize: viewport,
            mode: scaleMode,
            focalPoint: focalPoint,
            zoom: zoom
        )
        guard plan.sourceRect.width > 0, plan.sourceRect.height > 0 else {
            return CIImage(color: CIColor(red: 0.03, green: 0.03, blue: 0.06)).cropped(
                to: CGRect(origin: .zero, size: viewport))
        }

        let cropped = image.cropped(to: plan.sourceRect)
            .transformed(by: CGAffineTransform(translationX: -plan.sourceRect.minX, y: -plan.sourceRect.minY))
        let scaled = cropped.transformed(
            by: CGAffineTransform(
                scaleX: plan.destinationRect.width / plan.sourceRect.width,
                y: plan.destinationRect.height / plan.sourceRect.height
            )
        ).transformed(
            by: CGAffineTransform(
                translationX: plan.destinationRect.minX,
                y: plan.destinationRect.minY
            ))
        let background = CIImage(color: CIColor(hex: fitBackgroundHex))
            .cropped(to: CGRect(origin: .zero, size: viewport))
        return scaled.composited(over: background)
    }

    private func buildAmbientLayers() {
        ambientLayer.backgroundColor = CGColor(red: 0.008, green: 0.010, blue: 0.052, alpha: 1)
        ambientLayer.masksToBounds = true
        ambientLayer.isOpaque = true
        layer?.addSublayer(ambientLayer)
        shadeLayer.colors = [NSColor.clear.cgColor, NSColor.black.withAlphaComponent(0.42).cgColor]
        shadeLayer.locations = [0.34, 1]
        shadeLayer.startPoint = CGPoint(x: 0.5, y: 0)
        shadeLayer.endPoint = CGPoint(x: 0.5, y: 1)
        ambientLayer.addSublayer(shadeLayer)
        // The view may already be inside AppKit's first layout pass when a
        // wallpaper window is attached. Size the new layers directly instead
        // of recursively asking AppKit to lay out the subtree again.
        ambientLayer.frame = bounds
        glowLayers.forEach { $0.frame = ambientLayer.bounds }
        shadeLayer.frame = ambientLayer.bounds
    }

    private func buildPausedSnapshotView() {
        pausedSnapshotView.frame = bounds
        pausedSnapshotView.autoresizingMask = [.width, .height]
        pausedSnapshotView.isHidden = true
        addSubview(pausedSnapshotView)
    }

    private func updatePausedSnapshot(with image: CIImage, bounds: CGRect) {
        guard
            let snapshot = coreImageContext.createCGImage(
                image.cropped(to: bounds),
                from: bounds,
                format: .RGBA8,
                colorSpace: colorSpace
            )
        else { return }

        pausedSnapshotImage = snapshot
        pausedSnapshotView.image = snapshot
        pausedSnapshotView.isHidden = false
        hasPausedSnapshot = true
    }

    private func hidePausedSnapshot() {
        guard hasPausedSnapshot || !pausedSnapshotView.isHidden else { return }
        pausedSnapshotView.isHidden = true
        pausedSnapshotView.image = nil
        pausedSnapshotImage = nil
        hasPausedSnapshot = false
    }

    private func configureAmbient(definition proposedDefinition: ProceduralGradientDefinition) {
        let definition = proposedDefinition.repaired()
        reconcileAmbientGlowLayers(count: definition.fields.count)
        let sample = ProceduralSceneGeometry.sample(phase: 0, definition: definition)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ambientLayer.backgroundColor = definition.background.cgColor
        for (index, glow) in glowLayers.enumerated() {
            guard index < definition.fields.count, index < sample.glows.count else { continue }
            let color = definition.fields[index].effectiveColor.cgColor
            let geometry = sample.glows[index]
            glow.colors = [
                color,
                color.copy(alpha: 0.36) ?? color,
                color.copy(alpha: 0) ?? NSColor.clear.cgColor,
            ]
            glow.startPoint = geometry.center.cgPoint
            glow.endPoint = Self.ambientEndPoint(for: geometry)
        }
        CATransaction.commit()
        installAmbientAnimations(definition: definition)
    }

    private func reconcileAmbientGlowLayers(count: Int) {
        let safeCount = min(
            max(count, ProceduralGradientDefinition.fieldCountRange.lowerBound),
            ProceduralGradientDefinition.fieldCountRange.upperBound
        )
        while glowLayers.count > safeCount {
            glowLayers.removeLast().removeFromSuperlayer()
        }
        while glowLayers.count < safeCount {
            let glow = CAGradientLayer()
            glow.type = .radial
            glow.locations = [0, 0.42, 1]
            glow.opacity = 0.92
            glow.frame = ambientLayer.bounds
            ambientLayer.insertSublayer(glow, below: shadeLayer)
            glowLayers.append(glow)
        }
    }

    private func installAmbientAnimations(definition: ProceduralGradientDefinition) {
        let phases = [0.0, 2 * Double.pi / 3, 4 * Double.pi / 3, 0.0]
        let samples = phases.map {
            ProceduralSceneGeometry.sample(phase: $0, definition: definition)
        }
        for (index, glow) in glowLayers.enumerated() {
            guard samples.allSatisfy({ index < $0.glows.count }) else { continue }
            let geometries = samples.map { $0.glows[index] }
            let keyTimes: [NSNumber] = [0, 0.34, 0.68, 1]
            let timingFunctions = Array(
                repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: geometries.count - 1)

            let startAnimation = CAKeyframeAnimation(keyPath: "startPoint")
            startAnimation.values = geometries.map { NSValue(point: $0.center.cgPoint) }
            startAnimation.keyTimes = keyTimes
            startAnimation.timingFunctions = timingFunctions

            let endAnimation = CAKeyframeAnimation(keyPath: "endPoint")
            endAnimation.values = geometries.map {
                NSValue(point: Self.ambientEndPoint(for: $0))
            }
            endAnimation.keyTimes = keyTimes
            endAnimation.timingFunctions = timingFunctions

            let group = CAAnimationGroup()
            group.animations = [startAnimation, endAnimation]
            group.duration = ProceduralSceneGeometry.loopDuration(for: definition)
            group.repeatCount = .infinity
            group.isRemovedOnCompletion = false
            glow.add(group, forKey: "motionpaper.position")
        }
    }

    private func setAmbientAnimation(active: Bool) {
        guard active == ambientIsPaused else { return }
        if active {
            let pausedTime = ambientLayer.timeOffset
            ambientLayer.speed = 1
            ambientLayer.timeOffset = 0
            ambientLayer.beginTime = 0
            ambientLayer.beginTime = ambientLayer.convertTime(CACurrentMediaTime(), from: nil) - pausedTime
            ambientIsPaused = false
        } else {
            let pausedTime = ambientLayer.convertTime(CACurrentMediaTime(), from: nil)
            ambientLayer.speed = 0
            ambientLayer.timeOffset = pausedTime
            ambientIsPaused = true
        }
    }

    private static func ambientEndPoint(for geometry: ProceduralGlowSample) -> CGPoint {
        let radius = min(max(geometry.radiusFraction * 0.82, 0.28), 1.1)
        return CGPoint(
            x: geometry.center.x + radius,
            y: geometry.center.y + radius
        )
    }
}

/// A conventional AppKit drawing surface for paused procedural frames. AppKit's
/// `cacheDisplay` intentionally cannot read CAMetalLayer drawables (or arbitrary
/// layer `contents`) reliably, but it does capture a subview's `draw(_:)`
/// implementation. This also gives paused previews a durable first frame when
/// no Metal drawable is available yet.
private final class PausedSnapshotView: NSView {
    var image: CGImage? {
        didSet {
            displayImage = image.map {
                NSImage(
                    cgImage: $0,
                    size: NSSize(width: $0.width, height: $0.height)
                )
            }
            needsDisplay = true
        }
    }

    private var displayImage: NSImage?

    override var isOpaque: Bool { displayImage != nil }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let displayImage else { return }
        NSGraphicsContext.current?.imageInterpolation = .high
        displayImage.draw(
            in: bounds,
            from: NSRect(origin: .zero, size: displayImage.size),
            operation: .copy,
            fraction: 1,
            respectFlipped: true,
            hints: nil
        )
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private extension NormalizedPoint {
    var cgPoint: CGPoint { CGPoint(x: x, y: y) }
}

private extension ProceduralRGBA {
    var cgColor: CGColor {
        CGColor(red: red, green: green, blue: blue, alpha: alpha)
    }
}

private extension CIColor {
    convenience init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        if cleaned.count == 6 {
            self.init(
                red: CGFloat((value >> 16) & 0xff) / 255,
                green: CGFloat((value >> 8) & 0xff) / 255,
                blue: CGFloat(value & 0xff) / 255,
                alpha: 1
            )
        } else {
            self.init(red: 0.035, green: 0.039, blue: 0.071, alpha: 1)
        }
    }
}
