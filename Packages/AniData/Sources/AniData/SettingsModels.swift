import AniCore
import Foundation

// MARK: - Appearance & Theme Settings

public enum DarkModePreference: String, Codable, CaseIterable, Sendable {
    case auto = "AUTO"
    case light = "LIGHT"
    case dark = "DARK"
}

public struct ThemeSettings: Codable, Equatable, Sendable {
    public var darkMode: DarkModePreference
    public var useBlackBackground: Bool
    public var alwaysDarkInEpisodePage: Bool
    public var useDynamicSubjectPageTheme: Bool
    public var seedColorARGB: UInt32
    public var enableAnimatedGradientSubjectPage: Bool
    public var enableFrostedGlassEffect: Bool

    public static let defaultSeedColorARGB: UInt32 = 0xFF4F5BD5

    public init(
        darkMode: DarkModePreference = .auto,
        useBlackBackground: Bool = false,
        alwaysDarkInEpisodePage: Bool = false,
        useDynamicSubjectPageTheme: Bool = false,
        seedColorARGB: UInt32 = Self.defaultSeedColorARGB,
        enableAnimatedGradientSubjectPage: Bool = false,
        enableFrostedGlassEffect: Bool = true
    ) {
        self.darkMode = darkMode
        self.useBlackBackground = useBlackBackground
        self.alwaysDarkInEpisodePage = alwaysDarkInEpisodePage
        self.useDynamicSubjectPageTheme = useDynamicSubjectPageTheme
        self.seedColorARGB = seedColorARGB
        self.enableAnimatedGradientSubjectPage = enableAnimatedGradientSubjectPage
        self.enableFrostedGlassEffect = enableFrostedGlassEffect
    }
}

public enum NsfwDisplayMode: String, Codable, CaseIterable, Sendable {
    case hide = "HIDE"
    case blur = "BLUR"
    case display = "DISPLAY"
}

public enum EpisodeListProgressTheme: String, Codable, CaseIterable, Sendable {
    case lightUp = "LIGHT_UP"
    case action = "ACTION"
}

public struct UISettings: Codable, Equatable, Sendable {
    public var appLanguageTag: String?
    public var initialTab: String
    public var enableCollectionListAnimation: Bool
    public var useOriginalTitle: Bool
    public var ignoreDoneAndDroppedSubjects: Bool
    public var nsfwMode: NsfwDisplayMode
    public var episodeProgressTheme: EpisodeListProgressTheme
    public var showEpisodeImages: Bool

    public init(
        appLanguageTag: String? = nil,
        initialTab: String = "exploration",
        enableCollectionListAnimation: Bool = true,
        useOriginalTitle: Bool = false,
        ignoreDoneAndDroppedSubjects: Bool = false,
        nsfwMode: NsfwDisplayMode = .blur,
        episodeProgressTheme: EpisodeListProgressTheme = .action,
        showEpisodeImages: Bool = true
    ) {
        self.appLanguageTag = appLanguageTag
        self.initialTab = initialTab
        self.enableCollectionListAnimation = enableCollectionListAnimation
        self.useOriginalTitle = useOriginalTitle
        self.ignoreDoneAndDroppedSubjects = ignoreDoneAndDroppedSubjects
        self.nsfwMode = nsfwMode
        self.episodeProgressTheme = episodeProgressTheme
        self.showEpisodeImages = showEpisodeImages
    }
}

// MARK: - Player & Video Settings

public enum FullscreenSwitchMode: String, Codable, CaseIterable, Sendable {
    case alwaysShowFloating = "ALWAYS_SHOW_FLOATING"
    case autoHideFloating = "AUTO_HIDE_FLOATING"
    case onlyInController = "ONLY_IN_CONTROLLER"
}

public enum VideoEnhancementMode: Int, Codable, CaseIterable, Sendable {
    case off = 0
    case performance = 1
    case quality = 2
}

public enum BackgroundPlaybackBehavior: String, Codable, CaseIterable, Sendable {
    case autoPictureInPicture = "AUTO_PICTURE_IN_PICTURE"
    case pause = "PAUSE"
    case backgroundAudio = "BACKGROUND_PLAYBACK"
}

public enum HlsAdFilteringMode: String, Codable, CaseIterable, Sendable {
    case all = "ALL"
    case smart = "SMART"
    case off = "OFF"
}

public struct VideoScaffoldSettings: Codable, Equatable, Sendable {
    public var fullscreenSwitchMode: FullscreenSwitchMode
    public var enableFramePreview: Bool
    public var videoEnhancementDefaultMode: VideoEnhancementMode
    public var pauseVideoOnEditDanmaku: Bool
    public var autoMarkDone: Bool
    public var hideSelectorOnSelect: Bool
    public var autoFullscreenOnLandscapeMode: Bool
    public var autoPlayNext: Bool
    public var autoSkipOpEd: Bool
    public var opEdSkipDurationSeconds: Int
    public var introSkipSeconds: Int
    public var outroSkipSeconds: Int
    public var subtitleScalePercent: Int
    public var subtitleDelayMillis: Int
    public var autoSwitchMediaOnPlayerError: Bool
    public var lockManualSourceSelection: Bool
    public var captchaTimeoutSeconds: Int
    public var hlsAdFilteringMode: HlsAdFilteringMode
    public var fastForwardSpeed: Float
    public var playbackSpeed: Float
    public var rememberPlaybackSpeed: Bool
    public var minPlaybackSpeed: Float
    public var maxPlaybackSpeed: Float
    public var backgroundBehavior: BackgroundPlaybackBehavior
    public var preferAVPlayer: Bool

    public init(
        fullscreenSwitchMode: FullscreenSwitchMode = .alwaysShowFloating,
        enableFramePreview: Bool = true,
        videoEnhancementDefaultMode: VideoEnhancementMode = .off,
        pauseVideoOnEditDanmaku: Bool = true,
        autoMarkDone: Bool = true,
        hideSelectorOnSelect: Bool = false,
        autoFullscreenOnLandscapeMode: Bool = false,
        autoPlayNext: Bool = true,
        autoSkipOpEd: Bool = true,
        opEdSkipDurationSeconds: Int = 85,
        introSkipSeconds: Int = 0,
        outroSkipSeconds: Int = 0,
        subtitleScalePercent: Int = 100,
        subtitleDelayMillis: Int = 0,
        autoSwitchMediaOnPlayerError: Bool = true,
        lockManualSourceSelection: Bool = true,
        captchaTimeoutSeconds: Int = 180,
        hlsAdFilteringMode: HlsAdFilteringMode = .smart,
        fastForwardSpeed: Float = 2.5,
        playbackSpeed: Float = 1.0,
        rememberPlaybackSpeed: Bool = true,
        minPlaybackSpeed: Float = 0.5,
        maxPlaybackSpeed: Float = 2.5,
        backgroundBehavior: BackgroundPlaybackBehavior = .pause,
        preferAVPlayer: Bool = false
    ) {
        self.fullscreenSwitchMode = fullscreenSwitchMode
        self.enableFramePreview = enableFramePreview
        self.videoEnhancementDefaultMode = videoEnhancementDefaultMode
        self.pauseVideoOnEditDanmaku = pauseVideoOnEditDanmaku
        self.autoMarkDone = autoMarkDone
        self.hideSelectorOnSelect = hideSelectorOnSelect
        self.autoFullscreenOnLandscapeMode = autoFullscreenOnLandscapeMode
        self.autoPlayNext = autoPlayNext
        self.autoSkipOpEd = autoSkipOpEd
        self.opEdSkipDurationSeconds = opEdSkipDurationSeconds
        self.introSkipSeconds = min(300, max(0, introSkipSeconds))
        self.outroSkipSeconds = min(300, max(0, outroSkipSeconds))
        self.subtitleScalePercent = min(200, max(50, subtitleScalePercent))
        self.subtitleDelayMillis = min(10_000, max(-10_000, subtitleDelayMillis))
        self.autoSwitchMediaOnPlayerError = autoSwitchMediaOnPlayerError
        self.lockManualSourceSelection = lockManualSourceSelection
        self.captchaTimeoutSeconds = captchaTimeoutSeconds
        self.hlsAdFilteringMode = hlsAdFilteringMode
        self.fastForwardSpeed = fastForwardSpeed
        self.playbackSpeed = playbackSpeed
        self.rememberPlaybackSpeed = rememberPlaybackSpeed
        self.minPlaybackSpeed = minPlaybackSpeed
        self.maxPlaybackSpeed = maxPlaybackSpeed
        self.backgroundBehavior = backgroundBehavior
        self.preferAVPlayer = preferAVPlayer
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.fullscreenSwitchMode = try c.decodeIfPresent(FullscreenSwitchMode.self, forKey: .fullscreenSwitchMode) ?? .alwaysShowFloating
        self.enableFramePreview = try c.decodeIfPresent(Bool.self, forKey: .enableFramePreview) ?? true
        self.videoEnhancementDefaultMode = try c.decodeIfPresent(VideoEnhancementMode.self, forKey: .videoEnhancementDefaultMode) ?? .off
        self.pauseVideoOnEditDanmaku = try c.decodeIfPresent(Bool.self, forKey: .pauseVideoOnEditDanmaku) ?? true
        self.autoMarkDone = try c.decodeIfPresent(Bool.self, forKey: .autoMarkDone) ?? true
        self.hideSelectorOnSelect = try c.decodeIfPresent(Bool.self, forKey: .hideSelectorOnSelect) ?? false
        self.autoFullscreenOnLandscapeMode = try c.decodeIfPresent(Bool.self, forKey: .autoFullscreenOnLandscapeMode) ?? false
        self.autoPlayNext = try c.decodeIfPresent(Bool.self, forKey: .autoPlayNext) ?? true
        self.autoSkipOpEd = try c.decodeIfPresent(Bool.self, forKey: .autoSkipOpEd) ?? true
        self.opEdSkipDurationSeconds = try c.decodeIfPresent(Int.self, forKey: .opEdSkipDurationSeconds) ?? 85
        self.introSkipSeconds = min(300, max(0, try c.decodeIfPresent(Int.self, forKey: .introSkipSeconds) ?? 0))
        self.outroSkipSeconds = min(300, max(0, try c.decodeIfPresent(Int.self, forKey: .outroSkipSeconds) ?? 0))
        self.subtitleScalePercent = min(200, max(50, try c.decodeIfPresent(Int.self, forKey: .subtitleScalePercent) ?? 100))
        self.subtitleDelayMillis = min(10_000, max(-10_000, try c.decodeIfPresent(Int.self, forKey: .subtitleDelayMillis) ?? 0))
        self.autoSwitchMediaOnPlayerError = try c.decodeIfPresent(Bool.self, forKey: .autoSwitchMediaOnPlayerError) ?? true
        self.lockManualSourceSelection = try c.decodeIfPresent(Bool.self, forKey: .lockManualSourceSelection) ?? true
        self.captchaTimeoutSeconds = try c.decodeIfPresent(Int.self, forKey: .captchaTimeoutSeconds) ?? 180
        self.hlsAdFilteringMode = try c.decodeIfPresent(HlsAdFilteringMode.self, forKey: .hlsAdFilteringMode) ?? .smart
        self.fastForwardSpeed = try c.decodeIfPresent(Float.self, forKey: .fastForwardSpeed) ?? 2.5
        self.playbackSpeed = try c.decodeIfPresent(Float.self, forKey: .playbackSpeed) ?? 1.0
        self.rememberPlaybackSpeed = try c.decodeIfPresent(Bool.self, forKey: .rememberPlaybackSpeed) ?? true
        self.minPlaybackSpeed = try c.decodeIfPresent(Float.self, forKey: .minPlaybackSpeed) ?? 0.5
        self.maxPlaybackSpeed = try c.decodeIfPresent(Float.self, forKey: .maxPlaybackSpeed) ?? 2.5
        self.backgroundBehavior = try c.decodeIfPresent(BackgroundPlaybackBehavior.self, forKey: .backgroundBehavior) ?? .pause
        self.preferAVPlayer = try c.decodeIfPresent(Bool.self, forKey: .preferAVPlayer) ?? false
        if !preferAVPlayer && backgroundBehavior == .autoPictureInPicture { backgroundBehavior = .pause }
    }
}

// MARK: - Danmaku, Media Selector, Network & Misc Settings

public enum DanmakuTextConversionMode: String, Codable, CaseIterable, Sendable {
    case original = "ORIGINAL"
    case simplified = "SIMPLIFIED"
    case traditional = "TRADITIONAL"
    case taiwan = "TAIWAN"
    case hongKong = "HONG_KONG"
}

public struct DanmakuRegexFilter: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var regex: String
    public var enabled: Bool

    public init(id: String = UUID().uuidString, name: String, regex: String, enabled: Bool = true) {
        self.id = id
        self.name = name
        self.regex = regex
        self.enabled = enabled
    }
}

public struct DanmakuSettings: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var autoLoad: Bool
    public var fontSize: Float
    public var alpha: Float
    public var strokeWidth: Float
    public var speedPointsPerSecond: Float
    public var safeSeparation: Float
    public var displayAreaFraction: Float
    public var enableColor: Bool
    public var enableTop: Bool
    public var enableFloating: Bool
    public var enableBottom: Bool
    public var textConversion: DanmakuTextConversionMode
    public var enableRegexFilter: Bool
    public var useServerFilteredPool: Bool

    public init(
        enabled: Bool = true,
        autoLoad: Bool = true,
        fontSize: Float = 18,
        alpha: Float = 0.8,
        strokeWidth: Float = 4,
        speedPointsPerSecond: Float = 88,
        safeSeparation: Float = 36,
        displayAreaFraction: Float = 0.25,
        enableColor: Bool = true,
        enableTop: Bool = true,
        enableFloating: Bool = true,
        enableBottom: Bool = false,
        textConversion: DanmakuTextConversionMode = .original,
        enableRegexFilter: Bool = true,
        useServerFilteredPool: Bool = true
    ) {
        self.enabled = enabled
        self.autoLoad = autoLoad
        self.fontSize = fontSize
        self.alpha = alpha
        self.strokeWidth = strokeWidth
        self.speedPointsPerSecond = speedPointsPerSecond
        self.safeSeparation = safeSeparation
        self.displayAreaFraction = displayAreaFraction
        self.enableColor = enableColor
        self.enableTop = enableTop
        self.enableFloating = enableFloating
        self.enableBottom = enableBottom
        self.textConversion = textConversion
        self.enableRegexFilter = enableRegexFilter
        self.useServerFilteredPool = useServerFilteredPool
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        self.autoLoad = try c.decodeIfPresent(Bool.self, forKey: .autoLoad) ?? true
        self.fontSize = try c.decodeIfPresent(Float.self, forKey: .fontSize) ?? 18
        self.alpha = try c.decodeIfPresent(Float.self, forKey: .alpha) ?? 0.8
        self.strokeWidth = try c.decodeIfPresent(Float.self, forKey: .strokeWidth) ?? 4
        self.speedPointsPerSecond = try c.decodeIfPresent(Float.self, forKey: .speedPointsPerSecond) ?? 88
        self.safeSeparation = try c.decodeIfPresent(Float.self, forKey: .safeSeparation) ?? 36
        self.displayAreaFraction = try c.decodeIfPresent(Float.self, forKey: .displayAreaFraction) ?? 0.25
        self.enableColor = try c.decodeIfPresent(Bool.self, forKey: .enableColor) ?? true
        self.enableTop = try c.decodeIfPresent(Bool.self, forKey: .enableTop) ?? true
        self.enableFloating = try c.decodeIfPresent(Bool.self, forKey: .enableFloating) ?? true
        self.enableBottom = try c.decodeIfPresent(Bool.self, forKey: .enableBottom) ?? false
        self.textConversion = try c.decodeIfPresent(DanmakuTextConversionMode.self, forKey: .textConversion) ?? .original
        self.enableRegexFilter = try c.decodeIfPresent(Bool.self, forKey: .enableRegexFilter) ?? true
        self.useServerFilteredPool = try c.decodeIfPresent(Bool.self, forKey: .useServerFilteredPool) ?? true
    }
}

public struct MediaSelectorSettings: Codable, Equatable, Sendable {
    public var preferredSourceKind: String
    public var lastSelectedSourceID: String?
    public var preferredAlliance: String?
    public var preferredResolution: String?
    public var preferredSubtitleLanguage: String?
    public var showDisabledSources: Bool
    public var fastStart = true
    public var learnSourceQuality = true
    public var automaticSourceChecks = true
    public var deduplicateSources = true
    public var cacheEpisodeLists = true
    public var deferVerification = true
    public var parallelResolution = true
    public var preloadOnWiFi = true
    public var searchConcurrency = 5

    public init(
        preferredSourceKind: String = "WEB",
        lastSelectedSourceID: String? = nil,
        preferredAlliance: String? = nil,
        preferredResolution: String? = "1080P",
        preferredSubtitleLanguage: String? = "CHS",
        showDisabledSources: Bool = false
    ) {
        self.preferredSourceKind = preferredSourceKind
        self.lastSelectedSourceID = lastSelectedSourceID
        self.preferredAlliance = preferredAlliance
        self.preferredResolution = preferredResolution
        self.preferredSubtitleLanguage = preferredSubtitleLanguage
        self.showDisabledSources = showDisabledSources
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.preferredSourceKind = try c.decodeIfPresent(String.self, forKey: .preferredSourceKind) ?? "WEB"
        self.lastSelectedSourceID = try c.decodeIfPresent(String.self, forKey: .lastSelectedSourceID)
        self.preferredAlliance = try c.decodeIfPresent(String.self, forKey: .preferredAlliance)
        self.preferredResolution = try c.decodeIfPresent(String.self, forKey: .preferredResolution) ?? "1080P"
        self.preferredSubtitleLanguage = try c.decodeIfPresent(String.self, forKey: .preferredSubtitleLanguage) ?? "CHS"
        self.fastStart = try c.decodeIfPresent(Bool.self, forKey: .fastStart) ?? true
        self.learnSourceQuality = try c.decodeIfPresent(Bool.self, forKey: .learnSourceQuality) ?? true
        self.automaticSourceChecks = try c.decodeIfPresent(Bool.self, forKey: .automaticSourceChecks) ?? true
        self.deduplicateSources = try c.decodeIfPresent(Bool.self, forKey: .deduplicateSources) ?? true
        self.cacheEpisodeLists = try c.decodeIfPresent(Bool.self, forKey: .cacheEpisodeLists) ?? true
        self.deferVerification = try c.decodeIfPresent(Bool.self, forKey: .deferVerification) ?? true
        self.parallelResolution = try c.decodeIfPresent(Bool.self, forKey: .parallelResolution) ?? true
        self.preloadOnWiFi = try c.decodeIfPresent(Bool.self, forKey: .preloadOnWiFi) ?? true
        self.searchConcurrency = min(10, max(2, try c.decodeIfPresent(Int.self, forKey: .searchConcurrency) ?? 5))
        self.showDisabledSources = try c.decodeIfPresent(Bool.self, forKey: .showDisabledSources) ?? false
    }
}

public struct NotificationSettings: Codable, Equatable, Sendable {
    public var enableCommentReplies: Bool
    public var enableReportResults: Bool
    public var enableAccountSecurity: Bool
    public var enableAnnouncements: Bool

    public init(
        enableCommentReplies: Bool = true,
        enableReportResults: Bool = true,
        enableAccountSecurity: Bool = true,
        enableAnnouncements: Bool = true
    ) {
        self.enableCommentReplies = enableCommentReplies
        self.enableReportResults = enableReportResults
        self.enableAccountSecurity = enableAccountSecurity
        self.enableAnnouncements = enableAnnouncements
    }
}

public struct WatchTogetherSettings: Codable, Equatable, Sendable {
    public var enabled: Bool

    public init(enabled: Bool = true) {
        self.enabled = enabled
    }
}

public struct AnalyticsSettings: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var crashReportingEnabled: Bool

    public init(enabled: Bool = true, crashReportingEnabled: Bool = true) {
        self.enabled = enabled
        self.crashReportingEnabled = crashReportingEnabled
    }
}

public struct BitTorrentSettings: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var preferCloudPlayback: Bool
    public var maxConnections: Int
    public var maxCacheMemoryMB: Int
    public var enableDHT: Bool
    public var enablePEX: Bool

    // Scheme C: PikPak Cloud BT
    public var pikpakEmail: String
    public var pikpakAccessToken: String?
    public var pikpakRefreshToken: String?

    // Scheme C: qBittorrent Remote NAS / VPS
    public var qbtEnabled: Bool
    public var qbtServerURL: String
    public var qbtUsername: String
    public var qbtPassword: String
    public var qbtStreamBaseURL: String

    public init(
        enabled: Bool = true,
        preferCloudPlayback: Bool = true,
        maxConnections: Int = 80,
        maxCacheMemoryMB: Int = 24,
        enableDHT: Bool = true,
        enablePEX: Bool = true,
        pikpakEmail: String = "",
        pikpakAccessToken: String? = nil,
        pikpakRefreshToken: String? = nil,
        qbtEnabled: Bool = false,
        qbtServerURL: String = "",
        qbtUsername: String = "",
        qbtPassword: String = "",
        qbtStreamBaseURL: String = ""
    ) {
        self.enabled = enabled
        self.preferCloudPlayback = preferCloudPlayback
        self.maxConnections = maxConnections
        self.maxCacheMemoryMB = maxCacheMemoryMB
        self.enableDHT = enableDHT
        self.enablePEX = enablePEX
        self.pikpakEmail = pikpakEmail
        self.pikpakAccessToken = pikpakAccessToken
        self.pikpakRefreshToken = pikpakRefreshToken
        self.qbtEnabled = qbtEnabled
        self.qbtServerURL = qbtServerURL
        self.qbtUsername = qbtUsername
        self.qbtPassword = qbtPassword
        self.qbtStreamBaseURL = qbtStreamBaseURL
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        self.preferCloudPlayback = try c.decodeIfPresent(Bool.self, forKey: .preferCloudPlayback) ?? true
        self.maxConnections = try c.decodeIfPresent(Int.self, forKey: .maxConnections) ?? 80
        self.maxCacheMemoryMB = try c.decodeIfPresent(Int.self, forKey: .maxCacheMemoryMB) ?? 24
        self.enableDHT = try c.decodeIfPresent(Bool.self, forKey: .enableDHT) ?? true
        self.enablePEX = try c.decodeIfPresent(Bool.self, forKey: .enablePEX) ?? true
        self.pikpakEmail = try c.decodeIfPresent(String.self, forKey: .pikpakEmail) ?? ""
        self.pikpakAccessToken = try c.decodeIfPresent(String.self, forKey: .pikpakAccessToken)
        self.pikpakRefreshToken = try c.decodeIfPresent(String.self, forKey: .pikpakRefreshToken)
        self.qbtEnabled = try c.decodeIfPresent(Bool.self, forKey: .qbtEnabled) ?? false
        self.qbtServerURL = try c.decodeIfPresent(String.self, forKey: .qbtServerURL) ?? ""
        self.qbtUsername = try c.decodeIfPresent(String.self, forKey: .qbtUsername) ?? ""
        self.qbtPassword = try c.decodeIfPresent(String.self, forKey: .qbtPassword) ?? ""
        self.qbtStreamBaseURL = try c.decodeIfPresent(String.self, forKey: .qbtStreamBaseURL) ?? ""
    }
}

public struct DebugSettings: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var showAllUnairedEpisodes: Bool
    public var showPlayFlowFloatingWindow: Bool

    public init(
        enabled: Bool = false,
        showAllUnairedEpisodes: Bool = false,
        showPlayFlowFloatingWindow: Bool = false
    ) {
        self.enabled = enabled
        self.showAllUnairedEpisodes = showAllUnairedEpisodes
        self.showPlayFlowFloatingWindow = showPlayFlowFloatingWindow
    }
}

public struct MCPServerSettings: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var bindHost: String
    public var port: Int
    public var authToken: String
    public var requireAuth: Bool

    public static let defaultBindHost: String = "0.0.0.0"
    public static let defaultPort: Int = 38421

    public init(
        enabled: Bool = false,
        bindHost: String = Self.defaultBindHost,
        port: Int = Self.defaultPort,
        authToken: String = "",
        requireAuth: Bool = true
    ) {
        self.enabled = enabled
        self.bindHost = bindHost
        self.port = port
        self.authToken = authToken
        self.requireAuth = requireAuth
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        self.bindHost = try c.decodeIfPresent(String.self, forKey: .bindHost) ?? Self.defaultBindHost
        self.port = try c.decodeIfPresent(Int.self, forKey: .port) ?? Self.defaultPort
        self.authToken = try c.decodeIfPresent(String.self, forKey: .authToken) ?? ""
        self.requireAuth = try c.decodeIfPresent(Bool.self, forKey: .requireAuth) ?? true
    }

    public static func generateRandomToken(byteCount: Int = 16) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        for i in 0..<byteCount {
            bytes[i] = UInt8.random(in: 0...255)
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
}

/// Complete exportable settings backup snapshot (excludes install ID & server feature flags).
public struct AppSettingsSnapshot: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var theme: ThemeSettings
    public var ui: UISettings
    public var videoScaffold: VideoScaffoldSettings
    public var danmaku: DanmakuSettings
    public var danmakuRegexFilters: [DanmakuRegexFilter]
    public var mediaSelector: MediaSelectorSettings
    public var proxy: HTTPProxyConfiguration
    public var preferredServerURL: String?
    public var notification: NotificationSettings
    public var watchTogether: WatchTogetherSettings
    public var analytics: AnalyticsSettings
    public var bitTorrent: BitTorrentSettings
    public var debug: DebugSettings
    public var logLevel: AniLogLevel
    public var mcpServer: MCPServerSettings

    public init(
        schemaVersion: Int = 1,
        theme: ThemeSettings = ThemeSettings(),
        ui: UISettings = UISettings(),
        videoScaffold: VideoScaffoldSettings = VideoScaffoldSettings(),
        danmaku: DanmakuSettings = DanmakuSettings(),
        danmakuRegexFilters: [DanmakuRegexFilter] = [],
        mediaSelector: MediaSelectorSettings = MediaSelectorSettings(),
        proxy: HTTPProxyConfiguration = .system,
        preferredServerURL: String? = nil,
        notification: NotificationSettings = NotificationSettings(),
        watchTogether: WatchTogetherSettings = WatchTogetherSettings(),
        analytics: AnalyticsSettings = AnalyticsSettings(),
        bitTorrent: BitTorrentSettings = BitTorrentSettings(),
        debug: DebugSettings = DebugSettings(),
        logLevel: AniLogLevel = .off,
        mcpServer: MCPServerSettings = MCPServerSettings()
    ) {
        self.schemaVersion = schemaVersion
        self.theme = theme
        self.ui = ui
        self.videoScaffold = videoScaffold
        self.danmaku = danmaku
        self.danmakuRegexFilters = danmakuRegexFilters
        self.mediaSelector = mediaSelector
        self.proxy = proxy
        self.preferredServerURL = preferredServerURL
        self.notification = notification
        self.watchTogether = watchTogether
        self.analytics = analytics
        self.bitTorrent = bitTorrent
        self.debug = debug
        self.logLevel = logLevel
        self.mcpServer = mcpServer
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        self.theme = try c.decodeIfPresent(ThemeSettings.self, forKey: .theme) ?? ThemeSettings()
        self.ui = try c.decodeIfPresent(UISettings.self, forKey: .ui) ?? UISettings()
        self.videoScaffold = try c.decodeIfPresent(VideoScaffoldSettings.self, forKey: .videoScaffold) ?? VideoScaffoldSettings()
        self.danmaku = try c.decodeIfPresent(DanmakuSettings.self, forKey: .danmaku) ?? DanmakuSettings()
        self.danmakuRegexFilters = try c.decodeIfPresent([DanmakuRegexFilter].self, forKey: .danmakuRegexFilters) ?? []
        self.mediaSelector = try c.decodeIfPresent(MediaSelectorSettings.self, forKey: .mediaSelector) ?? MediaSelectorSettings()
        self.proxy = try c.decodeIfPresent(HTTPProxyConfiguration.self, forKey: .proxy) ?? .system
        self.preferredServerURL = try c.decodeIfPresent(String.self, forKey: .preferredServerURL)
        self.notification = try c.decodeIfPresent(NotificationSettings.self, forKey: .notification) ?? NotificationSettings()
        self.watchTogether = try c.decodeIfPresent(WatchTogetherSettings.self, forKey: .watchTogether) ?? WatchTogetherSettings()
        self.analytics = try c.decodeIfPresent(AnalyticsSettings.self, forKey: .analytics) ?? AnalyticsSettings()
        self.bitTorrent = try c.decodeIfPresent(BitTorrentSettings.self, forKey: .bitTorrent) ?? BitTorrentSettings()
        self.debug = try c.decodeIfPresent(DebugSettings.self, forKey: .debug) ?? DebugSettings()
        self.logLevel = try c.decodeIfPresent(AniLogLevel.self, forKey: .logLevel) ?? .off
        self.mcpServer = try c.decodeIfPresent(MCPServerSettings.self, forKey: .mcpServer) ?? MCPServerSettings()
    }

    /// Returns a copy with sensitive third-party secrets stripped for disk persistence and backup export.
    public func sanitizedForBackup() -> AppSettingsSnapshot {
        var copy = self
        copy.bitTorrent.pikpakAccessToken = nil
        copy.bitTorrent.pikpakRefreshToken = nil
        copy.bitTorrent.qbtPassword = ""
        copy.mcpServer.authToken = ""
        copy.proxy = HTTPProxyConfiguration(
            mode: copy.proxy.mode,
            url: copy.proxy.url,
            username: nil,
            password: nil
        )
        return copy
    }

    /// Merges an imported backup JSON snapshot while keeping all secrets stripped.
    public func mergingImportedBackup(_ imported: AppSettingsSnapshot) -> AppSettingsSnapshot {
        var result = imported.sanitizedForBackup()
        result.mcpServer = mcpServer
        result.mcpServer.authToken = ""
        return result
    }
}
