// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GrinderBLE",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "GrinderBLE", targets: ["GrinderBLE"])
    ],
    targets: [
        .target(name: "GrinderBLE"),
        .testTarget(name: "GrinderBLETests", dependencies: ["GrinderBLE"])
    ]
)
