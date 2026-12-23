// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MiHealthCore",
    platforms: [
        .iOS(.v26),
        .macOS(.v26)
    ],
    products: [
        .library(name: "MiHealthCore", targets: ["MiHealthCore"])
    ],
    targets: [
        .target(name: "MiHealthCore"),
        .testTarget(name: "MiHealthCoreTests", dependencies: ["MiHealthCore"])
    ]
)
