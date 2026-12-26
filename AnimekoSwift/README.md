# Animeko (Swift / SwiftUI)

Pure Swift 6 / SwiftUI native Apple client for Animeko targeting **iOS 17.0+ / iPadOS 17.0+**.

## Architecture

Local Swift Packages under `Packages/` enforce unidirectional `Features -> DesignSystem/Domain -> Data/Media/Danmaku/Player -> API -> Core` boundaries:

- `AniCore`: Localization (`Localizable.xcstrings`), server failover list, `ani://` deep-link parsing, HTTP/SSE/BBCode/logging foundations.
- `AniAPI`: Animeko OpenAPI client, Dandanplay client, Bangumi episode fallback.
- `AniData`: SQLite persistence (`GRDB.swift`), Keychain token storage, settings and repositories.
- `AniMedia`: Datasources (`SwiftSoup`, JSON API, Jellyfin/Emby, Ikaros), `MediaFetcher`, `MediaSelector`, `WKWebView` extraction, HLS proxy, offline cache.
- `AniDanmaku`: Danmaku loaders, collision/track engine, 120Hz renderer, regex filter, script conversion.
- `AniPlayer`: `AVPlayer`, PiP, Metal Anime4K video enhancement (`EnhancedPlayerView`, `VideoEnhancementRenderer`), gestures, player extensions.
- `AniDomain`: Session/auth, episode playback orchestration, Watch Together, notification badge, conflict merge.
- `AniDesignSystem`: Adaptive theme tokens, BBCode rich text, image loading (`Nuke`) & viewer.
- `AniFeatures`: 10 feature modules (`FeatureShell`, `FeatureOnboarding`, `FeatureExploration`, `FeatureSubject`, `FeatureEpisode`, `FeatureComment`, `FeatureDownload`, `FeatureNotification`, `FeatureWatchTogether`, `FeatureSettings`).

## Local Setup (macOS)

```bash
brew install xcodegen
cd AnimekoSwift
xcodegen generate
open Animeko.xcodeproj
```

## Scripts

- Sync localization catalog from Android resources:
  ```bash
  node AnimekoSwift/Scripts/convert_android_strings_to_xcstrings.mjs
  ```
- Verify package topology, targets, shaders, and resources:
  ```bash
  node AnimekoSwift/Scripts/verify_workspace.mjs
  ```
- Convert bundled captcha ONNX model to Core ML (macOS/Python):
  ```bash
  python3 AnimekoSwift/Scripts/convert_captcha_onnx_to_coreml.py
  ```
