// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AniCore",
    defaultLocalization: "en",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "AniCore",
            targets: ["AniCore"]
        ),
    ],
    targets: [
        .target(
            name: "AniCore",
            resources: [
                .process("Resources"),
            ]
        ),
        .testTarget(
            name: "AniCoreTests",
            dependencies: ["AniCore"]
        ),
    ]
)
