import AppKit
import Metal
import MotionpaperCore

@main
enum MotionpaperMain {
    static func main() {
        if CommandLine.arguments.contains("--self-test") {
            Darwin.exit(SelfTest.run())
        }

        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.run()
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
}
