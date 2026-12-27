// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AniMedia",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "AniMedia",
            targets: ["AniMedia"]
        ),
    ],
    dependencies: [
        .package(path: "../AniCore"),
        .package(path: "../AniData"),
        .package(url: "https://github.com/scinfu/SwiftSoup.git", from: "2.7.5"),
    ],
    targets: [
        .target(
            name: "AniMedia",
            dependencies: [
                .product(name: "AniCore", package: "AniCore"),
                .product(name: "AniData", package: "AniData"),
                .product(name: "SwiftSoup", package: "SwiftSoup"),
            ],
            resources: [
                .process("Resources"),
            ]
        ),
        .testTarget(
            name: "AniMediaTests",
            dependencies: [
                "AniMedia",
                .product(name: "AniCore", package: "AniCore"),
                .product(name: "AniData", package: "AniData"),
            ]
        ),
    ]
)
