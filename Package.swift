// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "Motionpaper",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "MotionpaperCore", targets: ["MotionpaperCore"]),
        .executable(name: "Motionpaper", targets: ["Motionpaper"]),
    ],
    targets: [
        .target(
            name: "MotionpaperCore",
            path: "Sources/MotionpaperCore"
        ),
        .executableTarget(
            name: "Motionpaper",
            dependencies: ["MotionpaperCore"],
            path: "Sources/Motionpaper"
        ),
        .testTarget(
            name: "MotionpaperCoreTests",
            dependencies: ["MotionpaperCore"],
            path: "Tests/MotionpaperCoreTests"
        ),
    ],
    swiftLanguageVersions: [.v5]
)
