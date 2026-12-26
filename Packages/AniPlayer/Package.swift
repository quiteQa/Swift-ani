// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AniPlayer",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "AniPlayer",
            targets: ["AniPlayer"]
        ),
    ],
    dependencies: [
        .package(path: "../AniCore"),
        .package(path: "../AniMedia"),
        .package(url: "https://github.com/mpvkit/MPVKit.git", exact: "1.1.1"),
    ],
    targets: [
        .target(
            name: "AniPlayer",
            dependencies: [
                .product(name: "AniCore", package: "AniCore"),
                .product(name: "AniMedia", package: "AniMedia"),
                .product(name: "MPVKit", package: "MPVKit"),
            ],
            resources: [
                .process("Resources"),
            ]
        ),
        .testTarget(
            name: "AniPlayerTests",
            dependencies: ["AniPlayer"]
        ),
    ]
)
