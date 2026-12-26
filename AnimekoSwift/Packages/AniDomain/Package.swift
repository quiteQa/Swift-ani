// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AniDomain",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "AniDomain",
            targets: ["AniDomain"]
        ),
    ],
    dependencies: [
        .package(path: "../AniCore"),
        .package(path: "../AniAPI"),
        .package(path: "../AniData"),
        .package(path: "../AniMedia"),
        .package(path: "../AniDanmaku"),
        .package(path: "../AniPlayer"),
    ],
    targets: [
        .target(
            name: "AniDomain",
            dependencies: [
                .product(name: "AniCore", package: "AniCore"),
                .product(name: "AniAPI", package: "AniAPI"),
                .product(name: "AniData", package: "AniData"),
                .product(name: "AniMedia", package: "AniMedia"),
                .product(name: "AniDanmaku", package: "AniDanmaku"),
                .product(name: "AniPlayer", package: "AniPlayer"),
            ]
        ),
        .testTarget(
            name: "AniDomainTests",
            dependencies: ["AniDomain"]
        ),
    ]
)
