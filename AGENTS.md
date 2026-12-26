# Repository Guidelines

This repository contains the pure Swift 6 / SwiftUI Apple client for Animeko (`iOS 17.0+ / iPadOS 17.0+`).

## Architecture & Module Rules

- Respect the unidirectional local SPM package graph under `Packages/`:
  `AniFeatures -> AniDesignSystem / AniDomain -> AniData / AniMedia / AniDanmaku / AniPlayer -> AniAPI -> AniCore`.
- Every local module imported in a target must be declared explicitly in that target's `Package.swift` dependencies.
- Keep all code compatible with Swift 6 strict concurrency (`Sendable`, `@MainActor`, `actor`).
- Keep UIKit-only code guarded with `#if canImport(UIKit)` / `#if os(iOS)` so packages remain testable with `swift test` on macOS.
- Keep localization strings in `Packages/AniCore/Sources/AniCore/Resources/*.lproj/Localizable.strings` so both Xcode and Linux `xtool` compile resources cleanly.
- 注释和文档应直接描述当前设计、职责、行为与约束，不要用“不再…”“改为…”“新设计…”等措辞叙述开发过程，也不要记录未上线方案、被纠正的错误假设或对话历史。

## Verification

- Structural check (cross-platform): `node Scripts/verify_workspace.mjs`
- iOS ARM64 cross-compilation (WSL / Linux, default local verification): `xtool dev build`
- macOS GitHub Actions CI (`.github/workflows/swiftui-ci.yml`): triggers only on release tags (`v*`) or manual `workflow_dispatch` to conserve CI quota.
