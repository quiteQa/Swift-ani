import AniAPI
import AniCore
import AniData
import AniDesignSystem
import AniDomain
import AniMedia
import SwiftUI
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#endif
#if canImport(WebKit) && canImport(UIKit)
import WebKit
#endif

public enum SettingsTab: String, CaseIterable, Hashable, Identifiable, Sendable {
    case profile
    case appearance
    case theme
    case player
    case mediaSource
    case mediaSelector
    case server
    case proxy
    case bitTorrent
    case storage
    case update
    case log
    case mcpServer
    case about
    case debug
    case settingsBackup

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .profile: AniL10n.string(forKey: "settings_tab_account", fallback: "账号与资料")
        case .appearance: AniL10n.string(forKey: "settings_tab_appearance", fallback: "外观")
        case .theme: AniL10n.string(forKey: "settings_tab_theme", fallback: "主题与配色")
        case .player: AniL10n.string(forKey: "settings_tab_player", fallback: "播放与弹幕")
        case .mediaSource: AniL10n.string(forKey: "settings_tab_media_source", fallback: "数据源")
        case .mediaSelector: AniL10n.string(forKey: "settings_tab_media_selector", fallback: "选源偏好")
        case .server: AniL10n.string(forKey: "settings_tab_danmaku", fallback: "服务器节点")
        case .proxy: AniL10n.string(forKey: "settings_tab_proxy", fallback: "网络代理")
        case .bitTorrent: AniL10n.string(forKey: "settings_tab_bt", fallback: "BT 下载")
        case .storage: AniL10n.string(forKey: "settings_tab_storage", fallback: "存储")
        case .update: AniL10n.string(forKey: "settings_tab_update", fallback: "检查更新")
        case .log: AniL10n.string(forKey: "settings_tab_log", fallback: "日志")
        case .mcpServer: "MCP 服务"
        case .about: AniL10n.string(forKey: "settings_tab_about", fallback: "关于")
        case .debug: AniL10n.string(forKey: "settings_tab_debug", fallback: "调试")
        case .settingsBackup: AniL10n.string(forKey: "settings_tab_settings_backup", fallback: "备份与恢复")
        }
    }

    public var systemImage: String {
        switch self {
        case .profile: "person.circle"
        case .appearance: "paintbrush"
        case .theme: "paintpalette"
        case .player: "play.rectangle"
        case .mediaSource: "antenna.radiowaves.left.and.right"
        case .mediaSelector: "line.3.horizontal.decrease.circle"
        case .server: "server.rack"
        case .proxy: "network"
        case .bitTorrent: "arrow.up.arrow.down.circle"
        case .storage: "internaldrive"
        case .update: "arrow.triangle.2.circlepath.circle"
        case .log: "doc.text.magnifyingglass"
        case .mcpServer: "cable.connector.horizontal"
        case .about: "info.circle"
        case .debug: "ant"
        case .settingsBackup: "externaldrive.badge.icloud"
        }
    }
}

/// Complete 15-tab Settings hub backed reactively by `AppSettingsState` and `MediaSourceManager`.
public struct SettingsRootView: View {
    private let initialTab: SettingsTab?
    private let container: AppContainer?
    private let onOpenLogin: () -> Void
    private let onOpenQRScan: () -> Void
    private let onOpenBangumiMerge: () -> Void
    private let onOpenPlaybackHistory: () -> Void
    private let onOpenWatchTogether: () -> Void
    private let onOpenEditSource: (_ factoryID: String, _ instanceID: String) -> Void
    private let externalSearchQuery: Binding<String>?

    @State private var settings = AppSettingsSnapshot()
    @State private var settingsSearchQuery = ""
    @State private var didLoadInitialSettings = false
    @State private var aboutTapCount = 0
    @State private var latencyByServer: [String: String] = [:]
    @State private var logFiles: [URL] = []
    @State private var selectedLogContent = ""
    @State private var logExportDocument: AniLogTextDocument?
    @State private var showLogFileExporter = false
    @State private var logStatusMessage: String?
    @State private var backupJSONText = ""
    @State private var backupStatusMessage: String?
    @State private var backupExportDocument: AniBackupJSONDocument?
    @State private var showBackupFileExporter = false
    @State private var showBackupFileImporter = false

    @State private var sourceStats: [String: SourcePerformance] = [:]
    @State private var mediaSourceSnapshot = MediaSourceStorageSnapshot()
    @State private var newSubscriptionURL = ""
    @State private var isSyncingSubscriptions = false

    @State private var newRegexName = ""
    @State private var newRegexPattern = ""
    @State private var regexErrorMessage: String?
    @State private var regexStatusMessage: String?

    @State private var nicknameDraft = ""
    @State private var profileStatusMessage: String?
    @State private var isSavingProfile = false
    @State private var bangumiSyncStatus: String?
    @State private var isTriggeringFullSync = false
    @State private var newPassword = ""
    @State private var isUpdatingPassword = false
    @State private var pendingAccountAction: PendingAccountAction?
    @State private var isPerformingAccountAction = false

    @State private var proxyTestStatus: String?
    @State private var isTestingProxy = false

    @State private var availableUpdates: [AniUpdateInfo]?
    @State private var isCheckingUpdates = false
    @State private var updateStatusMessage: String?

    @State private var hasStoredPikPakTokens = false
    @State private var pikpakPassword = ""
    @State private var pikpakStatusMessage: String?
    @State private var isSigningInPikPak = false
    @State private var showPikPakWebLoginSheet = false
    @State private var pikpakWebLoginURL = URL(string: "https://mypikpak.com/drive/login")!
    @State private var qbtPasswordDraft = ""
    @State private var qbtStatusMessage: String?
    @State private var isTestingQbt = false
    @State private var peerFilterStatusMessage: String?
    @State private var isSyncingPeerFilterRules = false

    @State private var mcpStatus = AniMCPServerStatus()
    @State private var mcpBindHostDraft = MCPServerSettings.defaultBindHost
    @State private var mcpPortDraft = String(MCPServerSettings.defaultPort)
    @State private var mcpAuthToken = ""
    @State private var mcpStatusMessage: String?
    @State private var mcpSelfTestResult: String?
    @State private var isTestingMCP = false

    public init(
        initialTab: SettingsTab? = nil,
        container: AppContainer? = nil,
        externalSearchQuery: Binding<String>? = nil,
        onOpenLogin: @escaping () -> Void = {},
        onOpenQRScan: @escaping () -> Void = {},
        onOpenBangumiMerge: @escaping () -> Void = {},
        onOpenPlaybackHistory: @escaping () -> Void = {},
        onOpenWatchTogether: @escaping () -> Void = {},
        onOpenEditSource: @escaping (_ factoryID: String, _ instanceID: String) -> Void = { _, _ in }
    ) {
        self.initialTab = initialTab
        self.container = container
        self.externalSearchQuery = externalSearchQuery
        self.onOpenLogin = onOpenLogin
        self.onOpenQRScan = onOpenQRScan
        self.onOpenBangumiMerge = onOpenBangumiMerge
        self.onOpenPlaybackHistory = onOpenPlaybackHistory
        self.onOpenWatchTogether = onOpenWatchTogether
        self.onOpenEditSource = onOpenEditSource
    }

    public var body: some View {
        Group {
            if initialTab == .profile {
                profileSettingsPane
            } else if initialTab == .bitTorrent {
                bitTorrentPane
                    .navigationTitle(SettingsTab.bitTorrent.title)
            } else {
                settingsIndexList
            }
        }
        .task {
            if let container {
                await container.appSettingsState.load()
                settings = container.appSettingsState.snapshot
                didLoadInitialSettings = true
                logFiles = await container.logWriter.listLogFiles()
                mediaSourceSnapshot = await container.mediaSourceManager.snapshot()
                mcpBindHostDraft = settings.mcpServer.bindHost
                mcpPortDraft = String(settings.mcpServer.port)
                mcpStatus = await container.mcpServer.status()
                await loadBitTorrentCredentials()
            }
        }
        .onChange(of: settings) { _, updated in
            guard didLoadInitialSettings, let container else { return }
            AniL10n.setLanguageOverride(updated.ui.appLanguageTag)
            Task { await container.appSettingsState.save(updated) }
        }
        .onChange(of: settings.proxy) { _, updatedProxy in
            guard didLoadInitialSettings, let container else { return }
            Task { await container.httpClient.updateProxy(updatedProxy) }
        }
        .onChange(of: settings.logLevel) { _, newLevel in
            guard didLoadInitialSettings, let container else { return }
            Task {
                await container.logWriter.setMinimumLevel(newLevel)
                if newLevel != .off {
                    await container.logWriter.append(
                        level: newLevel,
                        category: "Settings",
                        message: "日志等级已调整为 \(newLevel.label)"
                    )
                }
                logFiles = await container.logWriter.listLogFiles()
            }
        }
        #if canImport(WebKit) && canImport(UIKit)
        .sheet(isPresented: $showPikPakWebLoginSheet) {
            PikPakWebLoginSheetView(
                loginURL: pikpakWebLoginURL,
                onAuthenticated: { tokens, emailHint in
                    showPikPakWebLoginSheet = false
                    Task {
                        await savePikPakWebTokens(tokens, emailHint: emailHint)
                    }
                },
                onCancel: {
                    showPikPakWebLoginSheet = false
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        #endif
    }

    private var effectiveSettingsSearchText: String {
        externalSearchQuery?.wrappedValue ?? settingsSearchQuery
    }

    private var trimmedSettingsSearch: String {
        effectiveSettingsSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var visibleSearchableSettingsTabs: [SettingsTab] {
        let allTabs: [SettingsTab] = [
            .profile, .appearance, .theme, .player, .mediaSource, .mediaSelector,
            .server, .proxy, .bitTorrent, .storage, .update, .log, .mcpServer,
            .settingsBackup, .about,
        ] + (settings.debug.enabled ? [.debug] : [])

        let query = trimmedSettingsSearch
        guard !query.isEmpty else { return allTabs }
        return allTabs.filter { tab in
            tab.title.localizedCaseInsensitiveContains(query)
                || settingsSearchKeywords(for: tab).localizedCaseInsensitiveContains(query)
        }
    }

    private func settingsSearchKeywords(for tab: SettingsTab) -> String {
        switch tab {
        case .profile: "账号 资料 登录 昵称 邮箱 Bangumi 同步 扫码 登出 account profile login"
        case .appearance: "外观 语言 首页 标签 NSFW 启动页 列表动画 appearance language ui"
        case .theme: "主题 配色 深色 暗黑 夜间 纯黑 磨砂 液态玻璃 theme dark color"
        case .player: "播放 弹幕 倍速 选源 换源 锁定 验证 超时 片头 片尾 HLS 广告 画质 Anime4K 后台 字体 player danmaku"
        case .mediaSource: "数据源 订阅 网页源 CSS JSON API RSS 稀饭 樱花 media source subscription"
        case .mediaSelector: "选源偏好 分辨率 字幕 优先级 记忆源 selector preference"
        case .server: "服务器 节点 测速 延迟 server endpoint"
        case .proxy: "代理 网络 HTTP SOCKS proxy"
        case .bitTorrent: "BT BitTorrent 磁力 种子 PikPak 云盘 qBittorrent 后台保活 torrent"
        case .storage: "存储 缓存 清理 空间 storage cache"
        case .update: "检查更新 版本 发行版 update release"
        case .log: "日志 等级 OFF ERROR WARN INFO DEBUG 导出 清空 log export"
        case .mcpServer: "MCP 服务 Tailscale 局域网 端口 Token 监听地址 自检 agent"
        case .settingsBackup: "备份 恢复 导入 导出 JSON backup restore"
        case .about: "关于 版本 协议 开源 about version"
        case .debug: "调试 开发者 debug"
        }
    }

    @ViewBuilder
    private func destinationPane(for tab: SettingsTab) -> some View {
        switch tab {
        case .profile: profileSettingsPane
        case .appearance: appearancePane
        case .theme: themePane
        case .player: playerAndDanmakuPane
        case .mediaSource: mediaSourcePane
        case .mediaSelector: mediaSelectorPane
        case .server: serverPane
        case .proxy: proxyPane
        case .bitTorrent: bitTorrentPane
        case .storage: storagePane
        case .update: updatePane
        case .log: logPane
        case .mcpServer: mcpServerPane
        case .settingsBackup: backupPane
        case .about: aboutPane
        case .debug: debugPane
        }
    }

    private var settingsIndexList: some View {
        List {
            if !trimmedSettingsSearch.isEmpty {
                let matchedTabs = visibleSearchableSettingsTabs
                let matchHistory = "播放历史 playback history".localizedCaseInsensitiveContains(trimmedSettingsSearch)
                let matchWatchTogether = settings.watchTogether.enabled
                    && "一起看 watch together 房间".localizedCaseInsensitiveContains(trimmedSettingsSearch)

                if matchedTabs.isEmpty && !matchHistory && !matchWatchTogether {
                    ContentUnavailableView.search(text: trimmedSettingsSearch)
                } else {
                    Section("匹配设置（\(matchedTabs.count + (matchHistory ? 1 : 0) + (matchWatchTogether ? 1 : 0))）") {
                        ForEach(matchedTabs) { tab in
                            NavigationLink {
                                destinationPane(for: tab)
                                    .navigationTitle(tab.title)
                            } label: {
                                Label(tab.title, systemImage: tab.systemImage)
                            }
                        }
                        if matchHistory {
                            Button(action: onOpenPlaybackHistory) {
                                Label(AniL10n.string(forKey: "playback_history_title", fallback: "播放历史"), systemImage: "clock.arrow.circlepath")
                            }
                        }
                        if matchWatchTogether {
                            Button(action: onOpenWatchTogether) {
                                Label(AniL10n.string(forKey: "watch_together_title", fallback: "一起看"), systemImage: "person.2")
                            }
                        }
                    }
                }
            } else {
                if container?.isUsingFallbackInMemoryDatabase == true {
                    Section {
                        Label("本地数据库异常，当前为临时内存模式", systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.orange)
                    }
                }

                Section(AniL10n.string(forKey: "settings_tab_account", fallback: "账号")) {
                    NavigationLink {
                        profileSettingsPane
                    } label: {
                        HStack(spacing: 12) {
                            if let user = container?.sessionManager.currentUser {
                                AniAsyncImage(urlString: user.smallAvatar ?? user.mediumAvatar, contentMode: .fill)
                                    .frame(width: 38, height: 38)
                                    .clipShape(Circle())
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(user.nickname)
                                        .font(.headline)
                                    Text(user.bangumiUsername.map { "Bangumi: @\($0)" } ?? (user.email ?? SettingsTab.profile.title))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            } else {
                                Label(SettingsTab.profile.title, systemImage: SettingsTab.profile.systemImage)
                            }
                        }
                    }
                    Button(action: onOpenPlaybackHistory) {
                        Label(AniL10n.string(forKey: "playback_history_title", fallback: "播放历史"), systemImage: "clock.arrow.circlepath")
                    }
                    if settings.watchTogether.enabled {
                        Button(action: onOpenWatchTogether) {
                            Label(AniL10n.string(forKey: "watch_together_title", fallback: "一起看"), systemImage: "person.2")
                        }
                    }
                }

                Section(AniL10n.string(forKey: "settings_category_app_ui", fallback: "应用与界面")) {
                    settingsLink(.appearance) { appearancePane }
                    settingsLink(.theme) { themePane }
                }

                Section(AniL10n.string(forKey: "settings_category_data_playback", fallback: "数据源与播放")) {
                    settingsLink(.player) { playerAndDanmakuPane }
                    settingsLink(.mediaSource) { mediaSourcePane }
                    settingsLink(.mediaSelector) { mediaSelectorPane }
                }

                Section(AniL10n.string(forKey: "settings_category_network_storage", fallback: "网络与存储")) {
                    settingsLink(.server) { serverPane }
                    settingsLink(.proxy) { proxyPane }
                    settingsLink(.bitTorrent) { bitTorrentPane }
                    settingsLink(.storage) { storagePane }
                }

                Section(AniL10n.string(forKey: "settings_category_others", fallback: "其他")) {
                    settingsLink(.update) { updatePane }
                    settingsLink(.log) { logPane }
                    settingsLink(.mcpServer) { mcpServerPane }
                    settingsLink(.settingsBackup) { backupPane }
                    settingsLink(.about) { aboutPane }
                    if settings.debug.enabled {
                        settingsLink(.debug) { debugPane }
                    }
                }
            }
        }
        .modifier(OptionalSettingsSearchableModifier(externalSearchQuery: externalSearchQuery, internalSearchQuery: $settingsSearchQuery))
        .navigationTitle(AniL10n.string(forKey: "settings", fallback: "设置"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.large)
        #endif
    }

    private func settingsLink<Content: View>(_ tab: SettingsTab, @ViewBuilder destination: () -> Content) -> some View {
        NavigationLink {
            destination()
                .navigationTitle(tab.title)
        } label: {
            Label(tab.title, systemImage: tab.systemImage)
        }
    }

    private var profileSettingsPane: some View {
        Form {
            if let user = container?.sessionManager.currentUser {
                Section(AniL10n.string(forKey: "settings_account_profile_account_management", fallback: "账号")) {
                    HStack {
                        TextField(
                            AniL10n.string(forKey: "settings_account_profile_nickname", fallback: "昵称"),
                            text: $nicknameDraft
                        )
                        Button(AniL10n.string(forKey: "settings_media_source_save_button", fallback: "保存")) {
                            Task { await saveNickname() }
                        }
                        .disabled(isSavingProfile || nicknameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || nicknameDraft == user.nickname)
                    }
                    if let email = user.email {
                        LabeledContent(AniL10n.string(forKey: "settings_account_profile_email", fallback: "邮箱"), value: email)
                    }
                    if let bgm = user.bangumiUsername {
                        LabeledContent("Bangumi", value: "@\(bgm)")
                    }
                    if let profileStatusMessage {
                        Text(profileStatusMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Section("同步与设备") {
                    Button(AniL10n.string(forKey: "bangumi_merge_title", fallback: "解决 Bangumi 冲突"), action: onOpenBangumiMerge)
                    Button {
                        Task { await triggerBangumiFullSync() }
                    } label: {
                        HStack {
                            Text("立即触发 Bangumi 全量同步")
                            Spacer()
                            if isTriggeringFullSync { ProgressView().controlSize(.small) }
                        }
                    }
                    .disabled(isTriggeringFullSync)
                    NavigationLink("Bangumi 同步命令队列") {
                        BangumiSyncQueueView(container: container)
                    }
                    if let bangumiSyncStatus {
                        Text(bangumiSyncStatus)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Button("扫码登录其他设备", action: onOpenQRScan)
                }
                Section("账号安全与绑定") {
                    HStack {
                        SecureField("新密码", text: $newPassword)
                        Button("设置密码") {
                            Task { await setPassword() }
                        }
                        .disabled(isUpdatingPassword || newPassword.isEmpty)
                    }
                    if user.email != nil {
                        Button("解绑邮箱", role: .destructive) {
                            pendingAccountAction = .unbindEmail
                        }
                        .disabled(isPerformingAccountAction)
                    }
                    if user.bangumiUsername != nil {
                        Button("解绑 Bangumi", role: .destructive) {
                            pendingAccountAction = .unbindBangumi
                        }
                        .disabled(isPerformingAccountAction)
                    }
                    Button("注销账号", role: .destructive) {
                        pendingAccountAction = .deleteAccount
                    }
                    .disabled(isPerformingAccountAction)
                }
                Section {
                    Button(AniL10n.string(forKey: "settings_account_logout", fallback: "退出登录"), role: .destructive) {
                        Task {
                            do {
                                try await container?.sessionManager.signOut()
                            } catch {
                                profileStatusMessage = error.localizedDescription
                            }
                        }
                    }
                }
            } else {
                Section {
                    Button(AniL10n.string(forKey: "settings_account_login_register", fallback: "登录 / 注册"), action: onOpenLogin)
                }
            }
        }
        .navigationTitle(SettingsTab.profile.title)
        .onAppear {
            if let nick = container?.sessionManager.currentUser?.nickname, nicknameDraft.isEmpty {
                nicknameDraft = nick
            }
        }
        .alert(
            pendingAccountAction?.title ?? "",
            isPresented: Binding(
                get: { pendingAccountAction != nil },
                set: { if !$0 { pendingAccountAction = nil } }
            ),
            presenting: pendingAccountAction
        ) { action in
            Button(action.confirmButtonTitle, role: .destructive) {
                Task { await performAccountAction(action) }
            }
            Button("取消", role: .cancel) {}
        } message: { action in
            Text(action.message)
        }
    }

    private var appearancePane: some View {
        Form {
            Section("语言") {
                Picker("应用语言", selection: Binding(
                    get: { settings.ui.appLanguageTag ?? "" },
                    set: { settings.ui.appLanguageTag = $0.isEmpty ? nil : $0 }
                )) {
                    Text("跟随系统").tag("")
                    Text("简体中文").tag("zh-Hans")
                    Text("繁體中文").tag("zh-Hant")
                    Text("香港繁體").tag("zh-HK")
                    Text("English").tag("en")
                }
            }
            Section("显示") {
                Toggle("优先显示原版（日文）标题", isOn: $settings.ui.useOriginalTitle)
                Toggle("显示剧集缩略图", isOn: $settings.ui.showEpisodeImages)
                Toggle("追番列表动画", isOn: $settings.ui.enableCollectionListAnimation)
                Picker("NSFW 内容", selection: $settings.ui.nsfwMode) {
                    Text("隐藏").tag(NsfwDisplayMode.hide)
                    Text("模糊").tag(NsfwDisplayMode.blur)
                    Text("显示").tag(NsfwDisplayMode.display)
                }
                Picker("剧集进度样式", selection: $settings.ui.episodeProgressTheme) {
                    Text("按钮").tag(EpisodeListProgressTheme.action)
                    Text("点亮").tag(EpisodeListProgressTheme.lightUp)
                }
            }
        }
    }

    private var themePane: some View {
        Form {
            Section("色彩模式") {
                Picker("深色模式", selection: $settings.theme.darkMode) {
                    Text("跟随系统").tag(DarkModePreference.auto)
                    Text("浅色").tag(DarkModePreference.light)
                    Text("深色").tag(DarkModePreference.dark)
                }
                Toggle("OLED 纯黑背景", isOn: $settings.theme.useBlackBackground)
                Toggle("播放页始终深色", isOn: $settings.theme.alwaysDarkInEpisodePage)
                Toggle("毛玻璃质感", isOn: $settings.theme.enableFrostedGlassEffect)
                Toggle("番剧封面动态主题色", isOn: $settings.theme.useDynamicSubjectPageTheme)
            }
            Section("主题强调色") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 40))], spacing: 12) {
                    ForEach(AniThemePalette.seedColorOptionsARGB, id: \.self) { argb in
                        Button {
                            settings.theme.seedColorARGB = argb
                        } label: {
                            Circle()
                                .fill(Color(argb: argb))
                                .frame(width: 34, height: 34)
                                .overlay {
                                    if settings.theme.seedColorARGB == argb {
                                        Image(systemName: "checkmark")
                                            .font(.caption.bold())
                                            .foregroundStyle(.white)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 6)
            }
        }
    }

    private var playerAndDanmakuPane: some View {
        Form {
            Section("播放") {
                Toggle("记住播放倍速", isOn: $settings.videoScaffold.rememberPlaybackSpeed)
                Toggle("选择数据源后自动关闭选源窗", isOn: $settings.videoScaffold.hideSelectorOnSelect)
                Toggle("失败时自动切换片源", isOn: $settings.videoScaffold.autoSwitchMediaOnPlayerError)
                Toggle("手动选源后锁定（不自动换源）", isOn: $settings.videoScaffold.lockManualSourceSelection)
                Picker("验证等待超时", selection: $settings.videoScaffold.captchaTimeoutSeconds) {
                    Text("60 秒").tag(60)
                    Text("120 秒").tag(120)
                    Text("180 秒").tag(180)
                    Text("300 秒").tag(300)
                }
                Toggle("自动播放下一集", isOn: $settings.videoScaffold.autoPlayNext)
                Toggle("自动标记已看（90%）", isOn: $settings.videoScaffold.autoMarkDone)
                Toggle("自动跳过片头片尾", isOn: $settings.videoScaffold.autoSkipOpEd)
                Picker("快进倍速", selection: $settings.videoScaffold.fastForwardSpeed) {
                    Text("1.5x").tag(Float(1.5))
                    Text("2.0x").tag(Float(2.0))
                    Text("2.5x").tag(Float(2.5))
                    Text("3.0x").tag(Float(3.0))
                }
                Picker("片头片尾跳过时长", selection: $settings.videoScaffold.opEdSkipDurationSeconds) {
                    Text("80 秒").tag(80)
                    Text("85 秒").tag(85)
                    Text("90 秒").tag(90)
                }
                Picker("HLS 广告过滤", selection: $settings.videoScaffold.hlsAdFilteringMode) {
                    Text("智能").tag(HlsAdFilteringMode.smart)
                    Text("全部数据源").tag(HlsAdFilteringMode.all)
                    Text("关闭").tag(HlsAdFilteringMode.off)
                }
                Picker("默认画质增强", selection: $settings.videoScaffold.videoEnhancementDefaultMode) {
                    Text("关闭").tag(VideoEnhancementMode.off)
                    Text("性能优先").tag(VideoEnhancementMode.performance)
                    Text("画质优先").tag(VideoEnhancementMode.quality)
                }
                Toggle(AniL10n.string(forKey: "player_prefer_avplayer", fallback: "Use AVPlayer for new playback screens"), isOn: $settings.videoScaffold.preferAVPlayer)
                    .onChange(of: settings.videoScaffold.preferAVPlayer) { _, useAVPlayer in
                        if !useAVPlayer && settings.videoScaffold.backgroundBehavior == .autoPictureInPicture {
                            settings.videoScaffold.backgroundBehavior = .pause
                        }
                    }
                Text(AniL10n.string(forKey: "player_avplayer_tip", fallback: "AVPlayer enables Picture in Picture for supported MP4 and HLS streams. Use MPV for formats such as MKV."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Picker("后台播放行为", selection: $settings.videoScaffold.backgroundBehavior) {
                    if settings.videoScaffold.preferAVPlayer {
                        Text("自动画中画").tag(BackgroundPlaybackBehavior.autoPictureInPicture)
                    }
                    Text("暂停").tag(BackgroundPlaybackBehavior.pause)
                    Text("后台音频").tag(BackgroundPlaybackBehavior.backgroundAudio)
                }
            }
            Section("弹幕") {
                Toggle("启用弹幕", isOn: $settings.danmaku.enabled)
                Toggle("自动加载弹幕", isOn: $settings.danmaku.autoLoad)
                Toggle("发送弹幕时暂停视频", isOn: $settings.videoScaffold.pauseVideoOnEditDanmaku)
                Toggle("允许彩色弹幕", isOn: $settings.danmaku.enableColor)
                Toggle("滚动弹幕", isOn: $settings.danmaku.enableFloating)
                Toggle("顶部弹幕", isOn: $settings.danmaku.enableTop)
                Toggle("底部弹幕", isOn: $settings.danmaku.enableBottom)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("字号")
                        Spacer()
                        Text("\(Int(settings.danmaku.fontSize))")
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $settings.danmaku.fontSize, in: 12...32, step: 1)
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("不透明度")
                        Spacer()
                        Text("\(Int((settings.danmaku.alpha * 100).rounded()))%")
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $settings.danmaku.alpha, in: 0.2...1.0, step: 0.05)
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("描边")
                        Spacer()
                        Text(String(format: "%.1f", settings.danmaku.strokeWidth))
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $settings.danmaku.strokeWidth, in: 0...6, step: 0.5)
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("速度")
                        Spacer()
                        Text("\(Int(settings.danmaku.speedPointsPerSecond)) pt/s")
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $settings.danmaku.speedPointsPerSecond, in: 60...260, step: 10)
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("显示区域")
                        Spacer()
                        Text("\(Int((settings.danmaku.displayAreaFraction * 100).rounded()))%")
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $settings.danmaku.displayAreaFraction, in: 0.25...1.0, step: 0.05)
                }
                Toggle("启用正则过滤", isOn: $settings.danmaku.enableRegexFilter)
                Toggle("使用云端过滤弹幕池", isOn: $settings.danmaku.useServerFilteredPool)
                Picker("简繁转换", selection: $settings.danmaku.textConversion) {
                    ForEach(DanmakuTextConversionMode.allCases, id: \.self) { mode in
                        Text(danmakuTextConversionLabel(mode)).tag(mode)
                    }
                }
            }
            Section("\(AniL10n.string(forKey: "settings_danmaku_add_regex_filter", fallback: "正则过滤规则"))（\(settings.danmakuRegexFilters.count)）") {
                ForEach($settings.danmakuRegexFilters) { $filter in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(filter.name.isEmpty ? filter.regex : filter.name)
                                .font(.subheadline)
                            Text(filter.regex)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: $filter.enabled)
                            .labelsHidden()
                    }
                }
                .onDelete { offsets in
                    settings.danmakuRegexFilters.remove(atOffsets: offsets)
                }

                TextField("规则名称（可选）", text: $newRegexName)
                HStack {
                    TextField("正则表达式", text: $newRegexPattern)
                        .font(.subheadline.monospaced())
                    Button(AniL10n.string(forKey: "settings_danmaku_add_regex", fallback: "添加")) {
                        addRegexFilter()
                    }
                    .disabled(newRegexPattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                #if canImport(UIKit)
                Button("导出规则到剪贴板") {
                    UIPasteboard.general.string = settings.danmakuRegexFilters.map(\.regex).joined(separator: "\n")
                    regexErrorMessage = nil
                    regexStatusMessage = "已导出 \(settings.danmakuRegexFilters.count) 条规则到剪贴板"
                }
                .disabled(settings.danmakuRegexFilters.isEmpty)

                Button("从剪贴板导入规则") {
                    importRegexFiltersFromClipboard()
                }
                #endif
                if let regexErrorMessage {
                    Text(regexErrorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                if let regexStatusMessage {
                    Text(regexStatusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Section(AniL10n.string(forKey: "watch_together_title", fallback: "一起看")) {
                Toggle("启用一起看", isOn: $settings.watchTogether.enabled)
            }
        }
    }

    private var mediaSourcePane: some View {
        Form {
            Section("订阅（\(mediaSourceSnapshot.subscriptions.count)）") {
                ForEach(mediaSourceSnapshot.subscriptions) { sub in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(sub.displayName)
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            if let count = sub.lastSourceCount {
                                Text("\(count) 个数据源")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Button {
                                Task { await refreshSingleSubscription(id: sub.subscriptionId) }
                            } label: {
                                Image(systemName: "arrow.clockwise")
                            }
                            .buttonStyle(.borderless)
                        }
                        Text(sub.url)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        if let err = sub.lastError {
                            Text(err)
                                .font(.caption2)
                                .foregroundStyle(.red)
                                .lineLimit(2)
                        }
                    }
                    .swipeActions {
                        Button(role: .destructive) {
                            Task {
                                try? await container?.mediaSourceManager.removeSubscription(id: sub.subscriptionId)
                                await reloadMediaSources()
                            }
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }

                HStack {
                    TextField("https://.../subs.json", text: $newSubscriptionURL)
                        .textFieldStyle(.roundedBorder)
                    Button("添加") {
                        Task { await addSubscription() }
                    }
                    .disabled(newSubscriptionURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSyncingSubscriptions)
                }

                Button {
                    Task { await refreshAllSubscriptions() }
                } label: {
                    HStack {
                        Text("刷新全部订阅")
                        Spacer()
                        if isSyncingSubscriptions { ProgressView().controlSize(.small) }
                    }
                }
                .disabled(isSyncingSubscriptions)
            }

            Section("已安装数据源（\(mediaSourceSnapshot.instances.count)）") {
                if mediaSourceSnapshot.instances.isEmpty {
                    Text("暂无已安装数据源")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(mediaSourceSnapshot.instances) { inst in
                        HStack {
                            Button {
                                onOpenEditSource(inst.factoryId, inst.instanceId)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(inst.displayName)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.primary)
                                    Text(inst.factoryId)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { inst.enabled },
                                set: { enabled in
                                    Task {
                                        try? await container?.mediaSourceManager.setSourceEnabled(instanceId: inst.instanceId, enabled: enabled)
                                        await reloadMediaSources()
                                    }
                                }
                            ))
                            .labelsHidden()
                        }
                        .swipeActions {
                            Button(role: .destructive) {
                                Task {
                                    try? await container?.mediaSourceManager.deleteSource(instanceId: inst.instanceId)
                                    await reloadMediaSources()
                                }
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
            }

            Section("添加自定义数据源") {
                Button("RSS BT 数据源 (rss)") {
                    onOpenEditSource("rss", UUID().uuidString)
                }
                Button("CSS 选择器数据源 (web-selector)") {
                    onOpenEditSource("web-selector", UUID().uuidString)
                }
                Button("JSON API 数据源 (json-api)") {
                    onOpenEditSource("json-api", UUID().uuidString)
                }
                Button("Jellyfin / Emby 服务器") {
                    onOpenEditSource("jellyfin", UUID().uuidString)
                }
                Button("Ikaros 服务器") {
                    onOpenEditSource("ikaros", UUID().uuidString)
                }
            }
        }
        .task { await reloadMediaSources() }
    }

    private var mediaSelectorPane: some View {
        Form {
            Section {
                Toggle(AniL10n.string(forKey: "source_fast_start"), isOn: $settings.mediaSelector.fastStart)
                Toggle(AniL10n.string(forKey: "source_learn"), isOn: $settings.mediaSelector.learnSourceQuality)
                Toggle(AniL10n.string(forKey: "source_auto_checks"), isOn: $settings.mediaSelector.automaticSourceChecks)
                    .disabled(!settings.mediaSelector.learnSourceQuality)
                Toggle(AniL10n.string(forKey: "source_dedup"), isOn: $settings.mediaSelector.deduplicateSources)
                Toggle(AniL10n.string(forKey: "source_cache"), isOn: $settings.mediaSelector.cacheEpisodeLists)
                Toggle(AniL10n.string(forKey: "source_defer"), isOn: $settings.mediaSelector.deferVerification)
                    .disabled(!settings.videoScaffold.autoSwitchMediaOnPlayerError)
                Toggle(AniL10n.string(forKey: "source_parallel"), isOn: $settings.mediaSelector.parallelResolution)
                    .disabled(!settings.mediaSelector.fastStart || !settings.videoScaffold.autoSwitchMediaOnPlayerError)
                Toggle(AniL10n.string(forKey: "source_warm"), isOn: $settings.mediaSelector.preloadOnWiFi)
                    .disabled(!settings.mediaSelector.cacheEpisodeLists)
                Stepper(value: $settings.mediaSelector.searchConcurrency, in: 2...10) {
                    LabeledContent(AniL10n.string(forKey: "source_limit"), value: String(settings.mediaSelector.searchConcurrency))
                }
            } header: {
                Text(AniL10n.string(forKey: "source_search_strategy"))
            } footer: {
                Text(AniL10n.string(forKey: "source_help"))
            }
            Section(AniL10n.string(forKey: "source_health")) {
                ForEach(mediaSourceSnapshot.instances) { source in
                    if let stats = sourceStats[source.instanceId] {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(source.displayName)
                            Text(String(format: AniL10n.string(forKey: "source_counts"),
                                        stats.ready, stats.failures, stats.challenges, stats.prompts))
                                .font(.caption).foregroundStyle(.secondary)
                            if stats.searches > 0 {
                                Text(String(format: AniL10n.string(forKey: "source_checks"),
                                            stats.hits, stats.searches, stats.searchErrors))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            if stats.searches > stats.searchErrors {
                                Text(String(format: AniL10n.string(forKey: "source_search_time"), stats.searchLatency))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            if stats.retrySeconds(at: Date()) > 0 {
                                Text(String(format: AniL10n.string(forKey: "source_pause"), stats.retrySeconds(at: Date())))
                                    .font(.caption).foregroundStyle(.orange)
                            }
                            if stats.ready > 0 {
                                Text(String(format: AniL10n.string(forKey: "source_latency"), stats.latency))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Button(AniL10n.string(forKey: "source_clear")) {
                    Task {
                        await container?.mediaSourceManager.discovery.clear()
                        sourceStats = [:]
                    }
                }
            }
            .task {
                await reloadMediaSources()
                while !Task.isCancelled {
                    sourceStats = await container?.mediaSourceManager.discovery.statistics() ?? [:]
                    do { try await Task.sleep(for: .seconds(5)) } catch { return }
                }
            }
            Section("默认偏好") {
                Picker("首选清晰度", selection: Binding(
                    get: { settings.mediaSelector.preferredResolution ?? "1080P" },
                    set: { settings.mediaSelector.preferredResolution = $0 }
                )) {
                    Text("4K / 2160P").tag("2160P")
                    Text("1080P").tag("1080P")
                    Text("720P").tag("720P")
                }
                Picker("首选字幕语言", selection: Binding(
                    get: { settings.mediaSelector.preferredSubtitleLanguage ?? "CHS" },
                    set: { settings.mediaSelector.preferredSubtitleLanguage = $0 }
                )) {
                    Text("简体中文 (CHS)").tag("CHS")
                    Text("繁体中文 (CHT)").tag("CHT")
                    Text("日语 (JPN)").tag("JPN")
                }
            }
        }
    }

    private var serverPane: some View {
        Form {
            Section("Animeko API 与弹幕节点") {
                ForEach(AniServers.orderedEndpoints(), id: \.absoluteString) { url in
                    Button {
                        settings.preferredServerURL = url.absoluteString
                    } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(url.host ?? url.absoluteString)
                                    .foregroundStyle(.primary)
                                if let latency = latencyByServer[url.absoluteString] {
                                    Text(latency)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if settings.preferredServerURL == url.absoluteString {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                    }
                }
                Button("测速全部节点") {
                    Task { await probeServerLatency() }
                }
            }
        }
    }

    private var proxyPane: some View {
        Form {
            Section("代理模式") {
                Picker("模式", selection: Binding(
                    get: { settings.proxy.mode },
                    set: { newMode in
                        settings.proxy = HTTPProxyConfiguration(
                            mode: newMode,
                            url: settings.proxy.url,
                            username: settings.proxy.username,
                            password: settings.proxy.password
                        )
                    }
                )) {
                    Text("跟随系统").tag(HTTPProxyConfiguration.Mode.system)
                    Text("自定义").tag(HTTPProxyConfiguration.Mode.custom)
                    Text("禁用").tag(HTTPProxyConfiguration.Mode.disabled)
                }
                if settings.proxy.mode == .custom {
                    TextField("代理 URL", text: Binding(
                        get: { settings.proxy.url },
                        set: { newURL in
                            settings.proxy = HTTPProxyConfiguration(
                                mode: .custom,
                                url: newURL,
                                username: settings.proxy.username,
                                password: settings.proxy.password
                            )
                        }
                    ))
                }
            }
            Section("连通性") {
                Button {
                    Task { await testProxyConnectivity() }
                } label: {
                    HStack {
                        Text("测试代理连通性")
                        Spacer()
                        if isTestingProxy { ProgressView().controlSize(.small) }
                    }
                }
                .disabled(isTestingProxy)
                if let proxyTestStatus {
                    Text(proxyTestStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var bitTorrentPane: some View {
        let clampedMaxConnections = min(max(settings.bitTorrent.maxConnections, 1), 12)
        return Form {
            Section("BT 策略与引擎") {
                Toggle("启用 BT 数据源（RSS / 磁力 / 种子）", isOn: $settings.bitTorrent.enabled)
                Toggle("优先使用 PikPak 云播（支持 MKV）", isOn: $settings.bitTorrent.preferCloudPlayback)
                torrentBackgroundHelp
                Stepper(
                    "最多发现节点数：\(clampedMaxConnections)",
                    value: Binding(
                        get: { min(max(settings.bitTorrent.maxConnections, 1), 12) },
                        set: { settings.bitTorrent.maxConnections = min(max($0, 1), 12) }
                    ),
                    in: 1...12
                )
                Button {
                    Task { await syncPeerFilterRules() }
                } label: {
                    HStack {
                        Text("同步 BT Peer 过滤规则")
                        Spacer()
                        if isSyncingPeerFilterRules { ProgressView().controlSize(.small) }
                    }
                }
                .disabled(isSyncingPeerFilterRules || container == nil)
                if let peerFilterStatusMessage {
                    Text(peerFilterStatusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("PikPak 云盘 BT 秒播") {
                if hasStoredPikPakTokens {
                    LabeledContent("登录状态", value: "已登录（\(settings.bitTorrent.pikpakEmail.isEmpty ? "PikPak" : settings.bitTorrent.pikpakEmail)）")
                    Button("退出 PikPak 登录", role: .destructive) {
                        Task { await signOutPikPak() }
                    }
                } else {
                    #if canImport(WebKit) && canImport(UIKit)
                    Button {
                        pikpakWebLoginURL = URL(string: "https://mypikpak.com/drive/login")!
                        showPikPakWebLoginSheet = true
                    } label: {
                        Label("网页登录 PikPak（推荐）", systemImage: "safari")
                            .font(.subheadline.weight(.semibold))
                    }
                    #endif
                    TextField("PikPak 邮箱 / 手机号", text: $settings.bitTorrent.pikpakEmail)
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                    SecureField("PikPak 密码", text: $pikpakPassword)
                    Button {
                        Task { await signInPikPak() }
                    } label: {
                        HStack {
                            Text("账号密码登录")
                            Spacer()
                            if isSigningInPikPak { ProgressView().controlSize(.small) }
                        }
                    }
                    .disabled(isSigningInPikPak || settings.bitTorrent.pikpakEmail.isEmpty || pikpakPassword.isEmpty)
                }
                if let pikpakStatusMessage {
                    Text(pikpakStatusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("qBittorrent 远程 NAS / VPS") {
                Toggle("同步推送 BT 任务到 qBittorrent", isOn: $settings.bitTorrent.qbtEnabled)
                TextField("WebUI 地址 (如 http://192.168.1.2:8080)", text: $settings.bitTorrent.qbtServerURL)
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .autocorrectionDisabled()
                TextField("用户名", text: $settings.bitTorrent.qbtUsername)
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .autocorrectionDisabled()
                SecureField("密码", text: $qbtPasswordDraft)
                TextField("Alist / Nginx 直链前缀（可选）", text: $settings.bitTorrent.qbtStreamBaseURL)
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .autocorrectionDisabled()
                Button("保存 qBittorrent 密码") {
                    Task { await saveQBittorrentPassword() }
                }
                .disabled(settings.bitTorrent.qbtServerURL.isEmpty)
                Button {
                    Task { await testQbtConnection() }
                } label: {
                    HStack {
                        Text("测试 qBittorrent 连接")
                        Spacer()
                        if isTestingQbt { ProgressView().controlSize(.small) }
                    }
                }
                .disabled(isTestingQbt || settings.bitTorrent.qbtServerURL.isEmpty)
                if let qbtStatusMessage {
                    Text(qbtStatusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("一键添加内置 BT RSS 源") {
                ForEach(RssMediaSourceConfig.presets, id: \.id) { preset in
                    Button {
                        Task {
                            let record = MediaSourceInstanceRecord(
                                instanceId: "preset-rss-\(preset.id)",
                                factoryId: "rss",
                                displayName: preset.name,
                                enabled: true,
                                tags: ["bt", "rss"],
                                payload: .rss(RssMediaSourceConfig(searchURLTemplate: preset.url))
                            )
                            try? await container?.mediaSourceManager.upsertCustomSource(record)
                            await reloadMediaSources()
                        }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(preset.name)
                                    .foregroundStyle(.primary)
                                Text(preset.url)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            if mediaSourceSnapshot.instances.contains(where: { $0.instanceId == "preset-rss-\(preset.id)" }) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                            } else {
                                Image(systemName: "plus.circle")
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                    }
                }
            }
        }
        .task {
            await loadBitTorrentCredentials()
        }
    }

    private var torrentBackgroundHelp: some View {
        let message: String
        #if os(iOS)
        if #available(iOS 26.0, *) {
            message = AniL10n.string(
                forKey: "bt_background_settings_help",
                fallback: "In Downloads, you can ask iOS to continue an active BitTorrent download in the background."
            )
        } else {
            message = AniL10n.string(forKey: "bt_foreground_only", fallback: "Local BT pauses in the background.")
        }
        #else
        message = AniL10n.string(forKey: "bt_foreground_only", fallback: "Local BT pauses in the background.")
        #endif
        return Text(message).font(.footnote).foregroundStyle(.secondary)
    }

    private var storagePane: some View {
        Form {
            Section("图片与本地缓存") {
                Button("清除图片缓存", role: .destructive) {
                    AniDesignTokens.defaultImagePipeline.cache.removeAll()
                }
            }
        }
    }

    private var updatePane: some View {
        Form {
            Section("应用版本") {
                LabeledContent("版本", value: "0.1 (SwiftUI)")
                LabeledContent("平台", value: "iOS / iPadOS 17+")
                Button {
                    Task { await checkForUpdates() }
                } label: {
                    HStack {
                        Text("检查更新")
                        Spacer()
                        if isCheckingUpdates { ProgressView().controlSize(.small) }
                    }
                }
                .disabled(isCheckingUpdates || container == nil)
                if let updateStatusMessage {
                    Text(updateStatusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if let availableUpdates, !availableUpdates.isEmpty {
                Section("可用更新") {
                    ForEach(availableUpdates, id: \.version) { update in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(update.version)
                                .font(.headline)
                            if !update.description.isEmpty {
                                Text(update.description)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if let firstURL = update.downloadUrlAlternatives.compactMap({ URL(string: $0) }).first {
                                Link("下载更新", destination: firstURL)
                                    .font(.caption.weight(.medium))
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
    }

    private var logPane: some View {
        Form {
            Section("日志等级") {
                Picker("记录等级", selection: $settings.logLevel) {
                    ForEach(AniLogLevel.allCases, id: \.self) { level in
                        Text(level.label).tag(level)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section("导出与管理") {
                Button {
                    Task {
                        guard let data = await container?.logWriter.exportCombinedLogsData() else { return }
                        logExportDocument = AniLogTextDocument(data: data)
                        showLogFileExporter = true
                    }
                } label: {
                    Label("导出日志 (.log)", systemImage: "square.and.arrow.up")
                }
                .disabled(container == nil)

                Button("清空全部日志", role: .destructive) {
                    Task {
                        await container?.logWriter.clearAllLogs()
                        selectedLogContent = ""
                        logFiles = await container?.logWriter.listLogFiles() ?? []
                        logStatusMessage = "已清空本地日志文件。"
                    }
                }
                .disabled(logFiles.isEmpty)

                if let logStatusMessage {
                    Text(logStatusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("日志文件（\(logFiles.count)）") {
                if logFiles.isEmpty {
                    Text(settings.logLevel == .off ? "当前日志等级为 OFF，未写入日志文件" : "暂无日志文件")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(logFiles, id: \.self) { url in
                        HStack {
                            Button(url.lastPathComponent) {
                                Task {
                                    selectedLogContent = (try? await container?.logWriter.readLog(at: url)) ?? ""
                                }
                            }
                            Spacer()
                            ShareLink(item: url) {
                                Image(systemName: "square.and.arrow.up")
                            }
                        }
                    }
                }
            }
            if !selectedLogContent.isEmpty {
                Section("日志预览") {
                    Text(selectedLogContent)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
            }
        }
        .fileExporter(
            isPresented: $showLogFileExporter,
            document: logExportDocument ?? AniLogTextDocument(data: Data()),
            contentType: .plainText,
            defaultFilename: Self.defaultLogFilename()
        ) { result in
            switch result {
            case .success(let url):
                logStatusMessage = "已导出日志：\(url.lastPathComponent)"
            case .failure(let error):
                logStatusMessage = "导出失败：\(error.localizedDescription)"
            }
        }
        .task {
            logFiles = await container?.logWriter.listLogFiles() ?? []
        }
    }

    private static func defaultLogFilename() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmm"
        return "Animeko-Logs-\(formatter.string(from: Date())).log"
    }

    private var mcpServerPane: some View {
        let activePort = Int(mcpStatus.port ?? UInt16(max(1024, min(settings.mcpServer.port, 65535))))
        return Form {
            Section("服务状态") {
                Toggle("启用 MCP 服务", isOn: Binding(
                    get: { settings.mcpServer.enabled },
                    set: { newValue in
                        settings.mcpServer.enabled = newValue
                        Task { await syncMCPServerState() }
                    }
                ))

                HStack {
                    Text("运行状态")
                    Spacer()
                    HStack(spacing: 6) {
                        Circle()
                            .fill(mcpStatus.isRunning ? Color.green : Color.secondary.opacity(0.5))
                            .frame(width: 8, height: 8)
                        Text(mcpStatus.isRunning ? "运行中 · \(mcpStatus.bindHost):\(String(activePort))" : "已停止")
                            .font(.subheadline)
                            .foregroundStyle(mcpStatus.isRunning ? .green : .secondary)
                    }
                }

                if mcpStatus.requestCount > 0 {
                    LabeledContent("已处理请求", value: "\(mcpStatus.requestCount) 次")
                }
                if let lastTool = mcpStatus.lastToolName {
                    LabeledContent("最近调用", value: lastTool)
                }
                if let err = mcpStatus.lastError, !err.isEmpty {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                if let mcpStatusMessage {
                    Text(mcpStatusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("连接地址（Tailscale / 局域网）") {
                if mcpStatus.endpoints.isEmpty {
                    Text("未检测到可用网络地址")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(mcpStatus.endpoints) { endpoint in
                        let url = endpoint.mcpURL(port: activePort)
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(endpoint.kind.label)
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(
                                            (endpoint.kind == .tailscale ? Color.accentColor : Color.secondary).opacity(0.16),
                                            in: Capsule()
                                        )
                                        .foregroundStyle(endpoint.kind == .tailscale ? Color.accentColor : .secondary)
                                    Text(endpoint.interfaceName)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Text(url)
                                    .font(.caption.monospaced())
                                    .textSelection(.enabled)
                            }
                            Spacer()
                            #if canImport(UIKit)
                            Button {
                                UIPasteboard.general.string = url
                                mcpStatusMessage = "已复制地址：\(url)"
                            } label: {
                                Image(systemName: "doc.on.doc")
                            }
                            .buttonStyle(.borderless)
                            #endif
                        }
                    }
                }

                #if canImport(UIKit)
                Button {
                    let configJSON = buildMCPClientConfigJSON(port: activePort)
                    UIPasteboard.general.string = configJSON
                    mcpStatusMessage = "已复制 MCP 客户端配置 JSON"
                } label: {
                    Label("复制 MCP 客户端配置 JSON", systemImage: "doc.on.clipboard")
                }
                #endif

                Button {
                    Task {
                        mcpStatus = await container?.mcpServer.status() ?? AniMCPServerStatus()
                    }
                } label: {
                    Label("刷新网络地址与状态", systemImage: "arrow.clockwise")
                }

                Button {
                    Task { await runMCPSelfTest(port: activePort) }
                } label: {
                    HStack {
                        Label("本机连通性自检", systemImage: "checkmark.shield")
                        Spacer()
                        if isTestingMCP { ProgressView().controlSize(.small) }
                    }
                }
                .disabled(isTestingMCP || !mcpStatus.isRunning)

                if let mcpSelfTestResult {
                    Text(mcpSelfTestResult)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }

            Section("监听地址、端口与鉴权") {
                HStack {
                    Text("监听地址")
                    Spacer()
                    TextField("0.0.0.0", text: $mcpBindHostDraft)
                        #if os(iOS)
                        .keyboardType(.numbersAndPunctuation)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                        .multilineTextAlignment(.trailing)
                        .frame(width: 130)
                    Menu {
                        Button("0.0.0.0（全部网卡，推荐）") {
                            mcpBindHostDraft = "0.0.0.0"
                            settings.mcpServer.bindHost = "0.0.0.0"
                            Task { await syncMCPServerState() }
                        }
                        ForEach(mcpStatus.endpoints) { ep in
                            Button("\(ep.ipAddress)（\(ep.kind.label) · \(ep.interfaceName)）") {
                                mcpBindHostDraft = ep.ipAddress
                                settings.mcpServer.bindHost = ep.ipAddress
                                Task { await syncMCPServerState() }
                            }
                        }
                    } label: {
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption)
                    }
                }

                HStack {
                    Text("监听端口")
                    Spacer()
                    TextField("38421", text: $mcpPortDraft)
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif
                        .multilineTextAlignment(.trailing)
                        .frame(width: 90)
                    Button("应用") {
                        let cleanHost = mcpBindHostDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                        settings.mcpServer.bindHost = cleanHost.isEmpty ? MCPServerSettings.defaultBindHost : cleanHost
                        mcpBindHostDraft = settings.mcpServer.bindHost
                        let parsed = Int(mcpPortDraft.trimmingCharacters(in: .whitespacesAndNewlines)) ?? MCPServerSettings.defaultPort
                        let clamped = max(1024, min(parsed, 65535))
                        settings.mcpServer.port = clamped
                        mcpPortDraft = String(clamped)
                        Task { await syncMCPServerState() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Toggle("启用 Bearer Token 鉴权", isOn: Binding(
                    get: { settings.mcpServer.requireAuth },
                    set: { newValue in
                        settings.mcpServer.requireAuth = newValue
                        Task { await syncMCPServerState() }
                    }
                ))

                if settings.mcpServer.requireAuth {
                    HStack {
                        Text(mcpAuthToken.isEmpty ? "未生成" : mcpAuthToken)
                            .font(.caption.monospaced())
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                        Spacer()
                        #if canImport(UIKit)
                        if !mcpAuthToken.isEmpty {
                            Button {
                                UIPasteboard.general.string = mcpAuthToken
                                mcpStatusMessage = "已复制 Token"
                            } label: {
                                Image(systemName: "doc.on.doc")
                            }
                            .buttonStyle(.borderless)
                        }
                        #endif
                    }

                    Button("重新生成 Token") {
                        Task {
                            guard let container else { return }
                            let fresh = MCPServerSettings.generateRandomToken()
                            do {
                                try await container.credentialsManager.saveMCPToken(fresh)
                                mcpAuthToken = fresh
                                await container.mcpServer.updateAuth(authToken: fresh, requireAuth: settings.mcpServer.requireAuth)
                                mcpStatusMessage = "已生成新 Token"
                            } catch {
                                mcpStatusMessage = error.localizedDescription
                            }
                        }
                    }
                }
            }

            Section("支持的工具能力") {
                Label("数据源管理：查看、添加/同步订阅、导入订阅 JSON、新增 CSS / JSON-API / RSS 源、启停与真机实测", systemImage: "antenna.radiowaves.left.and.right")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Label("日志分析：远程调整日志等级、按条件读取真机日志、一键聚类分析错误与排查建议", systemImage: "doc.text.magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .task {
            mcpBindHostDraft = settings.mcpServer.bindHost
            mcpPortDraft = String(settings.mcpServer.port)
            mcpAuthToken = (try? await container?.credentialsManager.loadMCPToken()) ?? ""
            mcpStatus = await container?.mcpServer.status() ?? AniMCPServerStatus()
        }
    }

    private func runMCPSelfTest(port: Int) async {
        isTestingMCP = true
        defer { isTestingMCP = false }

        var targets: [(String, String)] = [("本机", "127.0.0.1")]
        for ep in mcpStatus.endpoints where ep.ipAddress != "127.0.0.1" {
            targets.append(("\(ep.kind.label) \(ep.interfaceName)", ep.ipAddress))
        }

        var lines: [String] = []
        for (label, ip) in targets {
            #if canImport(Darwin)
            let result = await AniMCPServer.probeHealth(host: ip, port: port)
            switch result {
            case .success(let code):
                lines.append("✓ \(label) (\(ip):\(String(port))) -> HTTP \(code)")
            case .failure(let error):
                lines.append("✗ \(label) (\(ip):\(String(port))) -> \(error.localizedDescription)")
            }
            #else
            lines.append("- \(label) (\(ip):\(String(port)))")
            #endif
        }
        mcpSelfTestResult = lines.joined(separator: "\n")
    }

    private func syncMCPServerState() async {
        guard let container else { return }
        if settings.mcpServer.enabled {
            do {
                let token = try await container.credentialsManager.loadOrCreateMCPToken()
                guard settings.mcpServer.enabled else { return }
                mcpAuthToken = token
                _ = try await container.mcpServer.start(
                    bindHost: settings.mcpServer.bindHost,
                    port: settings.mcpServer.port,
                    authToken: token,
                    requireAuth: settings.mcpServer.requireAuth
                )
                mcpStatusMessage = "MCP 服务已就绪（\(settings.mcpServer.bindHost):\(String(settings.mcpServer.port))）"
            } catch {
                mcpStatusMessage = "启动失败：\(error.localizedDescription)"
            }
        } else {
            await container.mcpServer.stop()
            mcpStatusMessage = "MCP 服务已停止"
        }
        mcpStatus = await container.mcpServer.status()
    }

    private func buildMCPClientConfigJSON(port: Int) -> String {
        let preferred = mcpStatus.endpoints.first { $0.kind == .tailscale }
            ?? mcpStatus.endpoints.first { $0.kind == .lan }
            ?? mcpStatus.endpoints.first
        let url = preferred?.mcpURL(port: port) ?? "http://<iPhone-Tailscale-IP>:\(port)/mcp"
        var serverObj: [String: Any] = [
            "url": url,
        ]
        if settings.mcpServer.requireAuth && !mcpAuthToken.isEmpty {
            serverObj["headers"] = [
                "Authorization": "Bearer \(mcpAuthToken)",
            ]
        }
        let root: [String: Any] = [
            "mcpServers": [
                "animeko": serverObj,
            ],
        ]
        if let data = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys]),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        return "{}"
    }

    private var backupPane: some View {
        Form {
            Section("JSON 文件导出与导入") {
                Button {
                    Task {
                        guard let data = try? await container?.appSettingsState.exportSanitizedBackupJSON() else {
                            backupStatusMessage = "生成备份失败。"
                            return
                        }
                        backupJSONText = String(data: data, encoding: .utf8) ?? ""
                        backupExportDocument = AniBackupJSONDocument(data: data)
                        showBackupFileExporter = true
                    }
                } label: {
                    Label("导出为 JSON 文件", systemImage: "square.and.arrow.up.on.square")
                }

                Button {
                    showBackupFileImporter = true
                } label: {
                    Label("从 JSON 文件导入", systemImage: "square.and.arrow.down.on.square")
                }

                if let backupStatusMessage {
                    Text(backupStatusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("文本预览与手动导入") {
                Button("生成备份 JSON 文本") {
                    Task {
                        if let data = try? await container?.appSettingsState.exportSanitizedBackupJSON(),
                           let str = String(data: data, encoding: .utf8) {
                            backupJSONText = str
                            backupStatusMessage = "已生成 \(data.count) 字节备份数据。"
                        }
                    }
                }
                #if canImport(UIKit)
                if !backupJSONText.isEmpty {
                    Button("复制 JSON 到剪贴板") {
                        UIPasteboard.general.string = backupJSONText
                        backupStatusMessage = "已复制到剪贴板。"
                    }
                }
                #endif
                TextEditor(text: $backupJSONText)
                    .font(.caption.monospaced())
                    .frame(minHeight: 160)
                Button("从上方文本导入") {
                    Task {
                        guard let data = backupJSONText.data(using: .utf8) else { return }
                        if let imported = try? await container?.appSettingsState.importSanitizedBackupJSON(data) {
                            settings = imported
                            backupStatusMessage = "已从文本恢复设置。"
                        } else {
                            backupStatusMessage = "无效的设置 JSON。"
                        }
                    }
                }
                .disabled(backupJSONText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .fileExporter(
            isPresented: $showBackupFileExporter,
            document: backupExportDocument ?? AniBackupJSONDocument(data: Data()),
            contentType: .json,
            defaultFilename: Self.defaultBackupFilename()
        ) { result in
            switch result {
            case .success(let url):
                backupStatusMessage = "已导出备份文件：\(url.lastPathComponent)"
            case .failure(let error):
                backupStatusMessage = "导出失败：\(error.localizedDescription)"
            }
        }
        .fileImporter(
            isPresented: $showBackupFileImporter,
            allowedContentTypes: [.json],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                Task {
                    let granted = url.startAccessingSecurityScopedResource()
                    defer { if granted { url.stopAccessingSecurityScopedResource() } }
                    guard let data = try? Data(contentsOf: url) else {
                        backupStatusMessage = "无法读取所选 JSON 文件。"
                        return
                    }
                    if let imported = try? await container?.appSettingsState.importSanitizedBackupJSON(data) {
                        settings = imported
                        backupJSONText = String(data: data, encoding: .utf8) ?? ""
                        backupStatusMessage = "已从 \(url.lastPathComponent) 恢复设置。"
                    } else {
                        backupStatusMessage = "所选文件不是有效的 Animeko 设置 JSON。"
                    }
                }
            case .failure(let error):
                backupStatusMessage = "导入失败：\(error.localizedDescription)"
            }
        }
    }

    private static func defaultBackupFilename() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmm"
        return "Animeko-Backup-\(formatter.string(from: Date()))"
    }

    private var aboutPane: some View {
        Form {
            Section {
                VStack(spacing: 8) {
                    Image(systemName: "play.tv.fill")
                        .font(.system(size: 44))
                        .foregroundStyle(Color.accentColor)
                    Text("Animeko")
                        .font(.title2.bold())
                    Text("SwiftUI 版 · v0.2")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .onTapGesture {
                    aboutTapCount += 1
                    if aboutTapCount >= 7 {
                        settings.debug.enabled = true
                    }
                }
            }
            Section("开源组件") {
                LabeledContent("MPVKit (libmpv)", value: "LGPL-2.1")
                LabeledContent("GRDB.swift", value: "MIT")
                LabeledContent("SwiftSoup", value: "MIT")
                LabeledContent("Nuke", value: "MIT")
                LabeledContent("Anime4K", value: "MIT")
                LabeledContent("Sentry Cocoa", value: "MIT")
            }
            Section("社区") {
                Link("官方网站", destination: URL(string: "https://animeko.org")!)
                Link("GitHub", destination: URL(string: "https://github.com/open-ani/animeko")!)
            }
        }
    }

    private var debugPane: some View {
        Form {
            Section("开发者选项") {
                Toggle("显示全部未开播剧集", isOn: $settings.debug.showAllUnairedEpisodes)
                Toggle("显示 PlayFlow 悬浮窗", isOn: $settings.debug.showPlayFlowFloatingWindow)
                Toggle("关闭调试模式", isOn: Binding(
                    get: { !settings.debug.enabled },
                    set: { if $0 { settings.debug.enabled = false } }
                ))
            }
        }
    }

    private func danmakuTextConversionLabel(_ mode: DanmakuTextConversionMode) -> String {
        switch mode {
        case .original: "保持原文"
        case .simplified: "简体中文"
        case .traditional: "繁体中文"
        case .taiwan: "台湾正体"
        case .hongKong: "香港繁体"
        }
    }

    private func addRegexFilter() {
        let pattern = newRegexPattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pattern.isEmpty else { return }
        do {
            _ = try NSRegularExpression(pattern: pattern, options: [])
            let name = newRegexName.trimmingCharacters(in: .whitespacesAndNewlines)
            settings.danmakuRegexFilters.append(DanmakuRegexFilter(name: name.isEmpty ? pattern : name, regex: pattern))
            newRegexName = ""
            newRegexPattern = ""
            regexErrorMessage = nil
            regexStatusMessage = nil
        } catch {
            regexStatusMessage = nil
            regexErrorMessage = error.localizedDescription
        }
    }

    #if canImport(UIKit)
    private func importRegexFiltersFromClipboard() {
        guard let raw = UIPasteboard.general.string else {
            regexStatusMessage = nil
            regexErrorMessage = "剪贴板为空"
            return
        }
        var seenPatterns = Set(settings.danmakuRegexFilters.map(\.regex))
        var added = 0
        var skippedInvalid = 0
        for line in raw.components(separatedBy: .newlines) {
            let pattern = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !pattern.isEmpty, !seenPatterns.contains(pattern) else { continue }
            if (try? NSRegularExpression(pattern: pattern, options: [])) != nil {
                settings.danmakuRegexFilters.append(DanmakuRegexFilter(name: pattern, regex: pattern))
                seenPatterns.insert(pattern)
                added += 1
            } else {
                skippedInvalid += 1
            }
        }
        if added > 0 {
            regexErrorMessage = nil
            regexStatusMessage = skippedInvalid > 0
                ? "已导入 \(added) 条新规则（跳过 \(skippedInvalid) 条无效正则）"
                : "已导入 \(added) 条新规则"
        } else if skippedInvalid > 0 {
            regexStatusMessage = nil
            regexErrorMessage = "剪贴板中无有效新规则（\(skippedInvalid) 条无效正则）"
        } else {
            regexErrorMessage = nil
            regexStatusMessage = "没有新的规则可导入"
        }
    }
    #endif

    private func saveNickname() async {
        guard let container else { return }
        let trimmed = nicknameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isSavingProfile = true
        profileStatusMessage = nil
        defer { isSavingProfile = false }
        do {
            _ = try await container.api.userProfile.updateProfile(
                aniUpdateProfileRequest: AniUpdateProfileRequest(newNickname: trimmed)
            )
            await container.sessionManager.restoreSession()
            profileStatusMessage = AniL10n.string(forKey: "settings_account_profile_done", fallback: "资料已更新")
        } catch {
            profileStatusMessage = error.localizedDescription
        }
    }

    private func triggerBangumiFullSync() async {
        guard let container else { return }
        isTriggeringFullSync = true
        bangumiSyncStatus = nil
        defer { isTriggeringFullSync = false }
        do {
            _ = try await container.api.subjects.bangumiFullSync()
            bangumiSyncStatus = "已触发 Bangumi 全量同步"
        } catch {
            bangumiSyncStatus = error.localizedDescription
        }
    }

    private func setPassword() async {
        guard let container else { return }
        let password = newPassword
        guard !password.isEmpty else { return }
        isUpdatingPassword = true
        profileStatusMessage = nil
        defer { isUpdatingPassword = false }
        do {
            _ = try await container.api.userAuthentication.setPassword(
                aniSetPasswordRequest: AniSetPasswordRequest(password: password)
            )
            newPassword = ""
            await container.sessionManager.restoreSession()
            profileStatusMessage = "密码已更新"
        } catch {
            profileStatusMessage = error.localizedDescription
        }
    }

    private func performAccountAction(_ action: PendingAccountAction) async {
        guard let container else { return }
        isPerformingAccountAction = true
        profileStatusMessage = nil
        defer { isPerformingAccountAction = false }
        do {
            switch action {
            case .unbindEmail:
                _ = try await container.api.userAuthentication.unbindEmail()
                await container.sessionManager.restoreSession()
                profileStatusMessage = "已解绑邮箱"
            case .unbindBangumi:
                _ = try await container.api.bangumi.unbind()
                await container.sessionManager.restoreSession()
                profileStatusMessage = "已解绑 Bangumi"
            case .deleteAccount:
                _ = try await container.api.userProfile.deleteAccount()
                try await container.sessionManager.signOut()
            }
        } catch {
            profileStatusMessage = error.localizedDescription
        }
    }

    private func testProxyConnectivity() async {
        guard let container else { return }
        isTestingProxy = true
        proxyTestStatus = nil
        defer { isTestingProxy = false }
        await container.httpClient.updateProxy(settings.proxy)
        let result = await container.httpClient.testProxyConnectivity()
        switch result {
        case .success(let ms):
            proxyTestStatus = "连接成功：\(ms) ms"
        case .failure(let error):
            proxyTestStatus = error.localizedDescription
        }
    }

    private func checkForUpdates() async {
        guard let container else { return }
        isCheckingUpdates = true
        updateStatusMessage = nil
        defer { isCheckingUpdates = false }
        let rawVersion = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let currentVersion = (rawVersion.isEmpty || rawVersion.hasPrefix("$(")) ? "0.2.0" : rawVersion
        do {
            let response = try await container.api.updates.getDetailedUpdates(
                clientVersion: currentVersion,
                clientPlatform: "ios",
                clientArch: "aarch64",
                releaseClass: "STABLE"
            )
            let latestFirst = Array(response.updates.reversed().prefix(8))
            availableUpdates = latestFirst
            if let newest = latestFirst.first {
                updateStatusMessage = "最新版本：\(newest.version)"
            } else {
                updateStatusMessage = "当前已是最新版本"
            }
        } catch {
            updateStatusMessage = error.localizedDescription
        }
    }

    private func loadBitTorrentCredentials() async {
        guard let container else { return }
        let storedPikPak = try? await container.credentialsManager.loadPikPakTokens(account: settings.bitTorrent.pikpakEmail)
        let activePikPak = await container.pikpakClient.currentTokens()
        hasStoredPikPakTokens = (storedPikPak != nil) || (activePikPak != nil)
        qbtPasswordDraft = (try? await container.credentialsManager.loadQBittorrentPassword(
            serverURL: settings.bitTorrent.qbtServerURL,
            username: settings.bitTorrent.qbtUsername
        )) ?? ""
    }

    private func signInPikPak() async {
        guard let container else { return }
        isSigningInPikPak = true
        pikpakStatusMessage = nil
        defer { isSigningInPikPak = false }
        let account = settings.bitTorrent.pikpakEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let tokens = try await container.pikpakClient.signIn(
                username: account,
                password: pikpakPassword
            )
            settings.bitTorrent.pikpakEmail = account
            try await container.credentialsManager.savePikPakTokens(tokens, account: account)
            hasStoredPikPakTokens = true
            pikpakPassword = ""
            pikpakStatusMessage = "PikPak 登录成功，已启用云端 BT 秒播"
        } catch let error as CloudBTError {
            if case .captchaChallengeRequired(let challengeURL) = error {
                pikpakStatusMessage = "PikPak 需要人机验证，已自动打开网页登录"
                #if canImport(WebKit) && canImport(UIKit)
                pikpakWebLoginURL = challengeURL ?? URL(string: "https://mypikpak.com/drive/login")!
                showPikPakWebLoginSheet = true
                #endif
            } else {
                pikpakStatusMessage = error.localizedDescription
            }
        } catch {
            pikpakStatusMessage = error.localizedDescription
        }
    }

    private func savePikPakWebTokens(_ tokens: PikPakSessionTokens, emailHint: String?) async {
        guard let container else { return }
        let account = (emailHint?.isEmpty == false ? emailHint! : settings.bitTorrent.pikpakEmail)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !account.isEmpty {
            settings.bitTorrent.pikpakEmail = account
        }
        await container.pikpakClient.setTokens(tokens)
        try? await container.credentialsManager.savePikPakTokens(tokens, account: settings.bitTorrent.pikpakEmail)
        hasStoredPikPakTokens = true
        pikpakPassword = ""
        pikpakStatusMessage = "PikPak 网页登录成功，已启用云端 BT 秒播"
    }

    private func signOutPikPak() async {
        guard let container else { return }
        try? await container.credentialsManager.clearPikPakTokens(account: settings.bitTorrent.pikpakEmail)
        await container.pikpakClient.setTokens(nil)
        hasStoredPikPakTokens = false
        pikpakStatusMessage = "已退出 PikPak"
    }

    private func saveQBittorrentPassword() async {
        guard let container else { return }
        do {
            try await container.credentialsManager.saveQBittorrentPassword(
                qbtPasswordDraft,
                serverURL: settings.bitTorrent.qbtServerURL,
                username: settings.bitTorrent.qbtUsername
            )
            qbtStatusMessage = "密码已保存至系统钥匙串"
        } catch {
            qbtStatusMessage = error.localizedDescription
        }
    }

    private func testQbtConnection() async {
        guard let container else { return }
        isTestingQbt = true
        qbtStatusMessage = nil
        defer { isTestingQbt = false }
        try? await container.credentialsManager.saveQBittorrentPassword(
            qbtPasswordDraft,
            serverURL: settings.bitTorrent.qbtServerURL,
            username: settings.bitTorrent.qbtUsername
        )
        await container.qbtClient.configure(
            baseURL: settings.bitTorrent.qbtServerURL,
            username: settings.bitTorrent.qbtUsername,
            password: qbtPasswordDraft,
            streamBaseURL: settings.bitTorrent.qbtStreamBaseURL
        )
        do {
            let version = try await container.qbtClient.testConnection()
            qbtStatusMessage = "连接成功：qBittorrent \(version)"
        } catch {
            qbtStatusMessage = error.localizedDescription
        }
    }

    private func syncPeerFilterRules() async {
        guard let container else { return }
        isSyncingPeerFilterRules = true
        peerFilterStatusMessage = nil
        defer { isSyncingPeerFilterRules = false }
        let count = await container.syncPeerFilterRules()
        peerFilterStatusMessage = "已加载 \(count) 条 IP 过滤规则"
    }

    private func reloadMediaSources() async {
        guard let container else { return }
        mediaSourceSnapshot = await container.mediaSourceManager.snapshot()
    }

    private func addSubscription() async {
        guard let container else { return }
        let trimmed = newSubscriptionURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isSyncingSubscriptions = true
        defer { isSyncingSubscriptions = false }
        _ = try? await container.mediaSourceManager.addSubscription(url: trimmed)
        newSubscriptionURL = ""
        await reloadMediaSources()
    }

    private func refreshAllSubscriptions() async {
        guard let container else { return }
        isSyncingSubscriptions = true
        defer { isSyncingSubscriptions = false }
        await container.mediaSourceManager.syncAllSubscriptions(force: true)
        await reloadMediaSources()
    }

    private func refreshSingleSubscription(id: String) async {
        guard let container else { return }
        isSyncingSubscriptions = true
        defer { isSyncingSubscriptions = false }
        await container.mediaSourceManager.syncSubscription(id: id)
        await reloadMediaSources()
    }

    private func probeServerLatency() async {
        for url in AniServers.orderedEndpoints() {
            let start = Date()
            var req = URLRequest(url: url)
            req.httpMethod = "HEAD"
            req.timeoutInterval = 5
            do {
                let (_, res) = try await URLSession.shared.data(for: req)
                let ms = Int(Date().timeIntervalSince(start) * 1000)
                let code = (res as? HTTPURLResponse)?.statusCode ?? 0
                latencyByServer[url.absoluteString] = "\(ms) ms (HTTP \(code))"
            } catch {
                latencyByServer[url.absoluteString] = "无法连接"
            }
        }
    }
}

private enum PendingAccountAction: Identifiable, Sendable {
    case unbindEmail
    case unbindBangumi
    case deleteAccount

    var id: String {
        switch self {
        case .unbindEmail: "unbindEmail"
        case .unbindBangumi: "unbindBangumi"
        case .deleteAccount: "deleteAccount"
        }
    }

    var title: String {
        switch self {
        case .unbindEmail: "确认解绑邮箱"
        case .unbindBangumi: "确认解绑 Bangumi"
        case .deleteAccount: "确认注销账号"
        }
    }

    var message: String {
        switch self {
        case .unbindEmail: "解绑后将无法继续使用该邮箱验证码登录，确认继续吗？"
        case .unbindBangumi: "解绑后将停止同步 Bangumi 追番进度，确认继续吗？"
        case .deleteAccount: "注销后账号数据将被永久删除且无法恢复，确认继续吗？"
        }
    }

    var confirmButtonTitle: String {
        switch self {
        case .unbindEmail: "解绑邮箱"
        case .unbindBangumi: "解绑 Bangumi"
        case .deleteAccount: "注销账号"
        }
    }
}

private struct BangumiSyncQueueView: View {
    let container: AppContainer?
    @State private var commands: [AniBangumiSyncCommandEntity] = []
    @State private var totalCount: Int64 = 0
    @State private var isLoading = false
    @State private var isExecuting = false
    @State private var statusMessage: String?

    var body: some View {
        List {
            if let statusMessage {
                Section {
                    Text(statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Section("待同步命令（\(totalCount)）") {
                if isLoading && commands.isEmpty {
                    ProgressView()
                } else if commands.isEmpty {
                    Text("当前没有待执行的同步命令")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(commands, id: \.id) { command in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(command.op.opType)
                                    .font(.subheadline.weight(.medium))
                                Spacer()
                                Text(command.createdAt)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Text("条目 #\(command.op.subjectId) · 剧集 #\(command.op.episodeId)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("Bangumi 同步命令队列")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("立即执行") {
                    Task { await executeCommands() }
                }
                .disabled(isExecuting || container == nil)
            }
        }
        .task {
            await loadCommands()
        }
    }

    private func loadCommands() async {
        guard let container else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let page = try await container.api.bangumi.listSyncCommands(offset: 0, limit: 30, sortBy: nil)
            commands = page.items
            totalCount = page.total
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func executeCommands() async {
        guard let container else { return }
        isExecuting = true
        statusMessage = nil
        defer { isExecuting = false }
        do {
            _ = try await container.api.bangumi.executeSyncCommands()
            statusMessage = "已触发执行同步命令队列"
            await loadCommands()
        } catch {
            statusMessage = error.localizedDescription
        }
    }
}

/// Notification category toggle settings screen (`NavRoutes.NotificationSettings`).
public struct NotificationSettingsView: View {
    private let container: AppContainer
    @State private var settings = AppSettingsSnapshot()

    public init(container: AppContainer) {
        self.container = container
    }

    public var body: some View {
        Form {
            Toggle("评论回复", isOn: $settings.notification.enableCommentReplies)
            Toggle("举报处理结果", isOn: $settings.notification.enableReportResults)
            Toggle("账号安全", isOn: $settings.notification.enableAccountSecurity)
            Toggle("系统公告", isOn: $settings.notification.enableAnnouncements)
        }
        .navigationTitle("通知设置")
        .task {
            await container.appSettingsState.load()
            settings = container.appSettingsState.snapshot
        }
        .onChange(of: settings) { _, updated in
            Task { await container.appSettingsState.save(updated) }
        }
    }
}

/// Interactive Datasource Editor persisting `web-selector`, `json-api`, `jellyfin`/`emby`, and `ikaros` sources.
public struct MediaSourceEditorView: View {
    @Environment(\.dismiss) private var dismiss
    private let factoryID: String
    private let instanceID: String
    private let container: AppContainer?

    @State private var displayName = "自定义数据源"
    @State private var baseURL = "https://example.com"

    // web-selector fields
    @State private var searchURLTemplate = "https://example.com/search?wd={keyword}"
    @State private var subjectFormat = "a"
    @State private var subjectSelector = ".anime-card a"
    @State private var subjectNameSelector = ""
    @State private var subjectLinksSelector = ""
    @State private var channelFormat = "index-grouped"
    @State private var channelNameSelector = ""
    @State private var episodeListSelector = ".episode-list"
    @State private var episodeItemSelector = "a"
    @State private var matchVideoRegex = #"(?i)\.(m3u8|mp4)(\?.*)?$"#
    @State private var testHTMLSample = "<div class=\"anime-card\"><a href=\"/anime/1\">Sample Anime</a></div>"
    @State private var testOutput = ""

    // json-api fields
    @State private var searchItemsPath = "$.data[*]"
    @State private var subjectIDPath = "$.id"
    @State private var subjectNamePath = "$.name"
    @State private var subjectURLTemplate = "https://example.com/api/subject/{id}"
    @State private var episodeItemsPath = "$.episodes[*]"
    @State private var episodeNamePath = "$.name"
    @State private var episodePlayURLPath = "$.url"
    @State private var playResolveURLTemplate = ""
    @State private var playResolvedStreamPath = ""

    // jellyfin / emby / ikaros fields
    @State private var serverFlavor: JellyfinEmbyConfig.ServerFlavor = .jellyfin
    @State private var userIDOrUsername = ""
    @State private var apiKeyOrPassword = ""
    @State private var preferDirectDownload = true

    public init(factoryID: String, instanceID: String, container: AppContainer? = nil) {
        self.factoryID = factoryID
        self.instanceID = instanceID
        self.container = container
    }

    public var body: some View {
        Form {
            Section("基本信息") {
                LabeledContent("类型", value: factoryID)
                TextField("名称", text: $displayName)
                TextField("基础 URL", text: $baseURL)
            }

            if factoryID == "web-selector" {
                Section("CSS 选择器") {
                    TextField("搜索 URL 模板", text: $searchURLTemplate)
                    Picker("番剧匹配格式", selection: $subjectFormat) {
                        Text("链接元素 (a)").tag("a")
                        Text("索引匹配").tag("indexed")
                    }
                    if subjectFormat == "indexed" {
                        TextField("名称选择器", text: $subjectNameSelector)
                        TextField("链接选择器", text: $subjectLinksSelector)
                    } else {
                        TextField("番剧条目选择器", text: $subjectSelector)
                    }
                    Picker("线路格式", selection: $channelFormat) {
                        Text("按索引分组").tag("index-grouped")
                        Text("无线路分组").tag("no-channel")
                    }
                    if channelFormat == "index-grouped" {
                        TextField("线路名称选择器", text: $channelNameSelector)
                    }
                    TextField("剧集列表选择器", text: $episodeListSelector)
                    TextField("剧集条目选择器", text: $episodeItemSelector)
                    TextField("视频 URL 正则", text: $matchVideoRegex)
                }
                Section("本地选择器测试") {
                    TextEditor(text: $testHTMLSample)
                        .font(.caption.monospaced())
                        .frame(minHeight: 80)
                    Button("运行选择器测试") {
                        runSelectorTest()
                    }
                    if !testOutput.isEmpty {
                        Text(testOutput)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
            } else if factoryID == "json-api" {
                Section("JSONPath 接口配置") {
                    TextField("搜索 URL（{keyword}）", text: $searchURLTemplate)
                    TextField("搜索结果路径", text: $searchItemsPath)
                    TextField("番剧 ID 路径", text: $subjectIDPath)
                    TextField("番剧名称路径", text: $subjectNamePath)
                    TextField("番剧详情 URL（{id}）", text: $subjectURLTemplate)
                    TextField("剧集列表路径", text: $episodeItemsPath)
                    TextField("剧集名称路径", text: $episodeNamePath)
                    TextField("剧集播放地址路径", text: $episodePlayURLPath)
                    TextField("播放解析 URL（可选）", text: $playResolveURLTemplate)
                    TextField("解析后流地址路径（可选）", text: $playResolvedStreamPath)
                }
            } else if factoryID == "jellyfin" || factoryID == "emby" {
                Section("服务器凭据") {
                    Picker("服务器类型", selection: $serverFlavor) {
                        Text("Jellyfin").tag(JellyfinEmbyConfig.ServerFlavor.jellyfin)
                        Text("Emby").tag(JellyfinEmbyConfig.ServerFlavor.emby)
                    }
                    TextField("用户 ID", text: $userIDOrUsername)
                    SecureField("API 密钥", text: $apiKeyOrPassword)
                    Toggle("优先直链下载", isOn: $preferDirectDownload)
                }
            } else if factoryID == "rss" {
                Section("RSS 订阅搜索") {
                    TextField("搜索 URL（{keyword}）", text: $searchURLTemplate)
                }
            } else if factoryID == "ikaros" {
                Section("Ikaros 凭据") {
                    TextField("用户名", text: $userIDOrUsername)
                    SecureField("密码", text: $apiKeyOrPassword)
                }
            }
        }
        .navigationTitle("编辑数据源")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(AniL10n.string(forKey: "settings_media_source_save_button", fallback: "保存")) {
                    Task { await saveSource() }
                }
                .disabled(displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .task {
            await loadExistingIfPresent()
        }
    }

    private func loadExistingIfPresent() async {
        guard let container else { return }
        let snap = await container.mediaSourceManager.snapshot()
        guard let existing = snap.instances.first(where: { $0.instanceId == instanceID }) else { return }
        displayName = existing.displayName
        switch existing.payload {
        case .selector(let cfg):
            baseURL = cfg.baseURL
            searchURLTemplate = cfg.searchURLTemplate
            subjectFormat = cfg.subjectFormat
            subjectSelector = cfg.subjectItemSelector
            subjectNameSelector = cfg.subjectNameSelector ?? ""
            subjectLinksSelector = cfg.subjectLinksSelector ?? ""
            channelFormat = cfg.channelFormat
            channelNameSelector = cfg.channelNameSelector ?? ""
            episodeListSelector = cfg.episodeListSelector
            episodeItemSelector = cfg.episodeItemSelector
            matchVideoRegex = cfg.matchVideoRegex
        case .jsonAPI(let cfg):
            searchURLTemplate = cfg.searchURLTemplate
            searchItemsPath = cfg.searchItemsPath
            subjectIDPath = cfg.subjectIDPath
            subjectNamePath = cfg.subjectNamePath
            subjectURLTemplate = cfg.subjectURLTemplate
            episodeItemsPath = cfg.episodeItemsPath
            episodeNamePath = cfg.episodeNamePath
            episodePlayURLPath = cfg.episodePlayURLPath
            playResolveURLTemplate = cfg.playResolveURLTemplate ?? ""
            playResolvedStreamPath = cfg.playResolvedStreamPath ?? ""
        case .jellyfinEmby(let cfg):
            serverFlavor = cfg.flavor
            baseURL = cfg.baseURL
            userIDOrUsername = cfg.userID
            apiKeyOrPassword = cfg.apiKey
            preferDirectDownload = cfg.preferDirectDownload
        case .ikaros(let cfg):
            baseURL = cfg.baseURL
            userIDOrUsername = cfg.username
            apiKeyOrPassword = cfg.password
        case .rss(let cfg):
            searchURLTemplate = cfg.searchURLTemplate
        }
    }

    private func saveSource() async {
        guard let container else {
            dismiss()
            return
        }
        let payload: MediaSourceInstanceRecord.Payload
        switch factoryID {
        case "web-selector":
            payload = .selector(SelectorMediaSourceConfig(
                searchURLTemplate: searchURLTemplate,
                baseURL: baseURL,
                subjectFormat: subjectFormat,
                subjectItemSelector: subjectSelector,
                subjectNameSelector: subjectNameSelector.isEmpty ? nil : subjectNameSelector,
                subjectLinksSelector: subjectLinksSelector.isEmpty ? nil : subjectLinksSelector,
                channelFormat: channelFormat,
                channelNameSelector: channelNameSelector.isEmpty ? nil : channelNameSelector,
                episodeListSelector: episodeListSelector,
                episodeItemSelector: episodeItemSelector,
                matchVideoRegex: matchVideoRegex
            ))
        case "json-api":
            payload = .jsonAPI(JsonApiMediaSourceConfig(
                searchURLTemplate: searchURLTemplate,
                searchItemsPath: searchItemsPath,
                subjectIDPath: subjectIDPath,
                subjectNamePath: subjectNamePath,
                subjectURLTemplate: subjectURLTemplate,
                episodeItemsPath: episodeItemsPath,
                episodeNamePath: episodeNamePath,
                episodePlayURLPath: episodePlayURLPath,
                playResolveURLTemplate: playResolveURLTemplate.isEmpty ? nil : playResolveURLTemplate,
                playResolvedStreamPath: playResolvedStreamPath.isEmpty ? nil : playResolvedStreamPath
            ))
        case "rss":
            payload = .rss(RssMediaSourceConfig(searchURLTemplate: searchURLTemplate))
        case "ikaros":
            payload = .ikaros(IkarosConfig(
                baseURL: baseURL,
                username: userIDOrUsername,
                password: apiKeyOrPassword
            ))
        default:
            payload = .jellyfinEmby(JellyfinEmbyConfig(
                flavor: serverFlavor,
                baseURL: baseURL,
                userID: userIDOrUsername,
                apiKey: apiKeyOrPassword,
                preferDirectDownload: preferDirectDownload
            ))
        }

        let record = MediaSourceInstanceRecord(
            instanceId: instanceID,
            factoryId: factoryID,
            displayName: displayName.trimmingCharacters(in: .whitespacesAndNewlines),
            enabled: true,
            payload: payload
        )
        try? await container.mediaSourceManager.upsertCustomSource(record)
        dismiss()
    }

    private func runSelectorTest() {
        let config = SelectorMediaSourceConfig(
            searchURLTemplate: searchURLTemplate,
            baseURL: baseURL,
            subjectFormat: subjectFormat,
            subjectItemSelector: subjectSelector,
            subjectNameSelector: subjectNameSelector.isEmpty ? nil : subjectNameSelector,
            subjectLinksSelector: subjectLinksSelector.isEmpty ? nil : subjectLinksSelector,
            channelFormat: channelFormat,
            channelNameSelector: channelNameSelector.isEmpty ? nil : channelNameSelector,
            episodeListSelector: episodeListSelector,
            episodeItemSelector: episodeItemSelector,
            matchVideoRegex: matchVideoRegex
        )
        let source = SelectorMediaSource(
            mediaSourceId: instanceID,
            displayName: displayName,
            config: config,
            httpClient: AniHTTPClient()
        )
        do {
            let found = try source.parseSearchHTML(testHTMLSample)
            testOutput = found.map { "\($0.name) -> \($0.url)" }.joined(separator: "\n")
            if testOutput.isEmpty { testOutput = "无匹配结果" }
        } catch {
            testOutput = "错误：\(error.localizedDescription)"
        }
    }
}

private struct AniBackupJSONDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

private struct AniLogTextDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.plainText] }
    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

#if canImport(WebKit) && canImport(UIKit)
private struct PikPakWebLoginSheetView: View {
    let loginURL: URL
    let onAuthenticated: (PikPakSessionTokens, String?) -> Void
    let onCancel: () -> Void

    @State private var statusHint = "请在下方完成 PikPak 登录，登录成功后将自动导入凭据"

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Text(statusHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.bar)
                Divider()
                PikPakWebLoginRepresentable(
                    url: loginURL,
                    onCaptured: { tokens, emailHint in
                        onAuthenticated(tokens, emailHint)
                    }
                )
            }
            .navigationTitle("PikPak 网页登录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", action: onCancel)
                }
            }
        }
    }
}

private struct PikPakWebLoginRepresentable: UIViewRepresentable {
    let url: URL
    let onCaptured: (PikPakSessionTokens, String?) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onCaptured: onCaptured)
    }

    func makeUIView(context: Context) -> WKWebView {
        let controller = WKUserContentController()
        let hookJS = """
        (function() {
            if (window.__aniPikPakHook) return;
            window.__aniPikPakHook = true;
            function emit(payload) {
                try { window.webkit.messageHandlers.AniPikPakAuth.postMessage(payload); } catch (_) {}
            }
            function scanStorage() {
                try {
                    var devId = localStorage.getItem('deviceid') || '';
                    for (var i = 0; i < localStorage.length; i++) {
                        var key = localStorage.key(i);
                        if (!key || !key.startsWith('credentials_')) continue;
                        var raw = localStorage.getItem(key);
                        if (!raw) continue;
                        var obj = JSON.parse(raw);
                        if (obj && obj.access_token && obj.refresh_token) {
                            emit({
                                access_token: obj.access_token,
                                refresh_token: obj.refresh_token,
                                sub: obj.sub || '',
                                expires_in: obj.expires_in || 7200,
                                client_id: key.replace('credentials_', ''),
                                device_id: devId,
                                email: obj.email || ''
                            });
                            return;
                        }
                    }
                } catch (_) {}
            }
            const origFetch = window.fetch;
            if (origFetch) {
                window.fetch = async function() {
                    const res = await origFetch.apply(this, arguments);
                    try {
                        const reqUrl = typeof arguments[0] === 'string' ? arguments[0] : (arguments[0] && arguments[0].url) || '';
                        if (reqUrl.includes('/v1/auth/signin') || reqUrl.includes('/v1/auth/token')) {
                            const cloned = res.clone();
                            cloned.json().then(function(data) {
                                if (data && data.access_token && data.refresh_token) {
                                    emit({
                                        access_token: data.access_token,
                                        refresh_token: data.refresh_token,
                                        sub: data.sub || '',
                                        expires_in: data.expires_in || 7200,
                                        client_id: '',
                                        device_id: localStorage.getItem('deviceid') || '',
                                        email: ''
                                    });
                                }
                            }).catch(function(){});
                        }
                    } catch (_) {}
                    return res;
                };
            }
            setInterval(scanStorage, 1200);
        })();
        """
        controller.addUserScript(WKUserScript(source: hookJS, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        controller.add(context.coordinator, name: "AniPikPakAuth")

        let config = WKWebViewConfiguration()
        config.userContentController = controller
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKScriptMessageHandler {
        private let onCaptured: (PikPakSessionTokens, String?) -> Void
        private var didEmit = false

        init(onCaptured: @escaping (PikPakSessionTokens, String?) -> Void) {
            self.onCaptured = onCaptured
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard !didEmit, let dict = message.body as? [String: Any],
                  let accessToken = dict["access_token"] as? String, !accessToken.isEmpty,
                  let refreshToken = dict["refresh_token"] as? String, !refreshToken.isEmpty else {
                return
            }
            didEmit = true
            let expiresIn = (dict["expires_in"] as? Int64) ?? Int64((dict["expires_in"] as? Int) ?? 7200)
            let clientID = (dict["client_id"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let deviceID = (dict["device_id"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let sub = (dict["sub"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let email = (dict["email"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let tokens = PikPakSessionTokens(
                accessToken: accessToken,
                refreshToken: refreshToken,
                userID: sub,
                expiresAtMillis: Int64(Date().timeIntervalSince1970 * 1000) + expiresIn * 1000,
                clientID: clientID,
                deviceID: deviceID
            )
            onCaptured(tokens, email)
        }
    }
}
#endif

private struct OptionalSettingsSearchableModifier: ViewModifier {
    let externalSearchQuery: Binding<String>?
    @Binding var internalSearchQuery: String

    func body(content: Content) -> some View {
        if externalSearchQuery == nil {
            content.searchable(text: $internalSearchQuery, prompt: "在设置中搜索")
        } else {
            content
        }
    }
}
