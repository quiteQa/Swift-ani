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

## Verification Checklist

1. Run `node Scripts/verify_workspace.mjs` to verify acyclic package dependencies, declared local imports, shaders, and `.lproj` localization bundles.
2. Run `swift test --package-path Packages/<Package>` on modified packages (macOS) or `xtool dev build` (Linux/WSL).
3. Keep all Swift code compatible with Swift 6 strict concurrency.
