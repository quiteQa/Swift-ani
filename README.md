# Animeko (Swift / SwiftUI)

Swift-ani fork 自 [open-ani/animeko](https://github.com/open-ani/animeko)。感谢 Animeko 项目的维护者与贡献者。

`migrate_project_swiftui` 分支使用 **Swift 6 / SwiftUI** 构建原生 Apple 客户端，面向 **iOS 17.0+ / iPadOS 17.0+**。客户端接入 Animeko 和 Bangumi 服务，提供找番、追番、弹幕、离线缓存、多数据源聚合与一起看。

## 界面示例

| iPad · 探索页 | iPhone · 探索页 |
| :---: | :---: |
| <img src=".readme/images/ipad-explore.png" width="610" alt="Animeko iPad 横屏探索页，展示热度排行和推荐网格"> | <img src=".readme/images/iphone-explore.jpg" width="195" alt="Animeko iPhone 探索页，展示热度排行、继续观看和底部导航"> |

## 与上游的差别

| | 上游 Animeko | Swift-ani 的 SwiftUI 分支 |
| --- | --- | --- |
| 支持平台 | Android、iOS、Windows、macOS、Linux | iPhone 和 iPad |
| 技术栈 | Kotlin Multiplatform、Compose Multiplatform | Swift 6、SwiftUI、本地 Swift Package |
| 界面 | 跨平台响应式界面 | iPhone 原生标签栏、iPad 分栏导航、iOS 26 的 Liquid Glass 搜索和播放控件 |
| Apple 端播放 | 通过多平台播放器框架接入平台后端 | 默认使用 MPVKit（libmpv），提供 AVPlayer 播放路径，画中画由 AVPlayer 提供 |

## SwiftUI 分支新增与扩展功能

- **原生播放操作**。横屏播放时可从右侧抽屉选集和选源，手动选源后可锁定该来源。
- **本地和远程 BT**。支持 RSS 源、Swift 本地 BT 引擎和磁力元数据解析。应用进入后台时保存分片进度并暂停本地传输，可在下载页继续。无人值守下载由配置好的远程 qBittorrent 执行，PikPak 云播也可作为播放路径。
- **下载监控**。下载页显示本机任务的进度、速度、预计剩余时间、节点和分片。启用远程 qBittorrent 后，同一页面可查看 Animeko 分类的远程任务、上传速度、做种节点和分享率。
- **真机调试**。应用内置可选的 MCP 服务，支持在局域网或 Tailscale 中连接设备，管理和测试数据源、读取和分析日志。详见 [MCP 接入指南](Tools/animeko-mcp/README.md)。
- **设置备份**。支持通过系统文件选择器导入和导出 JSON 设置，PikPak 令牌、qBittorrent 密码和 MCP 令牌由 Keychain 保存。

## 架构概览

项目采用模块化本地 Swift Package 分层架构（`Features -> DesignSystem / Domain -> Data / Media / Danmaku / Player -> API -> Core`）：

- `App/`：SwiftUI 应用入口（`AnimekoApp.swift`、`AppDelegate` 方向锁定与 `AVAudioSession`、`Info.plist`、`Assets.xcassets`、验证码模型）。
- `Packages/AniCore`：4 节点粘性容灾 `AniHTTPClient`（401 单飞刷新 + 代理）、WHATWG SSE 解析器、纯 Swift 递归下降 BBCode 解析器、OSLog + 滚动文件日志、GA4 埋点、`ani://` 深链接解析、IP/CIDR 解析与 4 套语言 `.lproj` 本地化资源。
- `Packages/AniAPI`：完整的 Animeko OpenAPI Swift 客户端（203 个模型 / 27 个服务 / 137 个端点）、`AniPlaybackHistoryOp` 多态编解码、`DandanplayClient`（CryptoKit SHA-256 签名）与 `BangumiFallbackClient`。
- `Packages/AniData`：基于 `GRDB.swift` 的 SQLite 关系表、按账号隔离的播放历史与同步队列、Keychain 凭据存储和 JSON 偏好设置备份。
- `Packages/AniMedia`：`MediaSource` 框架、并发 `MediaFetcher`、7 级排序与两阶段自动选源 `MediaSelector`、`SwiftSoup` CSS 选择器源、原生 JSONPath API 源、Jellyfin/Emby/Ikaros 源、`WKWebView` 嗅探与交互式验证码弹窗、本地 `NWListener` HLS 去广告代理与离线下载管理。
- `Packages/AniDanmaku`：防碰撞对数加速弹幕轨道引擎、120Hz `Canvas` 弹幕渲染器与多源加载/发送器。
- `Packages/AniPlayer`：MPVKit 和 AVPlayer 播放控制、AVPlayer 画中画、Anime4K 视频增强、原生帧截图与触摸手势控制层。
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
