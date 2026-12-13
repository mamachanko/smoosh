// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Smoosh",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Smoosh", targets: ["Smoosh"])],
    dependencies: [
        .package(url: "https://github.com/mattt/swift-toml.git", exact: "2.3.1"),
        .package(url: "https://github.com/Lakr233/libghostty-spm.git", exact: "2.2.2026120701"),
    ],
    targets: [
        .executableTarget(
            name: "Smoosh",
            dependencies: [
                "HandcraftedAssets",
                .product(name: "GhosttyTerminal", package: "libghostty-spm"),
                .product(name: "TOML", package: "swift-toml"),
            ]
        ),
        .target(
            name: "HandcraftedAssets",
            path: "design/handcrafted",
            exclude: ["README.md", "PROVENANCE.md", "previews", "tools", "palette.json", "Assets.xcassets"],
            sources: ["HandcraftedAssets.swift"],
            resources: [
                .copy("artwork"), .copy("fonts"),
            ]
        ),
        .testTarget(
            name: "SmooshTests",
            dependencies: ["Smoosh", .product(name: "GhosttyTerminal", package: "libghostty-spm")]
        ),
    ]
)
