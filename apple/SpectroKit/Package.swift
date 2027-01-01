// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SpectroKit",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "SpectroCore", targets: ["SpectroCore"]),
        .library(name: "SystemSeams", targets: ["SystemSeams"]),
        .library(name: "SystemSeamsTesting", targets: ["SystemSeamsTesting"]),
        .library(name: "SpectroUI", targets: ["SpectroUI"]),
    ],
    targets: [
        .binaryTarget(name: "SpectroBindingsFFI", path: "Generated/SpectroFFI.xcframework"),
        // Generated code stays nonisolated; moving the boundary to MainActor hides races.
        .target(name: "SpectroCore", dependencies: ["SpectroBindingsFFI"]),
        .target(name: "SystemSeams"),
        .target(name: "SystemSeamsTesting", dependencies: ["SystemSeams", "SpectroCore"]),
        .target(name: "SpectroUI", dependencies: ["SpectroCore", "SystemSeams"], resources: [.copy("Resources")]),
        .testTarget(name: "SystemSeamsTests", dependencies: ["SystemSeams", "SystemSeamsTesting"]),
        .testTarget(name: "SpectroUITests", dependencies: ["SpectroUI", "SpectroCore", "SystemSeams", "SystemSeamsTesting"]),
        .testTarget(name: "SpectroCoreTests", dependencies: ["SpectroCore"]),
        .testTarget(name: "BoundaryTests", dependencies: ["SpectroCore", "SystemSeamsTesting"]),
    ],
    swiftLanguageModes: [.v6]
)
