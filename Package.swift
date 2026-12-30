// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "GoldenGate",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "GoldenGateCore", targets: ["GoldenGateCore"]),
        .executable(name: "GoldenGateApp", targets: ["GoldenGateApp"])
    ],
    targets: [
        .target(name: "GoldenGateCore"),
        .executableTarget(name: "GoldenGateApp", dependencies: ["GoldenGateCore"]),
        .testTarget(name: "GoldenGateCoreTests", dependencies: ["GoldenGateCore"])
    ],
    swiftLanguageVersions: [.v5]
)
