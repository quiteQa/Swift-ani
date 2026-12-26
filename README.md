# Animeko (Swift / SwiftUI)

Animeko 的纯 **Swift 6 / SwiftUI** 原生 Apple 客户端，面向 **iOS 17.0+ / iPadOS 17.0+**，提供一站式找番、追番、弹幕、离线缓存、多数据源聚合与一起看体验。

## 架构概览

项目采用模块化本地 Swift Package 分层架构（`Features -> DesignSystem / Domain -> Data / Media / Danmaku / Player -> API -> Core`）：

- `App/`：SwiftUI 应用入口（`AnimekoApp.swift`、`AppDelegate` 方向锁定与 `AVAudioSession`、`Info.plist`、`Assets.xcassets`、验证码模型）。
- `Packages/AniCore`：4 节点粘性容灾 `AniHTTPClient`（401 单飞刷新 + 代理）、WHATWG SSE 解析器、纯 Swift 递归下降 BBCode 解析器、OSLog + 滚动文件日志、GA4 埋点、`ani://` 深链接解析、IP/CIDR 解析与 4 套语言 `.lproj` 本地化资源。
- `Packages/AniAPI`：完整的 Animeko OpenAPI Swift 客户端（203 个模型 / 27 个服务 / 137 个端点）、`AniPlaybackHistoryOp` 多态编解码、`DandanplayClient`（CryptoKit SHA-256 签名）与 `BangumiFallbackClient`。
- `Packages/AniData`：基于 `GRDB.swift` 的 22 张 SQLite 关系表与离线待同步队列、Keychain Token 存储与原子 JSON 偏好设置/备份恢复。
- `Packages/AniMedia`：`MediaSource` 框架、并发 `MediaFetcher`、7 级排序与两阶段自动选源 `MediaSelector`、`SwiftSoup` CSS 选择器源、原生 JSONPath API 源、Jellyfin/Emby/Ikaros 源、`WKWebView` 嗅探与交互式验证码弹窗、本地 `NWListener` HLS 去广告代理与离线下载管理。
- `Packages/AniDanmaku`：防碰撞对数加速弹幕轨道引擎、120Hz `Canvas` 弹幕渲染器与多源加载/发送器。
- `Packages/AniPlayer`：`AVPlayer` 控制器、自动画中画 PiP、Metal Anime4K 性能/质量双档超分渲染器（`EnhancedPlayerView` / `VideoEnhancementRenderer`）、原生帧截图与触摸手势控制层。
- `Packages/AniDomain`：`AppContainer`、`SessionManager`（Email OTP / OAuth 轮询 / QR 登录）、`NotificationBadgeManager` 与 `WatchTogetherManager`（REST + SSE）。
- `Packages/AniDesignSystem`：11 预设种子色调色板、OLED 纯黑、Nuke 异步图片与 NSFW 模糊遮罩、可点击揭露剧透的 BBCode `RichTextView`、手势缩放图片查看器与 Toast 系统。
- `Packages/AniFeatures`：全部 10 个功能模块（`FeatureShell`、`FeatureOnboarding`、`FeatureExploration`、`FeatureSubject`、`FeatureEpisode`、`FeatureComment`、`FeatureDownload`、`FeatureNotification`、`FeatureWatchTogether`、`FeatureSettings`）。

## 构建与运行

### macOS (Xcode + XcodeGen)

```bash
brew install xcodegen
xcodegen generate
open Animeko.xcodeproj
```

运行全部本地 Swift Package 单元测试：

```bash
for pkg in AniCore AniAPI AniData AniMedia AniDanmaku AniPlayer AniDomain AniDesignSystem AniFeatures; do
  swift test --package-path "Packages/$pkg"
done
```

### Linux / WSL (`xtool`)

支持在 Linux / WSL2 中使用 [xtool](https://xtool.sh/) 与 Swift 6 Darwin SDK 交叉编译 `arm64-apple-ios`：

```bash
xtool dev build
```

### 工作区完整性校验

```bash
node Scripts/verify_workspace.mjs
```

## 许可证

本项目遵循 GNU Affero General Public License v3.0（见 [LICENSE.txt](LICENSE.txt)）。
