import AniAPI
import AniCore
import AniData
import AniDesignSystem
import AniDomain
import AniMedia
import SwiftUI
#if canImport(UIKit)
import UIKit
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
    case about
    case debug
    case settingsBackup

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .profile: AniL10n.string(forKey: "settings_tab_account", fallback: "Account & Profile")
        case .appearance: AniL10n.string(forKey: "settings_tab_appearance", fallback: "Appearance")
        case .theme: AniL10n.string(forKey: "settings_tab_theme", fallback: "Theme & Colors")
        case .player: AniL10n.string(forKey: "settings_tab_player", fallback: "Player & Danmaku")
        case .mediaSource: AniL10n.string(forKey: "settings_tab_media_source", fallback: "Data Sources")
        case .mediaSelector: AniL10n.string(forKey: "settings_tab_media_selector", fallback: "Viewing Preferences")
        case .server: AniL10n.string(forKey: "settings_tab_danmaku", fallback: "Server Region")
        case .proxy: AniL10n.string(forKey: "settings_tab_proxy", fallback: "Proxy")
        case .bitTorrent: AniL10n.string(forKey: "settings_tab_bt", fallback: "BitTorrent")
        case .storage: AniL10n.string(forKey: "settings_tab_storage", fallback: "Storage")
        case .update: AniL10n.string(forKey: "settings_tab_update", fallback: "Updates")
        case .log: AniL10n.string(forKey: "settings_tab_log", fallback: "Logs")
        case .about: AniL10n.string(forKey: "settings_tab_about", fallback: "About")
        case .debug: AniL10n.string(forKey: "settings_tab_debug", fallback: "Debug")
        case .settingsBackup: AniL10n.string(forKey: "settings_tab_settings_backup", fallback: "Backup & Restore")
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

    @State private var settings = AppSettingsSnapshot()
    @State private var didLoadInitialSettings = false
    @State private var aboutTapCount = 0
    @State private var latencyByServer: [String: String] = [:]
    @State private var logFiles: [URL] = []
    @State private var selectedLogContent = ""
    @State private var backupJSONText = ""
    @State private var backupStatusMessage: String?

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
    @State private var qbtPasswordDraft = ""
    @State private var qbtStatusMessage: String?
    @State private var isTestingQbt = false
    @State private var peerFilterStatusMessage: String?
    @State private var isSyncingPeerFilterRules = false

    public init(
        initialTab: SettingsTab? = nil,
        container: AppContainer? = nil,
        onOpenLogin: @escaping () -> Void = {},
        onOpenQRScan: @escaping () -> Void = {},
        onOpenBangumiMerge: @escaping () -> Void = {},
        onOpenPlaybackHistory: @escaping () -> Void = {},
        onOpenWatchTogether: @escaping () -> Void = {},
        onOpenEditSource: @escaping (_ factoryID: String, _ instanceID: String) -> Void = { _, _ in }
    ) {
        self.initialTab = initialTab
        self.container = container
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
    }

    private var settingsIndexList: some View {
        List {
            if container?.isUsingFallbackInMemoryDatabase == true {
                Section {
                    Label("本地数据库异常，当前为临时内存模式", systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.orange)
                }
            }

            Section(AniL10n.string(forKey: "settings_tab_account", fallback: "Account")) {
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
                    Label(AniL10n.string(forKey: "playback_history_title", fallback: "Playback History"), systemImage: "clock.arrow.circlepath")
                }
                if settings.watchTogether.enabled {
                    Button(action: onOpenWatchTogether) {
                        Label(AniL10n.string(forKey: "watch_together_title", fallback: "Watch Together"), systemImage: "person.2")
                    }
                }
            }

            Section(AniL10n.string(forKey: "settings_category_app_ui", fallback: "App & UI")) {
                settingsLink(.appearance) { appearancePane }
                settingsLink(.theme) { themePane }
            }

            Section(AniL10n.string(forKey: "settings_category_data_playback", fallback: "Data Source & Playback")) {
                settingsLink(.player) { playerAndDanmakuPane }
                settingsLink(.mediaSource) { mediaSourcePane }
                settingsLink(.mediaSelector) { mediaSelectorPane }
            }

            Section(AniL10n.string(forKey: "settings_category_network_storage", fallback: "Network & Storage")) {
                settingsLink(.server) { serverPane }
                settingsLink(.proxy) { proxyPane }
                settingsLink(.bitTorrent) { bitTorrentPane }
                settingsLink(.storage) { storagePane }
            }

            Section(AniL10n.string(forKey: "settings_category_others", fallback: "Others")) {
                settingsLink(.update) { updatePane }
                settingsLink(.log) { logPane }
                settingsLink(.settingsBackup) { backupPane }
                settingsLink(.about) { aboutPane }
                if settings.debug.enabled {
                    settingsLink(.debug) { debugPane }
                }
            }
        }
        .contentMargins(.bottom, 88, for: .scrollContent)
        .navigationTitle(AniL10n.string(forKey: "settings", fallback: "Settings"))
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
                Section(AniL10n.string(forKey: "settings_account_profile_account_management", fallback: "Account")) {
                    HStack {
                        TextField(
                            AniL10n.string(forKey: "settings_account_profile_nickname", fallback: "Nickname"),
                            text: $nicknameDraft
                        )
                        Button(AniL10n.string(forKey: "settings_media_source_save_button", fallback: "Save")) {
                            Task { await saveNickname() }
                        }
                        .disabled(isSavingProfile || nicknameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || nicknameDraft == user.nickname)
                    }
                    if let email = user.email {
                        LabeledContent(AniL10n.string(forKey: "settings_account_profile_email", fallback: "Email"), value: email)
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
                Section("Sync & Devices") {
                    Button(AniL10n.string(forKey: "bangumi_merge_title", fallback: "Resolve Bangumi Conflicts"), action: onOpenBangumiMerge)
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
                    Button("Scan QR to Sign In Device", action: onOpenQRScan)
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
                    Button(AniL10n.string(forKey: "settings_account_logout", fallback: "Sign Out"), role: .destructive) {
                        Task { await container?.sessionManager.signOut() }
                    }
                }
            } else {
                Section {
                    Button(AniL10n.string(forKey: "settings_account_login_register", fallback: "Sign In / Register"), action: onOpenLogin)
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
            Section("Language") {
                Picker("App Language", selection: Binding(
                    get: { settings.ui.appLanguageTag ?? "" },
                    set: { settings.ui.appLanguageTag = $0.isEmpty ? nil : $0 }
                )) {
                    Text("Follow System").tag("")
                    Text("简体中文").tag("zh-Hans")
                    Text("繁體中文").tag("zh-Hant")
                    Text("香港繁體").tag("zh-HK")
                    Text("English").tag("en")
                }
            }
            Section("Display") {
                Toggle("Prefer Original (Japanese) Titles", isOn: $settings.ui.useOriginalTitle)
                Toggle("Show Episode Thumbnails", isOn: $settings.ui.showEpisodeImages)
                Toggle("Collection List Animations", isOn: $settings.ui.enableCollectionListAnimation)
                Picker("NSFW Content", selection: $settings.ui.nsfwMode) {
                    Text("Hide").tag(NsfwDisplayMode.hide)
                    Text("Blur").tag(NsfwDisplayMode.blur)
                    Text("Display").tag(NsfwDisplayMode.display)
                }
                Picker("Episode Progress Style", selection: $settings.ui.episodeProgressTheme) {
                    Text("Action").tag(EpisodeListProgressTheme.action)
                    Text("Light Up").tag(EpisodeListProgressTheme.lightUp)
                }
            }
        }
    }

    private var themePane: some View {
        Form {
            Section("Color Scheme") {
                Picker("Dark Mode", selection: $settings.theme.darkMode) {
                    Text("System").tag(DarkModePreference.auto)
                    Text("Light").tag(DarkModePreference.light)
                    Text("Dark").tag(DarkModePreference.dark)
                }
                Toggle("OLED Pure Black Background", isOn: $settings.theme.useBlackBackground)
                Toggle("Always Dark in Player", isOn: $settings.theme.alwaysDarkInEpisodePage)
                Toggle("Frosted Glass Chrome", isOn: $settings.theme.enableFrostedGlassEffect)
                Toggle("Dynamic Subject Cover Theme", isOn: $settings.theme.useDynamicSubjectPageTheme)
            }
            Section("Accent Seed Color") {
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
            Section("Playback") {
                Toggle("Remember Playback Speed", isOn: $settings.videoScaffold.rememberPlaybackSpeed)
                Toggle("选择数据源后自动关闭选源窗", isOn: $settings.videoScaffold.hideSelectorOnSelect)
                Toggle("Auto Play Next Episode", isOn: $settings.videoScaffold.autoPlayNext)
                Toggle("Auto Mark Watched (90%)", isOn: $settings.videoScaffold.autoMarkDone)
                Toggle("Auto Skip OP/ED", isOn: $settings.videoScaffold.autoSkipOpEd)
                Picker("快进倍速", selection: $settings.videoScaffold.fastForwardSpeed) {
                    Text("1.5x").tag(Float(1.5))
                    Text("2.0x").tag(Float(2.0))
                    Text("2.5x").tag(Float(2.5))
                    Text("3.0x").tag(Float(3.0))
                }
                Picker("OP/ED Skip Duration", selection: $settings.videoScaffold.opEdSkipDurationSeconds) {
                    Text("80s").tag(80)
                    Text("85s").tag(85)
                    Text("90s").tag(90)
                }
                Picker("HLS Ad Filtering", selection: $settings.videoScaffold.hlsAdFilteringMode) {
                    Text("Smart").tag(HlsAdFilteringMode.smart)
                    Text("All Sources").tag(HlsAdFilteringMode.all)
                    Text("Off").tag(HlsAdFilteringMode.off)
                }
                Picker("Default Metal Enhancement", selection: $settings.videoScaffold.videoEnhancementDefaultMode) {
                    Text("Off").tag(VideoEnhancementMode.off)
                    Text("Performance").tag(VideoEnhancementMode.performance)
                    Text("Quality").tag(VideoEnhancementMode.quality)
                }
                Picker("Background Behavior", selection: $settings.videoScaffold.backgroundBehavior) {
                    Text("Auto Picture-in-Picture").tag(BackgroundPlaybackBehavior.autoPictureInPicture)
                    Text("Pause").tag(BackgroundPlaybackBehavior.pause)
                    Text("Background Audio").tag(BackgroundPlaybackBehavior.backgroundAudio)
                }
            }
            Section("Danmaku") {
                Toggle("Enable Danmaku", isOn: $settings.danmaku.enabled)
                Toggle("Pause Video While Typing Danmaku", isOn: $settings.videoScaffold.pauseVideoOnEditDanmaku)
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
                Toggle("Enable Regex Filter", isOn: $settings.danmaku.enableRegexFilter)
                Toggle("Use Server Filtered Pool", isOn: $settings.danmaku.useServerFilteredPool)
                Picker("Script Conversion", selection: $settings.danmaku.textConversion) {
                    ForEach(DanmakuTextConversionMode.allCases, id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
            }
            Section("\(AniL10n.string(forKey: "settings_danmaku_add_regex_filter", fallback: "Regex Filters")) (\(settings.danmakuRegexFilters.count))") {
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

                TextField("Rule Name (optional)", text: $newRegexName)
                HStack {
                    TextField("Regex pattern", text: $newRegexPattern)
                        .font(.subheadline.monospaced())
                    Button(AniL10n.string(forKey: "settings_danmaku_add_regex", fallback: "Add")) {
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
            Section(AniL10n.string(forKey: "watch_together_title", fallback: "Watch Together")) {
                Toggle("Enable Watch Together", isOn: $settings.watchTogether.enabled)
            }
        }
    }

    private var mediaSourcePane: some View {
        Form {
            Section("Subscriptions (\(mediaSourceSnapshot.subscriptions.count))") {
                ForEach(mediaSourceSnapshot.subscriptions) { sub in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(sub.displayName)
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            if let count = sub.lastSourceCount {
                                Text("\(count) sources")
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
                            Label("Delete", systemImage: "trash")
                        }
                    }
                }

                HStack {
                    TextField("https://.../subs.json", text: $newSubscriptionURL)
                        .textFieldStyle(.roundedBorder)
                    Button("Add") {
                        Task { await addSubscription() }
                    }
                    .disabled(newSubscriptionURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSyncingSubscriptions)
                }

                Button {
                    Task { await refreshAllSubscriptions() }
                } label: {
                    HStack {
                        Text("Refresh All Subscriptions")
                        Spacer()
                        if isSyncingSubscriptions { ProgressView().controlSize(.small) }
                    }
                }
                .disabled(isSyncingSubscriptions)
            }

            Section("Installed Sources (\(mediaSourceSnapshot.instances.count))") {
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
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                }
            }

            Section("Add Custom Data Source") {
                Button("RSS BitTorrent Source (rss)") {
                    onOpenEditSource("rss", UUID().uuidString)
                }
                Button("CSS Selector Source (web-selector)") {
                    onOpenEditSource("web-selector", UUID().uuidString)
                }
                Button("JSON API Source (json-api)") {
                    onOpenEditSource("json-api", UUID().uuidString)
                }
                Button("Jellyfin / Emby Server") {
                    onOpenEditSource("jellyfin", UUID().uuidString)
                }
                Button("Ikaros Server") {
                    onOpenEditSource("ikaros", UUID().uuidString)
                }
            }
        }
        .task { await reloadMediaSources() }
    }

    private var mediaSelectorPane: some View {
        Form {
            Section("Defaults") {
                Picker("Preferred Resolution", selection: Binding(
                    get: { settings.mediaSelector.preferredResolution ?? "1080P" },
                    set: { settings.mediaSelector.preferredResolution = $0 }
                )) {
                    Text("4K / 2160P").tag("2160P")
                    Text("1080P").tag("1080P")
                    Text("720P").tag("720P")
                }
                Picker("Subtitle Language", selection: Binding(
                    get: { settings.mediaSelector.preferredSubtitleLanguage ?? "CHS" },
                    set: { settings.mediaSelector.preferredSubtitleLanguage = $0 }
                )) {
                    Text("Simplified Chinese (CHS)").tag("CHS")
                    Text("Traditional Chinese (CHT)").tag("CHT")
                    Text("Japanese (JPN)").tag("JPN")
                }
            }
        }
    }

    private var serverPane: some View {
        Form {
            Section("Animeko API & Danmaku Nodes") {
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
                Button("Probe All Nodes") {
                    Task { await probeServerLatency() }
                }
            }
        }
    }

    private var proxyPane: some View {
        Form {
            Section("Proxy Mode") {
                Picker("Mode", selection: Binding(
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
                    Text("System").tag(HTTPProxyConfiguration.Mode.system)
                    Text("Custom").tag(HTTPProxyConfiguration.Mode.custom)
                    Text("Disabled").tag(HTTPProxyConfiguration.Mode.disabled)
                }
                if settings.proxy.mode == .custom {
                    TextField("Proxy URL", text: Binding(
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
            Section("Connectivity") {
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
            Section("方案 A + C · BT 策略与引擎") {
                Toggle("启用 BT 数据源（RSS / 磁力 / 种子）", isOn: $settings.bitTorrent.enabled)
                Toggle("优先使用 PikPak 云播（支持 MKV）", isOn: $settings.bitTorrent.preferCloudPlayback)
                Toggle("静音音频后台保活（混合播放，不打断音乐）", isOn: $settings.bitTorrent.enableBackgroundAudioKeepAlive)
                Stepper(
                    "最大并发节点数：\(clampedMaxConnections)",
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

            Section("方案 C · PikPak 云盘 BT 秒播") {
                if hasStoredPikPakTokens {
                    LabeledContent("登录状态", value: "已登录（\(settings.bitTorrent.pikpakEmail.isEmpty ? "PikPak" : settings.bitTorrent.pikpakEmail)）")
                    Button("退出 PikPak 登录", role: .destructive) {
                        Task { await signOutPikPak() }
                    }
                } else {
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
                            Text("登录 PikPak")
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

            Section("方案 C · qBittorrent 远程 NAS / VPS") {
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
        .onChange(of: settings.bitTorrent.enableBackgroundAudioKeepAlive) { _, enabled in
            container?.backgroundKeepAliveManager.allowSilentAudioKeepAlive = enabled
        }
    }

    private var storagePane: some View {
        Form {
            Section("Image & Local Cache") {
                Button("Clear Image Cache", role: .destructive) {
                    AniDesignTokens.defaultImagePipeline.cache.removeAll()
                }
            }
        }
    }

    private var updatePane: some View {
        Form {
            Section("App Version") {
                LabeledContent("Version", value: "0.1 (SwiftUI)")
                LabeledContent("Platform", value: "iOS / iPadOS 17+")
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
            Section("Log Files (\(logFiles.count))") {
                if logFiles.isEmpty {
                    Text("No log files recorded yet.")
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
                Section("Preview") {
                    Text(selectedLogContent)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
            }
        }
    }

    private var backupPane: some View {
        Form {
            Section("Export / Import JSON") {
                Button("Generate Settings Backup JSON") {
                    Task {
                        if let data = try? await container?.appSettingsState.exportSanitizedBackupJSON(),
                           let str = String(data: data, encoding: .utf8) {
                            backupJSONText = str
                            backupStatusMessage = "Exported \(data.count) bytes."
                        }
                    }
                }
                TextEditor(text: $backupJSONText)
                    .font(.caption.monospaced())
                    .frame(minHeight: 180)
                Button("Import Backup JSON") {
                    Task {
                        guard let data = backupJSONText.data(using: .utf8) else { return }
                        if let imported = try? await container?.appSettingsState.importSanitizedBackupJSON(data) {
                            settings = imported
                            backupStatusMessage = "Settings restored successfully."
                        } else {
                            backupStatusMessage = "Invalid settings JSON."
                        }
                    }
                }
                if let backupStatusMessage {
                    Text(backupStatusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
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
                    Text("Pure Swift / SwiftUI Edition · v0.1")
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
            Section("Open Source Libraries") {
                LabeledContent("GRDB.swift", value: "MIT")
                LabeledContent("SwiftSoup", value: "MIT")
                LabeledContent("Nuke", value: "MIT")
                LabeledContent("Anime4K Shaders", value: "MIT")
                LabeledContent("Sentry Cocoa", value: "MIT")
            }
            Section("Community") {
                Link("Website", destination: URL(string: "https://animeko.org")!)
                Link("GitHub", destination: URL(string: "https://github.com/open-ani/animeko")!)
            }
        }
    }

    private var debugPane: some View {
        Form {
            Section("Developer Flags") {
                Toggle("Show All Unaired Episodes", isOn: $settings.debug.showAllUnairedEpisodes)
                Toggle("Show PlayFlow Floating Window", isOn: $settings.debug.showPlayFlowFloatingWindow)
                Toggle("Disable Debug Mode", isOn: Binding(
                    get: { !settings.debug.enabled },
                    set: { if $0 { settings.debug.enabled = false } }
                ))
            }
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
            profileStatusMessage = AniL10n.string(forKey: "settings_account_profile_done", fallback: "Profile updated")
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
                await container.sessionManager.signOut()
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
        do {
            let response = try await container.api.updates.getDetailedUpdates(
                clientVersion: "0.1.0",
                clientPlatform: "ios",
                clientArch: "aarch64",
                releaseClass: "release"
            )
            availableUpdates = response.updates
            if response.updates.isEmpty {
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
        } catch {
            pikpakStatusMessage = error.localizedDescription
        }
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
                latencyByServer[url.absoluteString] = "Unreachable"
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
            Toggle("Comment Replies", isOn: $settings.notification.enableCommentReplies)
            Toggle("Report Results", isOn: $settings.notification.enableReportResults)
            Toggle("Account Security", isOn: $settings.notification.enableAccountSecurity)
            Toggle("System Announcements", isOn: $settings.notification.enableAnnouncements)
        }
        .navigationTitle("Notification Settings")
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

    @State private var displayName = "Custom Source"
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
            Section("General") {
                LabeledContent("Factory", value: factoryID)
                TextField("Display Name", text: $displayName)
                TextField("Base URL", text: $baseURL)
            }

            if factoryID == "web-selector" {
                Section("CSS Selectors") {
                    TextField("Search URL Template", text: $searchURLTemplate)
                    Picker("Subject Format", selection: $subjectFormat) {
                        Text("Anchor (a)").tag("a")
                        Text("Indexed").tag("indexed")
                    }
                    if subjectFormat == "indexed" {
                        TextField("Names Selector", text: $subjectNameSelector)
                        TextField("Links Selector", text: $subjectLinksSelector)
                    } else {
                        TextField("Subject Item Selector", text: $subjectSelector)
                    }
                    Picker("Channel Format", selection: $channelFormat) {
                        Text("Index Grouped").tag("index-grouped")
                        Text("No Channel").tag("no-channel")
                    }
                    if channelFormat == "index-grouped" {
                        TextField("Channel Name Selector", text: $channelNameSelector)
                    }
                    TextField("Episode List Selector", text: $episodeListSelector)
                    TextField("Episode Item Selector", text: $episodeItemSelector)
                    TextField("Video URL Regex", text: $matchVideoRegex)
                }
                Section("Offline Selector Test") {
                    TextEditor(text: $testHTMLSample)
                        .font(.caption.monospaced())
                        .frame(minHeight: 80)
                    Button("Run Selector Test") {
                        runSelectorTest()
                    }
                    if !testOutput.isEmpty {
                        Text(testOutput)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
            } else if factoryID == "json-api" {
                Section("JSONPath Endpoints") {
                    TextField("Search URL ({keyword})", text: $searchURLTemplate)
                    TextField("Search Items Path", text: $searchItemsPath)
                    TextField("Subject ID Path", text: $subjectIDPath)
                    TextField("Subject Name Path", text: $subjectNamePath)
                    TextField("Subject Detail URL ({id})", text: $subjectURLTemplate)
                    TextField("Episode Items Path", text: $episodeItemsPath)
                    TextField("Episode Name Path", text: $episodeNamePath)
                    TextField("Episode Play URL Path", text: $episodePlayURLPath)
                    TextField("Play Resolve URL (Optional)", text: $playResolveURLTemplate)
                    TextField("Resolved Stream Path (Optional)", text: $playResolvedStreamPath)
                }
            } else if factoryID == "jellyfin" || factoryID == "emby" {
                Section("Server Credentials") {
                    Picker("Server Type", selection: $serverFlavor) {
                        Text("Jellyfin").tag(JellyfinEmbyConfig.ServerFlavor.jellyfin)
                        Text("Emby").tag(JellyfinEmbyConfig.ServerFlavor.emby)
                    }
                    TextField("User ID", text: $userIDOrUsername)
                    SecureField("API Key", text: $apiKeyOrPassword)
                    Toggle("Prefer Direct Download", isOn: $preferDirectDownload)
                }
            } else if factoryID == "rss" {
                Section("RSS Feed Search") {
                    TextField("Search URL ({keyword})", text: $searchURLTemplate)
                }
            } else if factoryID == "ikaros" {
                Section("Ikaros Credentials") {
                    TextField("Username", text: $userIDOrUsername)
                    SecureField("Password", text: $apiKeyOrPassword)
                }
            }
        }
        .navigationTitle("Edit Data Source")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(AniL10n.string(forKey: "settings_media_source_save_button", fallback: "Save")) {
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
            if testOutput.isEmpty { testOutput = "0 matches" }
        } catch {
            testOutput = "Error: \(error.localizedDescription)"
        }
    }
}
