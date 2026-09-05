import CoreImage
import Foundation
import Metal
import MotionpaperCore
import QuartzCore

/// An opt-in developer benchmark for the hottest procedural rendering path.
/// It owns only private Metal textures and never initializes AppModel, so the
/// command cannot read or mutate a user's library, wallpaper, or lock-screen
/// integration.
enum ProceduralRenderBenchmark {
    private static let displayCount = 3
    private static let warmupBatches = 30
    private static let defaultMeasuredBatches = 90

    static func run() -> Int32 {
        do {
            guard let device = MTLCreateSystemDefaultDevice() else {
                throw BenchmarkError.metalUnavailable
            }
            guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
                throw BenchmarkError.colorSpaceUnavailable
            }

            let bounds = CGRect(origin: .zero, size: ProceduralSceneGeometry.canonicalSize)
            let batchCount = measuredBatchCount(environment: ProcessInfo.processInfo.environment)
            let scenarios = [3, 6, 8].map {
                Scenario(fieldCount: $0, definition: definition(fieldCount: $0))
            }

            print("Motionpaper procedural renderer benchmark")
            print("Device: \(device.name)")
            print(
                "Load: \(Int(bounds.width))x\(Int(bounds.height)) x \(displayCount) offscreen displays; "
                    + "\(warmupBatches) warm-up + \(batchCount) measured frame sets per scenario"
            )
            print("Results are informational; this command does not enforce a hardware-speed threshold.")

            for scenario in scenarios {
                let targets = try (0..<displayCount).map { _ in
                    try RenderTarget(device: device, bounds: bounds)
                }

                try render(
                    batchCount: warmupBatches,
                    definition: scenario.definition,
                    targets: targets,
                    bounds: bounds,
                    colorSpace: colorSpace
                )
                let warmFilterCount = targets.reduce(0) {
                    $0 + $1.workspace.allocatedFilterCount
                }

                let start = CACurrentMediaTime()
                try render(
                    batchCount: batchCount,
                    definition: scenario.definition,
                    targets: targets,
                    bounds: bounds,
                    colorSpace: colorSpace
                )
                let elapsed = CACurrentMediaTime() - start
                let finalFilterCount = targets.reduce(0) {
                    $0 + $1.workspace.allocatedFilterCount
                }
                guard finalFilterCount == warmFilterCount else {
                    throw BenchmarkError.workspaceGrew(
                        fields: scenario.fieldCount,
                        before: warmFilterCount,
                        after: finalFilterCount
                    )
                }

                let batchesPerSecond = Double(batchCount) / elapsed
                let surfaceFramesPerSecond = batchesPerSecond * Double(displayCount)
                let millisecondsPerBatch = elapsed / Double(batchCount) * 1_000
                print(
                    String(
                        format:
                            "%d fields: %.2f three-display sets/s | %.2f surface fps | %.2f ms/set | %d filters, stable",
                        scenario.fieldCount,
                        batchesPerSecond,
                        surfaceFramesPerSecond,
                        millisecondsPerBatch,
                        finalFilterCount
                    )
                )
            }

            print("Workspace reuse check passed: filter storage did not grow after warm-up.")
            return 0
        } catch {
            fputs("Motionpaper procedural renderer benchmark failed: \(error.localizedDescription)\n", stderr)
            return 1
        }
    }

    private static func measuredBatchCount(environment: [String: String]) -> Int {
        guard let rawValue = environment["MOTIONPAPER_BENCHMARK_BATCHES"],
            let proposed = Int(rawValue)
        else { return defaultMeasuredBatches }
        return min(max(proposed, 12), 240)
    }

    private static func definition(fieldCount: Int) -> ProceduralGradientDefinition {
        var definition = ProceduralScene.aurora.definition
        let fields = ProceduralScene.allCases.flatMap { $0.definition.fields }
        definition.fields = Array(fields.prefix(fieldCount))
        definition.motionSeed = 0x4D50_4245_4E43_4801
        return definition.repaired()
    }

    private static func render(
        batchCount: Int,
        definition: ProceduralGradientDefinition,
        targets: [RenderTarget],
        bounds: CGRect,
        colorSpace: CGColorSpace
    ) throws {
        for frameIndex in 0..<batchCount {
            try autoreleasepool {
                let phase = Double(frameIndex) / Double(batchCount) * 2 * Double.pi
                var buffers: [MTLCommandBuffer] = []
                buffers.reserveCapacity(targets.count)

                for target in targets {
                    let image = try ProceduralSceneImageRenderer.preparedImage(
                        definition: definition,
                        phase: phase,
                        viewport: bounds.size,
                        scaleMode: .fill,
                        focalPoint: .center,
                        zoom: 1,
                        fitBackground: CIColor(definition.background),
                        workspace: target.workspace
                    )
                    guard let commandBuffer = target.commandQueue.makeCommandBuffer() else {
                        throw BenchmarkError.commandBufferUnavailable
                    }
                    target.context.render(
                        image,
                        to: target.texture,
                        commandBuffer: commandBuffer,
                        bounds: bounds,
                        colorSpace: colorSpace
                    )
                    commandBuffer.commit()
                    buffers.append(commandBuffer)
                }

                for commandBuffer in buffers {
                    commandBuffer.waitUntilCompleted()
                    if commandBuffer.status == .error {
                        throw BenchmarkError.commandBufferFailed(commandBuffer.error)
                    }
                }
            }
        }
    }
}

private extension ProceduralRenderBenchmark {
    struct Scenario {
        let fieldCount: Int
        let definition: ProceduralGradientDefinition
    }

    final class RenderTarget {
        let context: CIContext
        let commandQueue: MTLCommandQueue
        let texture: MTLTexture
        let workspace = ProceduralSceneRenderWorkspace()

        init(device: MTLDevice, bounds: CGRect) throws {
            guard let commandQueue = device.makeCommandQueue() else {
                throw BenchmarkError.commandQueueUnavailable
            }
            self.commandQueue = commandQueue
            context = CIContext(
                mtlDevice: device,
                options: [
                    .cacheIntermediates: false,
                    .priorityRequestLow: false,
                ]
            )

            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .bgra8Unorm_srgb,
                width: Int(bounds.width),
                height: Int(bounds.height),
                mipmapped: false
            )
            descriptor.storageMode = .private
            descriptor.usage = [.shaderRead, .shaderWrite, .renderTarget]
            guard let texture = device.makeTexture(descriptor: descriptor) else {
                throw BenchmarkError.textureUnavailable
            }
            self.texture = texture
        }
    }

    enum BenchmarkError: LocalizedError {
        case metalUnavailable
        case colorSpaceUnavailable
        case commandQueueUnavailable
        case commandBufferUnavailable
        case textureUnavailable
        case commandBufferFailed(Error?)
        case workspaceGrew(fields: Int, before: Int, after: Int)

        var errorDescription: String? {
            switch self {
            case .metalUnavailable:
                "Metal is unavailable."
            case .colorSpaceUnavailable:
                "The sRGB color space is unavailable."
            case .commandQueueUnavailable:
                "Metal could not create a command queue."
            case .commandBufferUnavailable:
                "Metal could not create a command buffer."
            case .textureUnavailable:
                "Metal could not allocate the benchmark texture."
            case .commandBufferFailed(let error):
                "A Metal command buffer failed: \(error?.localizedDescription ?? "unknown error")."
            case .workspaceGrew(let fields, let before, let after):
                "The \(fields)-field workspace grew after warm-up (\(before) to \(after) filters)."
            }
        }
    }
}

private extension CIColor {
    convenience init(_ color: ProceduralRGBA) {
        self.init(red: color.red, green: color.green, blue: color.blue, alpha: color.alpha)
    }
}
