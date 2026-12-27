// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AniData",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "AniData",
            targets: ["AniData"]
        ),
    ],
    dependencies: [
        .package(path: "../AniCore"),
        .package(path: "../AniAPI"),
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.0.0"),
    ],
    targets: [
        .target(
            name: "AniData",
            dependencies: [
                .product(name: "AniCore", package: "AniCore"),
                .product(name: "AniAPI", package: "AniAPI"),
                .product(name: "GRDB", package: "GRDB.swift"),
            ]
        ),
        .testTarget(
            name: "AniDataTests",
            dependencies: ["AniData", .product(name: "GRDB", package: "GRDB.swift")]
        ),
    ]
)
