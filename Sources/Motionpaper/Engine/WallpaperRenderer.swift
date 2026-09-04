import CoreImage
import CoreImage.CIFilterBuiltins
import MetalKit
import MotionpaperCore

enum ActiveRenderSource {
    case procedural(ProceduralScene)
    case video(SharedVideoSource)
}

final class WallpaperRenderView: MTKView, MTKViewDelegate {
    private let commandQueue: MTLCommandQueue
    private let coreImageContext: CIContext
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private let startedAt = CACurrentMediaTime()

    var renderSource: ActiveRenderSource = .procedural(.aurora) {
        didSet { requestOneFrame() }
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
        self.commandQueue = queue
        self.coreImageContext = CIContext(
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
        isPaused = false
        preferredFramesPerSecond = max(30, maximumFramesPerSecond)
        clearColor = MTLClearColorMake(0.035, 0.039, 0.071, 1)
        layerContentsRedrawPolicy = .duringViewResize
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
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
                image = proceduralImage(scene: scene, size: viewport, time: CACurrentMediaTime() - startedAt)
            case .video(let source):
                if let buffer = source.currentPixelBuffer() {
                    image = preparedVideoImage(buffer: buffer, source: source, viewport: viewport)
                } else {
                    image = proceduralImage(scene: .aurora, size: viewport, time: CACurrentMediaTime() - startedAt)
                }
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
        }
    }

    func setAnimation(active: Bool, frameRateLimit: Int) {
        preferredFramesPerSecond = max(1, frameRateLimit)
        if active {
            isPaused = false
        } else {
            requestOneFrame()
            isPaused = true
        }
    }

    private func requestOneFrame() {
        if isPaused {
            draw()
        }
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

    private func proceduralImage(scene: ProceduralScene, size: CGSize, time: CFTimeInterval) -> CIImage {
        let bounds = CGRect(origin: .zero, size: size)
        let palette = scene.palette
        var result = CIImage(color: palette.background).cropped(to: bounds)
        let diagonal = hypot(size.width, size.height)

        for index in 0..<3 {
            let phase = time * (0.075 + Double(index) * 0.017) + Double(index) * 2.1
            let center = CGPoint(
                x: size.width * (0.5 + 0.38 * sin(phase * 1.13 + Double(index))),
                y: size.height * (0.5 + 0.40 * cos(phase * 0.91 + Double(index) * 1.7))
            )
            let filter = CIFilter.radialGradient()
            filter.center = center
            filter.radius0 = Float(diagonal * (0.02 + Double(index) * 0.018))
            filter.radius1 = Float(diagonal * (0.58 + Double(index) * 0.07))
            filter.color0 = palette.glows[index]
            filter.color1 = CIColor(red: 0, green: 0, blue: 0, alpha: 0)
            if let glow = filter.outputImage?.cropped(to: bounds) {
                result = glow.composited(over: result)
            }
        }

        let vignette = CIFilter.vignette()
        vignette.inputImage = result
        vignette.intensity = 0.52
        vignette.radius = Float(diagonal * 0.72)
        return (vignette.outputImage ?? result).cropped(to: bounds)
    }
}

private extension ProceduralScene {
    var palette: (background: CIColor, glows: [CIColor]) {
        switch self {
        case .aurora:
            return (
                CIColor(red: 0.025, green: 0.028, blue: 0.09),
                [
                    CIColor(red: 0.38, green: 0.16, blue: 0.95, alpha: 0.82),
                    CIColor(red: 0.10, green: 0.55, blue: 1.0, alpha: 0.62),
                    CIColor(red: 1.0, green: 0.31, blue: 0.42, alpha: 0.46),
                ]
            )
        case .horizon:
            return (
                CIColor(red: 0.055, green: 0.025, blue: 0.065),
                [
                    CIColor(red: 1.0, green: 0.24, blue: 0.18, alpha: 0.72),
                    CIColor(red: 1.0, green: 0.65, blue: 0.18, alpha: 0.58),
                    CIColor(red: 0.47, green: 0.18, blue: 0.91, alpha: 0.52),
                ]
            )
        case .tide:
            return (
                CIColor(red: 0.008, green: 0.025, blue: 0.06),
                [
                    CIColor(red: 0.02, green: 0.48, blue: 0.72, alpha: 0.64),
                    CIColor(red: 0.22, green: 0.76, blue: 0.87, alpha: 0.48),
                    CIColor(red: 0.28, green: 0.22, blue: 0.76, alpha: 0.60),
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
