// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "JarvisCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "JarvisCore", targets: ["JarvisCore"])],
    targets: [
        .target(name: "JarvisCore", path: "App/Core"),
        .testTarget(name: "JarvisCoreTests", dependencies: ["JarvisCore"], path: "Tests/Core")
    ]
)
