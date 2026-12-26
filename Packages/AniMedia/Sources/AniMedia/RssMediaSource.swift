import AniCore
import Foundation

/// Configuration for a generic RSS/XML BitTorrent media source (Mikan, DMHY, ACG.RIP, Nyaa, etc.).
public struct RssMediaSourceConfig: Codable, Equatable, Sendable {
    public var searchURLTemplate: String
    public var tier: Int
    public var tags: [String]

    public init(
        searchURLTemplate: String,
        tier: Int = 1,
        tags: [String] = ["bt", "rss"]
    ) {
        self.searchURLTemplate = searchURLTemplate
        self.tier = tier
        self.tags = tags
    }

    /// Built-in RSS BT presets ready for 1-tap setup.
    public static let presets: [(id: String, name: String, url: String)] = [
        ("mikan", "Mikan 蜜柑计划", "https://mikanani.me/RSS/Search?searchstr={keyword}"),
        ("dmhy", "DMHY 动漫花园", "https://share.dmhy.org/topics/rss/rss.xml?keyword={keyword}"),
        ("acgrip", "ACG.RIP", "https://acg.rip/.xml?term={keyword}"),
        ("nyaa", "Nyaa", "https://nyaa.si/?page=rss&q={keyword}&c=1_2&f=0"),
    ]
}

/// Parses RSS 2.0 XML feeds into `AniMediaItem` BitTorrent candidates with alliance, resolution, and subtitle tags.
public struct RssMediaSource: MediaSource {
    public let mediaSourceId: String
    public let displayName: String
    public let kind: MediaSourceKind = .bitTorrent
    public let supportsBrowsing: Bool = true
    public let config: RssMediaSourceConfig
    private let httpClient: AniHTTPClient

    public var tier: Int { config.tier }
    public var tags: Set<String> { Set(config.tags) }

    public init(
        mediaSourceId: String,
        displayName: String,
        config: RssMediaSourceConfig,
        httpClient: AniHTTPClient
    ) {
        self.mediaSourceId = mediaSourceId
        self.displayName = displayName
        self.config = config
        self.httpClient = httpClient
    }

    public func fetch(query: MediaFetchRequest) async throws -> [MediaMatch] {
        var collected: [MediaMatch] = []
        var seenIDs: Set<String> = []
        for keyword in query.subjectNames.prefix(2) where !keyword.isEmpty {
            let items = try await searchItems(keyword: keyword)
            for item in items where seenIDs.insert(item.mediaId).inserted {
                let exact = item.episodeRange.matches(
                    episodeSort: query.episodeSort,
                    episodeEp: query.episodeEp,
                    splitSeasonOffset: query.splitSeasonOffset
                )
                collected.append(MediaMatch(media: item, kind: exact ? .exact : .fuzzy))
            }
            if !collected.isEmpty { break }
        }
        return collected
    }

    public func searchSubjects(keyword: String) async throws -> [BrowsableSubject] {
        [
            BrowsableSubject(
                id: keyword,
                mediaSourceId: mediaSourceId,
                name: "\(displayName): \(keyword)",
                url: keyword,
                imageURL: nil
            ),
        ]
    }

    public func browseSubject(_ subject: BrowsableSubject) async throws -> [AniMediaItem] {
        try await searchItems(keyword: subject.url)
    }

    public func searchItems(keyword: String) async throws -> [AniMediaItem] {
        let encoded = keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? keyword
        let urlString = config.searchURLTemplate
            .replacingOccurrences(of: "{keyword}", with: encoded)
            .replacingOccurrences(of: "{page}", with: "1")
        let response = try await httpClient.send(AniHTTPRequest(
            method: .get,
            pathOrURL: urlString,
            headers: ["Accept": "application/rss+xml, application/xml, text/xml"],
            requiresAuth: false,
            useAniServerFailover: false,
            attachInstallID: false
        ))
        guard response.isSuccess else {
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: nil, bodyPreview: "")
        }
        return parseRSSFeed(data: response.body, subjectName: keyword)
    }

    /// Parses raw RSS 2.0 XML bytes into `AniMediaItem` entries.
    public func parseRSSFeed(data: Data, subjectName: String) -> [AniMediaItem] {
        let delegate = RSSFeedXMLParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()

        return delegate.entries.compactMap { entry -> AniMediaItem? in
            let title = entry.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return nil }
            let rawDownload = entry.enclosureURL ?? entry.link
            guard let downloadURL = rawDownload?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !downloadURL.isEmpty else { return nil }

            let location: ResourceLocation
            if downloadURL.lowercased().hasPrefix("magnet:") {
                location = .magnetLink(uri: downloadURL)
            } else {
                location = .httpTorrentFile(url: downloadURL)
            }

            let parsedMeta = Self.parseReleaseMetadata(from: title, fallbackAlliance: displayName)
            let mediaId = "\(mediaSourceId):\(entry.guid ?? downloadURL)"
            return AniMediaItem(
                mediaId: mediaId,
                mediaSourceId: mediaSourceId,
                originalTitle: title,
                download: location,
                episodeRange: parsedMeta.episodeRange,
                properties: MediaProperties(
                    subjectName: subjectName,
                    episodeName: title,
                    subtitleLanguageIDs: parsedMeta.subtitleLanguages,
                    resolution: parsedMeta.resolution,
                    alliance: parsedMeta.alliance,
                    sizeBytes: entry.enclosureLength,
                    subtitleKind: .internalEmbedded
                ),
                location: .online,
                kind: .bitTorrent,
                publishedTimeMillis: entry.publishedMillis,
                tier: config.tier,
                tags: Set(config.tags)
            )
        }
    }

    public struct ReleaseMetadata: Equatable, Sendable {
        public let alliance: String
        public let resolution: String
        public let subtitleLanguages: [String]
        public let episodeRange: EpisodeRange
    }

    public static func parseReleaseMetadata(from title: String, fallbackAlliance: String) -> ReleaseMetadata {
        // Extract leading fansub group tag `[Group]` or `【Group】`
        var alliance = fallbackAlliance
        if let match = title.range(of: #"^(?:\[([^\]]+)\]|【([^】]+)】)"#, options: .regularExpression) {
            let raw = String(title[match]).trimmingCharacters(in: CharacterSet(charactersIn: "[]【】 "))
            if !raw.isEmpty { alliance = raw }
        }

        let upper = title.uppercased()
        let resolution: String
        if upper.contains("2160P") || upper.contains("4K") {
            resolution = "2160P"
        } else if upper.contains("1080P") || upper.contains("1920X1080") {
            resolution = "1080P"
        } else if upper.contains("720P") || upper.contains("1280X720") {
            resolution = "720P"
        } else {
            resolution = ""
        }

        var langs: [String] = []
        if upper.contains("CHS") || upper.contains("GB") || title.contains("简") { langs.append("CHS") }
        if upper.contains("CHT") || upper.contains("BIG5") || title.contains("繁") { langs.append("CHT") }
        if upper.contains("JPN") || upper.contains("JP") || title.contains("日") { langs.append("JPN") }
        if upper.contains("ENG") { langs.append("ENG") }

        // Parse episode number after removing resolution/year tokens
        let cleanedForEp = title
            .replacingOccurrences(of: #"(?i)(2160p|1080p|720p|480p|1920x1080|1280x720|x264|x265|hevc|avc|10bit|8bit|aac|flac|webrip|bdrip|20\d{2})"#, with: " ", options: .regularExpression)
        let episodeRange = EpisodeRange.parse(fromEpisodeName: cleanedForEp)

        return ReleaseMetadata(
            alliance: alliance,
            resolution: resolution,
            subtitleLanguages: langs,
            episodeRange: episodeRange
        )
    }
}

private final class RSSFeedXMLParserDelegate: NSObject, XMLParserDelegate {
    struct RawEntry {
        var title = ""
        var link: String?
        var guid: String?
        var enclosureURL: String?
        var enclosureLength: Int64 = 0
        var publishedMillis: Int64 = 0
    }

    var entries: [RawEntry] = []
    private var currentEntry: RawEntry?
    private var currentElement = ""
    private var currentText = ""

    private static let rfc822Formatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        return df
    }()

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let lower = elementName.lowercased()
        currentElement = lower
        currentText = ""

        if lower == "item" || lower == "entry" {
            currentEntry = RawEntry()
        } else if lower == "enclosure", currentEntry != nil {
            if let url = attributeDict["url"] {
                currentEntry?.enclosureURL = url
            }
            if let lenStr = attributeDict["length"], let len = Int64(lenStr) {
                currentEntry?.enclosureLength = len
            }
        } else if lower == "link", currentEntry != nil, let href = attributeDict["href"] {
            currentEntry?.link = href
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        currentText += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let lower = elementName.lowercased()
        let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)

        if currentEntry != nil {
            switch lower {
            case "title":
                currentEntry?.title += trimmed
            case "link":
                if !trimmed.isEmpty { currentEntry?.link = trimmed }
            case "guid", "id":
                if !trimmed.isEmpty { currentEntry?.guid = trimmed }
            case "pubdate", "published", "updated":
                if let date = Self.rfc822Formatter.date(from: trimmed) ?? ISO8601DateFormatter().date(from: trimmed) {
                    currentEntry?.publishedMillis = Int64(date.timeIntervalSince1970 * 1000)
                }
            case "item", "entry":
                if let completed = currentEntry {
                    entries.append(completed)
                }
                currentEntry = nil
            default:
                break
            }
        }
        currentText = ""
    }
}
