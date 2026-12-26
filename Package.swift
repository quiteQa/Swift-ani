// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Animeko",
    defaultLocalization: "en",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "Animeko",
            targets: ["Animeko"]
        ),
    ],
    dependencies: [
        .package(path: "Packages/AniCore"),
        .package(path: "Packages/AniAPI"),
        .package(path: "Packages/AniData"),
        .package(path: "Packages/AniMedia"),
        .package(path: "Packages/AniDanmaku"),
        .package(path: "Packages/AniPlayer"),
        .package(path: "Packages/AniDomain"),
        .package(path: "Packages/AniDesignSystem"),
        .package(path: "Packages/AniFeatures"),
    ],
    targets: [
        .target(
            name: "Animeko",
            dependencies: [
                .product(name: "AniCore", package: "AniCore"),
                .product(name: "AniAPI", package: "AniAPI"),
                .product(name: "AniData", package: "AniData"),
                .product(name: "AniMedia", package: "AniMedia"),
                .product(name: "AniDanmaku", package: "AniDanmaku"),
                .product(name: "AniPlayer", package: "AniPlayer"),
                .product(name: "AniDomain", package: "AniDomain"),
                .product(name: "AniDesignSystem", package: "AniDesignSystem"),
                .product(name: "FeatureShell", package: "AniFeatures"),
            ],
            path: "App/Sources"
        ),
    ]
)
