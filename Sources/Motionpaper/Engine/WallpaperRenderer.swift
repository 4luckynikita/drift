import CoreImage
import MetalKit
import MotionpaperCore
import QuartzCore

enum ActiveRenderSource {
    case procedural(ProceduralScene)
    case video(SharedVideoSource)
}

/// Renders decoded video frames into the view's Metal drawable. Built-in scenes use
/// Core Animation sublayers instead: WindowServer composites them at the display's
/// native cadence without waking Motionpaper for every frame.
final class WallpaperRenderView: MTKView, MTKViewDelegate {
    private let commandQueue: MTLCommandQueue
    private let coreImageContext: CIContext
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private let ambientLayer = CALayer()
    private let glowLayers = [CAGradientLayer(), CAGradientLayer(), CAGradientLayer()]
    private let shadeLayer = CAGradientLayer()
    private var ambientIsPaused = false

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
        autoResizeDrawable = true
        enableSetNeedsDisplay = false
        isPaused = true
        preferredFramesPerSecond = max(30, maximumFramesPerSecond)
        clearColor = MTLClearColorMake(0.035, 0.039, 0.071, 1)
        layerContentsRedrawPolicy = .duringViewResize
        setAccessibilityElement(false)
        buildAmbientLayers()
        configureAmbient(scene: .aurora)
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
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard case .video(let source) = renderSource else { return }
        autoreleasepool {
            guard drawableSize.width > 0, drawableSize.height > 0,
                let buffer = source.currentPixelBuffer(),
                let drawable = currentDrawable,
                let commandBuffer = commandQueue.makeCommandBuffer()
            else { return }

            let viewport = CGSize(width: drawableSize.width, height: drawableSize.height)
            let bounds = CGRect(origin: .zero, size: viewport)
            let image = preparedVideoImage(buffer: buffer, source: source, viewport: viewport)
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

    func setAnimation(active: Bool, frameRateLimit: Int) {
        preferredFramesPerSecond = max(1, frameRateLimit)
        switch renderSource {
        case .procedural:
            isPaused = true
            setAmbientAnimation(active: active)
        case .video:
            isPaused = !active
            setAmbientAnimation(active: active)
            if !active { requestOneFrame() }
        }
    }

    private func updateSourceAppearance() {
        switch renderSource {
        case .procedural(let scene):
            configureAmbient(scene: scene)
            ambientLayer.isHidden = false
            isPaused = true
        case .video:
            configureAmbient(scene: .aurora)
            ambientLayer.isHidden = false
            isPaused = false
        }
    }

    private func requestOneFrame() {
        guard case .video = renderSource, isPaused else { return }
        draw()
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
        let palette = scene.layerPalette
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ambientLayer.backgroundColor = palette.background
        for (index, glow) in glowLayers.enumerated() {
            let color = palette.glows[index]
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
            let animation = CAKeyframeAnimation(keyPath: "startPoint")
            animation.values = positions.map(NSValue.init(point:))
            animation.keyTimes = [0, 0.34, 0.68, 1]
            animation.duration = [22.0, 27.0, 31.0][index]
            animation.repeatCount = .infinity
            animation.autoreverses = true
            animation.timingFunctions = Array(
                repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: positions.count - 1)
            glow.add(animation, forKey: "motionpaper.position")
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

private extension ProceduralScene {
    var layerPalette: (background: CGColor, glows: [CGColor]) {
        switch self {
        case .aurora:
            return (
                CGColor(red: 0.008, green: 0.010, blue: 0.052, alpha: 1),
                [
                    CGColor(red: 0.36, green: 0.07, blue: 0.92, alpha: 0.86),
                    CGColor(red: 0.02, green: 0.46, blue: 1.00, alpha: 0.72),
                    CGColor(red: 1.00, green: 0.17, blue: 0.32, alpha: 0.56),
                ]
            )
        case .horizon:
            return (
                CGColor(red: 0.020, green: 0.006, blue: 0.025, alpha: 1),
                [
                    CGColor(red: 1.00, green: 0.13, blue: 0.07, alpha: 0.78),
                    CGColor(red: 1.00, green: 0.50, blue: 0.06, alpha: 0.66),
                    CGColor(red: 0.43, green: 0.07, blue: 0.78, alpha: 0.58),
                ]
            )
        case .tide:
            return (
                CGColor(red: 0.002, green: 0.012, blue: 0.035, alpha: 1),
                [
                    CGColor(red: 0.00, green: 0.34, blue: 0.70, alpha: 0.74),
                    CGColor(red: 0.05, green: 0.72, blue: 0.82, alpha: 0.52),
                    CGColor(red: 0.17, green: 0.10, blue: 0.68, alpha: 0.66),
                ]
            )
        }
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
