// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AniDesignSystem",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "AniDesignSystem",
            targets: ["AniDesignSystem"]
        ),
    ],
    dependencies: [
        .package(path: "../AniCore"),
        .package(url: "https://github.com/kean/Nuke.git", from: "12.8.0"),
    ],
    targets: [
        .target(
            name: "AniDesignSystem",
            dependencies: [
                .product(name: "AniCore", package: "AniCore"),
                .product(name: "Nuke", package: "Nuke"),
                .product(name: "NukeUI", package: "Nuke"),
            ]
        ),
        .testTarget(
            name: "AniDesignSystemTests",
            dependencies: ["AniDesignSystem"]
        ),
    ]
)
