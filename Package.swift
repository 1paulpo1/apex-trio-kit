// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ApexCore",
    platforms: [.iOS(.v15), .macOS(.v12)],
    products: [
        .library(name: "ApexCore", targets: ["ApexCore"])
    ],
    targets: [
        .target(name: "ApexCore"),
        .testTarget(name: "ApexCoreTests", dependencies: ["ApexCore"], resources: [.copy("Resources")])
    ]
)
