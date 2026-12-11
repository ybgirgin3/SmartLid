// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SmartLid",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(
            name: "SmartLidCore",
            targets: ["SmartLidCore"]
        )
    ],
    targets: [
        .target(
            name: "SmartLidCore",
            path: "SmartLid/Core",
            exclude: ["AGENTS.md"],
            linkerSettings: [
                .linkedFramework("CoreGraphics"),
                .linkedFramework("IOKit"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AppKit")
            ]
        ),
        .testTarget(
            name: "SmartLidTests",
            dependencies: ["SmartLidCore"],
            path: "SmartLidTests",
            exclude: ["AGENTS.md"]
        )
    ]
)
