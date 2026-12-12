// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Core",
    platforms: [.macOS("14.4")],
    products: [.library(name: "AudioCore", targets: ["AudioCore"])],
    targets: [
        // Everything that runs on the audio thread. C only, no Swift.
        .target(
            name: "RenderCore",
            linkerSettings: [
                .linkedFramework("CoreAudio"),
                .linkedFramework("AVFAudio"),
                .linkedFramework("Accelerate"),
            ]
        ),
        .target(name: "AudioCore", dependencies: ["RenderCore"]),
        .testTarget(name: "AudioCoreTests", dependencies: ["AudioCore", "RenderCore"]),
    ]
)
