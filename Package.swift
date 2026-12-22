// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "xreal-sdk-swift",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "XrealEye", targets: ["XrealEye"]),
    ],
    targets: [
        .target(name: "XrealEye"),
        .testTarget(name: "XrealEyeTests", dependencies: ["XrealEye"], resources: [.process("Fixtures")]),
    ]
)
