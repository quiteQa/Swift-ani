// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AniAPI",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "AniAPI",
            targets: ["AniAPI"]
        ),
    ],
    dependencies: [
        .package(path: "../AniCore"),
    ],
    targets: [
        .target(
            name: "AniAPI",
            dependencies: [
                .product(name: "AniCore", package: "AniCore"),
            ]
        ),
        .testTarget(
            name: "AniAPITests",
            dependencies: ["AniAPI", .product(name: "AniCore", package: "AniCore")]
        ),
    ]
)
