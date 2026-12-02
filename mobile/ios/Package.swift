// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BastionCore",
    products: [.library(name: "BastionCore", targets: ["BastionCore"])],
    targets: [
        .target(name: "BastionCore", path: "Core"),
        .testTarget(name: "BastionCoreTests", dependencies: ["BastionCore"], path: "Tests")
    ]
)
