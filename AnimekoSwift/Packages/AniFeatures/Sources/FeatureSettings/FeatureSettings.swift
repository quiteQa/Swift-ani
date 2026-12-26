import AniAPI
import AniCore
import AniData
import AniDesignSystem
import AniDomain
import AniMedia
import SwiftUI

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
        case .profile: "Account & Profile"
        case .appearance: "Appearance"
        case .theme: "Theme & Colors"
        case .player: "Player & Danmaku"
        case .mediaSource: "Data Sources"
        case .mediaSelector: "Viewing Preferences"
        case .server: "Server Region"
        case .proxy: "Proxy"
        case .bitTorrent: "BitTorrent"
        case .storage: "Storage"
        case .update: "Updates"
        case .log: "Logs"
        case .about: "About"
        case .debug: "Debug"
        case .settingsBackup: "Backup & Restore"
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

/// Complete 15-tab Settings hub backed by `FileJSONStore<AppSettingsSnapshot>`.
public struct SettingsRootView: View {
    private let initialTab: SettingsTab?
    private let container: AppContainer?
    private let onOpenLogin: () -> Void
    private let onOpenQRScan: () -> Void
    private let onOpenBangumiMerge: () -> Void
    private let onOpenEditSource: (_ factoryID: String, _ instanceID: String) -> Void

    @State private var settings = AppSettingsSnapshot()
    @State private var aboutTapCount = 0
    @State private var latencyByServer: [String: String] = [:]
    @State private var logFiles: [URL] = []
    @State private var selectedLogContent = ""
    @State private var backupJSONText = ""
    @State private var backupStatusMessage: String?

    public init(
        initialTab: SettingsTab? = nil,
        container: AppContainer? = nil,
        onOpenLogin: @escaping () -> Void = {},
        onOpenQRScan: @escaping () -> Void = {},
        onOpenBangumiMerge: @escaping () -> Void = {},
        onOpenEditSource: @escaping (_ factoryID: String, _ instanceID: String) -> Void = { _, _ in }
    ) {
        self.initialTab = initialTab
        self.container = container
        self.onOpenLogin = onOpenLogin
        self.onOpenQRScan = onOpenQRScan
        self.onOpenBangumiMerge = onOpenBangumiMerge
        self.onOpenEditSource = onOpenEditSource
    }

    public var body: some View {
        List {
            Section("Account") {
                NavigationLink {
                    profileSettingsPane
                } label: {
                    Label(SettingsTab.profile.title, systemImage: SettingsTab.profile.systemImage)
                }
            }

            Section("App & UI") {
                settingsLink(.appearance) { appearancePane }
                settingsLink(.theme) { themePane }
            }

            Section("Data Source & Playback") {
                settingsLink(.player) { playerAndDanmakuPane }
                settingsLink(.mediaSource) { mediaSourcePane }
                settingsLink(.mediaSelector) { mediaSelectorPane }
            }

            Section("Network & Storage") {
                settingsLink(.server) { serverPane }
                settingsLink(.proxy) { proxyPane }
                settingsLink(.bitTorrent) { bitTorrentPane }
                settingsLink(.storage) { storagePane }
            }

            Section("Others") {
                settingsLink(.update) { updatePane }
                settingsLink(.log) { logPane }
                settingsLink(.settingsBackup) { backupPane }
                settingsLink(.about) { aboutPane }
                if settings.debug.enabled {
                    settingsLink(.debug) { debugPane }
                }
            }
        }
        .navigationTitle(AniL10n.string(forKey: "settings"))
        .task {
            if let container {
                settings = await container.settingsStore.read()
                logFiles = await container.logWriter.listLogFiles()
            }
        }
        .onChange(of: settings) { _, updated in
            guard let container else { return }
            Task { try? await container.settingsStore.write(updated) }
        }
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
                Section("Signed In") {
                    LabeledContent("Nickname", value: user.nickname)
                    if let email = user.email { LabeledContent("Email", value: email) }
                    if let bgm = user.bangumiUsername { LabeledContent("Bangumi", value: "@\(bgm)") }
                }
                Section("Sync & Devices") {
                    Button("Resolve Bangumi Conflicts", action: onOpenBangumiMerge)
                    Button("Scan QR to Sign In Device", action: onOpenQRScan)
                }
                Section {
                    Button("Sign Out", role: .destructive) {
                        Task { await container?.sessionManager.signOut() }
                    }
                }
            } else {
                Section {
                    Button("Sign In / Register", action: onOpenLogin)
                }
            }
        }
        .navigationTitle(SettingsTab.profile.title)
    }

    private var appearancePane: some View {
        Form {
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
                Toggle("Auto Play Next Episode", isOn: $settings.videoScaffold.autoPlayNext)
                Toggle("Auto Mark Watched (90%)", isOn: $settings.videoScaffold.autoMarkDone)
                Toggle("Auto Skip OP/ED", isOn: $settings.videoScaffold.autoSkipOpEd)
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
                Toggle("Enable Regex Filter", isOn: $settings.danmaku.enableRegexFilter)
                Toggle("Use Server Filtered Pool", isOn: $settings.danmaku.useServerFilteredPool)
                Picker("Script Conversion", selection: $settings.danmaku.textConversion) {
                    ForEach(DanmakuTextConversionMode.allCases, id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
            }
            Section("Watch Together") {
                Toggle("Enable Watch Together", isOn: $settings.watchTogether.enabled)
            }
        }
    }

    private var mediaSourcePane: some View {
        Form {
            Section("Create / Edit Data Sources") {
                Button("CSS Selector Source (web-selector)") {
                    onOpenEditSource("web-selector", UUID().uuidString)
                }
                Button("JSON API Source (json-api)") {
                    onOpenEditSource("json-api", UUID().uuidString)
                }
                Button("Jellyfin / Emby / Ikaros Server") {
                    onOpenEditSource("jellyfin", UUID().uuidString)
                }
            }
        }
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
        }
    }

    private var bitTorrentPane: some View {
        Form {
            Section("iOS BitTorrent Support") {
                Text("Peer-to-peer libtorrent is disabled on iOS. Online sources (Selector, JSON API, Jellyfin/Emby, Ikaros) and HTTP/HLS offline caching are active.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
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
                LabeledContent("Version", value: "5.0.0 (SwiftUI)")
                LabeledContent("Platform", value: "iOS / iPadOS 17+")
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
                        if let data = try? await container?.settingsStore.exportJSONData(),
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
                        if let imported = try? await container?.settingsStore.importJSONData(data) {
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
                    Text("Pure Swift / SwiftUI Edition · v5.0.0")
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
            settings = await container.settingsStore.read()
        }
        .onChange(of: settings) { _, updated in
            Task { try? await container.settingsStore.write(updated) }
        }
    }
}

/// Interactive Datasource Editor supporting `web-selector`, `json-api`, and `jellyfin`/`ikaros`.
public struct MediaSourceEditorView: View {
    private let factoryID: String
    private let instanceID: String

    @State private var displayName = "Custom Source"
    @State private var baseURL = "https://example.com"
    @State private var searchURLTemplate = "https://example.com/search?wd={keyword}"
    @State private var subjectSelector = ".anime-card a"
    @State private var episodeListSelector = ".episode-list"
    @State private var testHTMLSample = "<div class=\"anime-card\"><a href=\"/anime/1\">Sample Anime</a></div>"
    @State private var testOutput = ""

    public init(factoryID: String, instanceID: String) {
        self.factoryID = factoryID
        self.instanceID = instanceID
    }

    public var body: some View {
        Form {
            Section("General") {
                LabeledContent("Factory", value: factoryID)
                LabeledContent("Instance ID", value: instanceID)
                TextField("Display Name", text: $displayName)
                TextField("Base URL", text: $baseURL)
            }
            if factoryID == "web-selector" {
                Section("CSS Selectors") {
                    TextField("Search URL Template", text: $searchURLTemplate)
                    TextField("Subject Item Selector", text: $subjectSelector)
                    TextField("Episode List Selector", text: $episodeListSelector)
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
            }
        }
        .navigationTitle("Edit Data Source")
    }

    private func runSelectorTest() {
        let config = SelectorMediaSourceConfig(
            searchURLTemplate: searchURLTemplate,
            baseURL: baseURL,
            subjectItemSelector: subjectSelector,
            episodeListSelector: episodeListSelector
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
