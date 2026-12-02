// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MuffleApp",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "MuffleApp", targets: ["MuffleApp"])
    ],
    targets: [
        .target(
            name: "CDeepFilter",
            path: "Sources/CDeepFilter",
            publicHeadersPath: "include"
        ),
        .executableTarget(
            name: "MuffleApp",
            dependencies: ["CDeepFilter"],
            path: "Sources/MuffleApp",
            linkerSettings: [
                .unsafeFlags(["-L../rust-denoiser/target/release", "-lmuffle_df"]),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Accelerate"),
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("SwiftUI")
            ]
        )
    ]
)
