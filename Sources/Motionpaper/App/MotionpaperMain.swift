import AppKit
import MotionpaperCore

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
