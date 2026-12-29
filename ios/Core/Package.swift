// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "GarlicCore",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "GarlicCore", targets: ["GarlicCore"])],
    dependencies: [
        .package(url: "https://github.com/weichsel/ZIPFoundation.git", exact: "0.9.20"),
        .package(url: "https://github.com/swiftlang/swift-markdown.git", exact: "0.7.3")
    ],
    targets: [
        .target(name: "GarlicCore", dependencies: [
            "ZIPFoundation",
            .product(name: "Markdown", package: "swift-markdown")
        ]),
        .testTarget(name: "GarlicCoreTests", dependencies: ["GarlicCore", "ZIPFoundation"])
    ]
)
