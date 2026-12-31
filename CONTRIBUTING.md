# Contributing to Animeko (Swift / SwiftUI)

## Requirements

- **macOS**: Xcode 16+ (Swift 6.0+), `xcodegen` (`brew install xcodegen`), Node.js (for workspace verification script)
- **Linux / WSL**: Swift 6+, `xtool` with Darwin iOS SDK configured (`xtool dev build`)

## Project Layout

- `Package.swift` & `xtool.yml`: Root SwiftPM / xtool iOS app definition
- `project.yml`: XcodeGen specification for `Animeko.xcodeproj`
- `App/`: App target entry point, `Info.plist`, resources, and app tests
- `Packages/`: 9 acyclic local Swift Packages (`AniCore` … `AniFeatures`)
- `Scripts/`: Workspace verification and Core ML model conversion helpers

## iOS device builds with libtorrent

Generate the ARM64 XCFramework with Python 3.12 or later, CMake, Ninja, Boost headers, and the iPhoneOS SDK. Use the iOS-arm64 frameworks from the project's MPVKit 1.1.1 SwiftPM artifacts for OpenSSL. The script verifies the libtorrent 2.1.2 release archive and places the library under `Packages/AniMedia/NativeArtifacts`.

```sh
python3 Scripts/build_ios_libtorrent.py \
  --sdk "$IOS_SDK" --toolchain-bin "$CLANG_BIN" --boost-include "$BOOST_INCLUDE" \
  --ssl-framework "$IOS_LIBSSL_FRAMEWORK" --crypto-framework "$IOS_LIBCRYPTO_FRAMEWORK"
xtool dev build --ipa --configuration release
```

Use a checkout without the generated device XCFramework for simulator CI and Swift package tests. The Downloads tab uses the Swift torrent engine in those builds.

## Verification Checklist

1. Run `node Scripts/verify_workspace.mjs` to verify acyclic package dependencies, declared local imports, shaders, and `.lproj` localization bundles.
2. Run `swift test --package-path Packages/<Package>` on modified packages (macOS) or `xtool dev build` (Linux/WSL).
3. Keep all Swift code compatible with Swift 6 strict concurrency.
