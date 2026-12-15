// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "LightBox",
    platforms: [.macOS(.v15)],
    targets: [
        // Pure geometry/layout logic, kept free of AppKit so it can be unit tested.
        .target(name: "LightBoxCore", path: "Sources/LightBoxCore"),
        .executableTarget(
            name: "LightBox",
            dependencies: ["LightBoxCore"],
            path: "Sources/LightBox"
        ),
        .testTarget(
            name: "LightBoxTests",
            dependencies: ["LightBoxCore"],
            path: "Tests/LightBoxTests"
        ),
    ],
    swiftLanguageModes: [.v5]
)
