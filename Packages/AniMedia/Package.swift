// swift-tools-version: 6.0
import PackageDescription
import Foundation

let nativePath = "NativeArtifacts/AniTorrentNative.xcframework"
let hasNativeTorrent = FileManager.default.fileExists(
    atPath: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent(nativePath + "/Info.plist").path
)
let nativeDependencies: [Target.Dependency] = hasNativeTorrent
    ? [.target(name: "AniTorrentNative", condition: .when(platforms: [.iOS]))]
    : []
let nativeTargets: [Target] = hasNativeTorrent ? [.binaryTarget(name: "AniTorrentNative", path: nativePath)] : []
let nativeLinkerSettings: [LinkerSetting] = hasNativeTorrent ? [
    .linkedLibrary("c++", .when(platforms: [.iOS])),
    .linkedFramework("Security", .when(platforms: [.iOS])),
    .linkedFramework("CoreFoundation", .when(platforms: [.iOS])),
    .linkedFramework("SystemConfiguration", .when(platforms: [.iOS])),
] : []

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
            ] + nativeDependencies,
            resources: [
                .process("Resources"),
            ],
            linkerSettings: nativeLinkerSettings
        ),
        .testTarget(
            name: "AniMediaTests",
            dependencies: [
                "AniMedia",
                .product(name: "AniCore", package: "AniCore"),
                .product(name: "AniData", package: "AniData"),
            ]
        ),
    ] + nativeTargets
)
