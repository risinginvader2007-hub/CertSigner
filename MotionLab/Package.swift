// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "PrismMotion",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "PrismMotionCore", targets: ["PrismMotionCore"])],
    targets: [
        .target(name: "PrismMotionCore", path: "Core"),
        .testTarget(name: "PrismMotionCoreTests", dependencies: ["PrismMotionCore"], path: "Tests")
    ]
)
