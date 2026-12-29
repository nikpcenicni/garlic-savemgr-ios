// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "GarlicCore",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "GarlicCore", targets: ["GarlicCore"])],
    targets: [
        .target(name: "GarlicCore"),
        .testTarget(name: "GarlicCoreTests", dependencies: ["GarlicCore"])
    ]
)
