// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Smoosh",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Smoosh", targets: ["Smoosh"])],
    dependencies: [
        .package(url: "https://github.com/Lakr233/libghostty-spm.git", exact: "2.2.2026120701"),
    ],
    targets: [
        .executableTarget(
            name: "Smoosh",
            dependencies: [.product(name: "GhosttyTerminal", package: "libghostty-spm")]
        ),
        .testTarget(
            name: "SmooshTests",
            dependencies: ["Smoosh", .product(name: "GhosttyTerminal", package: "libghostty-spm")]
        ),
    ]
)
