// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AniDanmaku",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "AniDanmaku",
            targets: ["AniDanmaku"]
        ),
    ],
    dependencies: [
        .package(path: "../AniCore"),
        .package(path: "../AniAPI"),
        .package(path: "../AniData"),
    ],
    targets: [
        .target(
            name: "AniDanmaku",
            dependencies: [
                .product(name: "AniCore", package: "AniCore"),
                .product(name: "AniAPI", package: "AniAPI"),
                .product(name: "AniData", package: "AniData"),
            ]
        ),
        .testTarget(
            name: "AniDanmakuTests",
            dependencies: [
                "AniDanmaku",
                .product(name: "AniAPI", package: "AniAPI"),
                .product(name: "AniData", package: "AniData"),
            ]
        ),
    ]
)
