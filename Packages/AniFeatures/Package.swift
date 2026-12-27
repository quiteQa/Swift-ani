// swift-tools-version: 6.0
import PackageDescription

let sharedFeatureDependencies: [Target.Dependency] = [
    .product(name: "AniCore", package: "AniCore"),
    .product(name: "AniAPI", package: "AniAPI"),
    .product(name: "AniData", package: "AniData"),
    .product(name: "AniDomain", package: "AniDomain"),
    .product(name: "AniDesignSystem", package: "AniDesignSystem"),
]

let package = Package(
    name: "AniFeatures",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(name: "FeatureShell", targets: ["FeatureShell"]),
        .library(name: "FeatureOnboarding", targets: ["FeatureOnboarding"]),
        .library(name: "FeatureExploration", targets: ["FeatureExploration"]),
        .library(name: "FeatureSubject", targets: ["FeatureSubject"]),
        .library(name: "FeatureEpisode", targets: ["FeatureEpisode"]),
        .library(name: "FeatureComment", targets: ["FeatureComment"]),
        .library(name: "FeatureDownload", targets: ["FeatureDownload"]),
        .library(name: "FeatureNotification", targets: ["FeatureNotification"]),
        .library(name: "FeatureWatchTogether", targets: ["FeatureWatchTogether"]),
        .library(name: "FeatureSettings", targets: ["FeatureSettings"]),
    ],
    dependencies: [
        .package(path: "../AniCore"),
        .package(path: "../AniAPI"),
        .package(path: "../AniData"),
        .package(path: "../AniMedia"),
        .package(path: "../AniDanmaku"),
        .package(path: "../AniPlayer"),
        .package(path: "../AniDomain"),
        .package(path: "../AniDesignSystem"),
    ],
    targets: [
        .target(
            name: "FeatureOnboarding",
            dependencies: sharedFeatureDependencies
        ),
        .target(
            name: "FeatureExploration",
            dependencies: sharedFeatureDependencies
        ),
        .target(
            name: "FeatureComment",
            dependencies: sharedFeatureDependencies
        ),
        .target(
            name: "FeatureSubject",
            dependencies: sharedFeatureDependencies + ["FeatureComment"]
        ),
        .target(
            name: "FeatureEpisode",
            dependencies: sharedFeatureDependencies + [
                .product(name: "AniMedia", package: "AniMedia"),
                .product(name: "AniDanmaku", package: "AniDanmaku"),
                .product(name: "AniPlayer", package: "AniPlayer"),
                "FeatureComment",
                "FeatureWatchTogether",
            ]
        ),
        .target(
            name: "FeatureDownload",
            dependencies: sharedFeatureDependencies + [
                .product(name: "AniMedia", package: "AniMedia"),
            ]
        ),
        .target(
            name: "FeatureNotification",
            dependencies: sharedFeatureDependencies
        ),
        .target(
            name: "FeatureWatchTogether",
            dependencies: sharedFeatureDependencies
        ),
        .target(
            name: "FeatureSettings",
            dependencies: sharedFeatureDependencies + [
                .product(name: "AniMedia", package: "AniMedia"),
            ]
        ),
        .target(
            name: "FeatureShell",
            dependencies: sharedFeatureDependencies + [
                "FeatureOnboarding",
                "FeatureExploration",
                "FeatureSubject",
                "FeatureEpisode",
                "FeatureComment",
                "FeatureDownload",
                "FeatureNotification",
                "FeatureWatchTogether",
                "FeatureSettings",
            ]
        ),
        .testTarget(
            name: "AniFeaturesTests",
            dependencies: ["FeatureShell", .product(name: "AniCore", package: "AniCore")]
        ),
    ]
)
