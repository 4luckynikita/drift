import CoreImage
import MetalKit
import MotionpaperCore
import QuartzCore

enum ActiveRenderSource {
    case procedural(ProceduralScene)
    case video(SharedVideoSource)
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
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private let ambientLayer = CALayer()
    private let glowLayers = [CAGradientLayer(), CAGradientLayer(), CAGradientLayer()]
    private let shadeLayer = CAGradientLayer()
    private var ambientIsPaused = false
    private var proceduralElapsedAtAnchor = 0.0
    private var proceduralAnchorHostTime = WallpaperRenderView.proceduralEpoch
    private var proceduralPlaybackRate = 1.0
    private var proceduralClockIsRunning = true

    var renderSource: ActiveRenderSource = .procedural(.aurora) {
        didSet { updateSourceAppearance() }
    }
    var scaleMode: WallpaperScaleMode = .fill {
        didSet { requestOneFrame() }
    }
    var focalPoint: NormalizedPoint = .center {
        didSet { requestOneFrame() }
    }
    var fitBackgroundHex = "090A12" {
        didSet { requestOneFrame() }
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
        colorPixelFormat = .bgra8Unorm_srgb
        colorspace = colorSpace
        autoResizeDrawable = false
        enableSetNeedsDisplay = false
        isPaused = true
        preferredFramesPerSecond = max(30, maximumFramesPerSecond)
        clearColor = MTLClearColorMake(0.035, 0.039, 0.071, 1)
        layerContentsRedrawPolicy = .duringViewResize
        setAccessibilityElement(false)
        buildAmbientLayers()
        configureAmbient(scene: .aurora)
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
        updateDrawableSize()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateDrawableSize()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateDrawableSize()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        autoreleasepool {
            guard drawableSize.width > 0, drawableSize.height > 0,
                let drawable = currentDrawable,
                let commandBuffer = commandQueue.makeCommandBuffer()
            else { return }

            let viewport = CGSize(width: drawableSize.width, height: drawableSize.height)
            let bounds = CGRect(origin: .zero, size: viewport)
            let image: CIImage
            switch renderSource {
            case .procedural(let scene):
                let elapsed = proceduralElapsed(at: CACurrentMediaTime())
                let phase = ProceduralSceneGeometry.phase(elapsed: elapsed)
                guard
                    let proceduralImage = try? ProceduralSceneImageRenderer.aspectFilledImage(
                        scene: scene,
                        phase: phase,
                        viewport: viewport
                    )
                else { return }
                image = proceduralImage

            case .video(let source):
                guard let buffer = source.currentPixelBuffer() else { return }
                image = preparedVideoImage(buffer: buffer, source: source, viewport: viewport)
            }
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
        updateProceduralClock(active: active, playbackRate: playbackRate, hostTime: hostTime)
        switch renderSource {
        case .procedural:
            isPaused = !active
            setAmbientAnimation(active: false)
            if !active { requestOneFrame() }
        case .video:
            isPaused = !active
            setAmbientAnimation(active: active)
            if !active { requestOneFrame() }
        }
    }

    private func updateSourceAppearance() {
        updateDrawableSize()
        switch renderSource {
        case .procedural(let scene):
            configureAmbient(scene: scene)
            ambientLayer.isHidden = false
            requestOneFrame()
        case .video:
            configureAmbient(scene: .aurora)
            ambientLayer.isHidden = false
            isPaused = false
        }
    }

    private func requestOneFrame() {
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
            focalPoint: focalPoint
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

        for glow in glowLayers {
            glow.type = .radial
            glow.locations = [0, 0.42, 1]
            glow.opacity = 0.92
            ambientLayer.addSublayer(glow)
        }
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

    private func configureAmbient(scene: ProceduralScene) {
        let palette = scene.palette
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ambientLayer.backgroundColor = palette.background.cgColor
        for (index, glow) in glowLayers.enumerated() {
            let color = palette.glows[index].cgColor
            glow.colors = [
                color,
                color.copy(alpha: 0.36) ?? color,
                color.copy(alpha: 0) ?? NSColor.clear.cgColor,
            ]
            glow.startPoint = Self.ambientPositions[index][0]
            glow.endPoint = CGPoint(
                x: glow.startPoint.x + (index == 1 ? 0.70 : 0.58),
                y: glow.startPoint.y + 0.68
            )
        }
        CATransaction.commit()
        installAmbientAnimations()
    }

    private func installAmbientAnimations() {
        for (index, glow) in glowLayers.enumerated() {
            let positions = Self.ambientPositions[index]
            let keyTimes: [NSNumber] = [0, 0.34, 0.68, 1]
            let timingFunctions = Array(
                repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: positions.count - 1)

            let startAnimation = CAKeyframeAnimation(keyPath: "startPoint")
            startAnimation.values = positions.map(NSValue.init(point:))
            startAnimation.keyTimes = keyTimes
            startAnimation.timingFunctions = timingFunctions

            let endOffset = CGPoint(x: index == 1 ? 0.70 : 0.58, y: 0.68)
            let endAnimation = CAKeyframeAnimation(keyPath: "endPoint")
            endAnimation.values = positions.map { position in
                NSValue(
                    point: CGPoint(
                        x: position.x + endOffset.x,
                        y: position.y + endOffset.y
                    ))
            }
            endAnimation.keyTimes = keyTimes
            endAnimation.timingFunctions = timingFunctions

            let group = CAAnimationGroup()
            group.animations = [startAnimation, endAnimation]
            group.duration = [22.0, 27.0, 31.0][index]
            group.repeatCount = .infinity
            group.autoreverses = true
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

    private static let ambientPositions: [[CGPoint]] = [
        [CGPoint(x: 0.10, y: 0.15), CGPoint(x: 0.56, y: 0.08), CGPoint(x: 0.80, y: 0.54), CGPoint(x: 0.12, y: 0.70)],
        [CGPoint(x: 0.84, y: 0.16), CGPoint(x: 0.48, y: 0.58), CGPoint(x: 0.08, y: 0.40), CGPoint(x: 0.70, y: 0.18)],
        [CGPoint(x: 0.24, y: 0.84), CGPoint(x: 0.76, y: 0.72), CGPoint(x: 0.52, y: 0.20), CGPoint(x: 0.20, y: 0.74)],
    ]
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
