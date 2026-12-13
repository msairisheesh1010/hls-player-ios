// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "HLSKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "HLSKit", targets: ["HLSKit"])
    ],
    targets: [
        .target(name: "HLSKit"),
        .testTarget(name: "HLSKitTests", dependencies: ["HLSKit"])
    ]
)
