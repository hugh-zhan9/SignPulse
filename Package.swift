// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SignPulse",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(name: "SignPulseCore", targets: ["SignPulseCore"]),
        .executable(name: "SignPulse", targets: ["SignPulseApp"]),
    ],
    targets: [
        .target(
            name: "SignPulseCore",
            path: "Sources/SignPulseCore"
        ),
        .executableTarget(
            name: "SignPulseApp",
            dependencies: ["SignPulseCore"],
            path: "Sources/SignPulseApp"
        ),
        .testTarget(
            name: "SignPulseCoreTests",
            dependencies: ["SignPulseCore"],
            path: "Tests/SignPulseCoreTests"
        ),
    ]
)
