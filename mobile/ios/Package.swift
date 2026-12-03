// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BastionCore",
    platforms: [.macOS(.v12), .iOS(.v16)],
    products: [.library(name: "BastionCore", targets: ["BastionCore"])],
    targets: [
        .target(name: "BastionCore", path: "Core", resources: [.copy("Maps")]),
        .testTarget(name: "BastionCoreTests", dependencies: ["BastionCore"], path: "Tests")
    ]
)
