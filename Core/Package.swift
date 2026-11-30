// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CollectorCore",
    platforms: [.macOS("26.0")],
    products: [.library(name: "CollectorCore", targets: ["CollectorCore"])],
    targets: [
        .target(name: "CollectorCore", swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "CollectorCoreTests", dependencies: ["CollectorCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
