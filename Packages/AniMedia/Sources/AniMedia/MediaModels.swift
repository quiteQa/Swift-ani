import Foundation

/// Network locality of a media resource, ordered by playback preference.
public enum MediaLocation: Int, Codable, Comparable, Sendable {
    case local = 0
    case lan = 1
    case online = 2

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// Subtitle rendering type associated with a candidate media resource.
public enum SubtitleKind: String, Codable, Sendable {
    case internalEmbedded = "INTERNAL_EMBEDDED"
    case externalTrack = "EXTERNAL"
    case hardcoded = "HARDCODED"
    case unknown = "UNKNOWN"
}

/// Download/playback location of a resolved or pending media resource.
public enum ResourceLocation: Codable, Equatable, Hashable, Sendable {
    case httpStreaming(url: String, headers: [String: String] = [:])
    case webVideo(url: String, headers: [String: String] = [:], apiParameters: [String: String]? = nil)
    case localFile(path: String, fileType: String = "mp4", originalURL: String? = nil)
    case magnetLink(uri: String)
    case httpTorrentFile(url: String)

    public var uri: String {
        switch self {
        case .httpStreaming(let url, _): url
        case .webVideo(let url, _, _): url
        case .localFile(let path, _, _): path
        case .magnetLink(let uri): uri
        case .httpTorrentFile(let url): url
        }
    }
}

/// Episode number or range represented by a media candidate.
public enum EpisodeRange: Codable, Equatable, Hashable, Sendable {
    case single(String)
    case range(start: Double, end: Double)
    case unknown

    public func matches(episodeSort: String, episodeEp: String? = nil, splitSeasonOffset: Int = 0) -> Bool {
        let targets = Self.candidateNumbers(sort: episodeSort, ep: episodeEp, splitSeasonOffset: splitSeasonOffset)
        switch self {
        case .single(let value):
            let normalized = Self.normalizeToken(value)
            if normalized == Self.normalizeToken(episodeSort) { return true }
            if let ep = episodeEp, normalized == Self.normalizeToken(ep) { return true }
            if let v = Self.parseNumber(value) {
                return targets.contains { abs($0 - v) < 0.001 }
            }
            return false
        case .range(let start, let end):
            return targets.contains { $0 >= start - 0.001 && $0 <= end + 0.001 }
        case .unknown:
            return false
        }
    }

    public static func parse(fromEpisodeName name: String) -> EpisodeRange {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let rangeMatch = trimmed.range(of: #"(\d+(?:\.\d+)?)\s*[-~～]\s*(\d+(?:\.\d+)?)"#, options: .regularExpression) {
            let sub = String(trimmed[rangeMatch])
            let nums = sub.components(separatedBy: CharacterSet(charactersIn: "-~～")).compactMap { parseNumber($0) }
            if nums.count == 2, nums[0] <= nums[1] {
                return .range(start: nums[0], end: nums[1])
            }
        }
        if let numMatch = trimmed.range(of: #"\d+(?:\.\d+)?"#, options: .regularExpression) {
            return .single(String(trimmed[numMatch]))
        }
        return .unknown
    }

    private static func candidateNumbers(sort: String, ep: String?, splitSeasonOffset: Int) -> [Double] {
        var nums: [Double] = []
        if let s = parseNumber(sort) {
            nums.append(s)
            if splitSeasonOffset > 0 && s > Double(splitSeasonOffset) {
                nums.append(s - Double(splitSeasonOffset))
            }
        }
        if let ep, let e = parseNumber(ep) {
            nums.append(e)
        }
        return nums
    }

    private static func normalizeToken(_ token: String) -> String {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if let d = parseNumber(trimmed) {
            return d.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(d)) : String(d)
        }
        return trimmed.lowercased()
    }

    private static func parseNumber(_ raw: String) -> Double? {
        Double(raw.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

/// Descriptive metadata attached to a media candidate.
public struct MediaProperties: Codable, Equatable, Hashable, Sendable {
    public let subjectName: String
    public let episodeName: String
    public let subtitleLanguageIDs: [String]
    public let resolution: String
    public let alliance: String
    public let sizeBytes: Int64
    public let subtitleKind: SubtitleKind

    public init(
        subjectName: String,
        episodeName: String,
        subtitleLanguageIDs: [String] = [],
        resolution: String = "",
        alliance: String = "",
        sizeBytes: Int64 = 0,
        subtitleKind: SubtitleKind = .unknown
    ) {
        self.subjectName = subjectName
        self.episodeName = episodeName
        self.subtitleLanguageIDs = subtitleLanguageIDs
        self.resolution = resolution
        self.alliance = alliance
        self.sizeBytes = sizeBytes
        self.subtitleKind = subtitleKind
    }
}

/// Concrete media item returned by any `MediaSource`.
public struct AniMediaItem: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let mediaId: String
    public let mediaSourceId: String
    public let originalTitle: String
    public let download: ResourceLocation
    public let episodeRange: EpisodeRange
    public let properties: MediaProperties
    public let location: MediaLocation
    public let kind: MediaSourceKind
    public let publishedTimeMillis: Int64
    public let tier: Int
    public let tags: Set<String>

    public var id: String { mediaId }

    public init(
        mediaId: String,
        mediaSourceId: String,
        originalTitle: String,
        download: ResourceLocation,
        episodeRange: EpisodeRange,
        properties: MediaProperties,
        location: MediaLocation = .online,
        kind: MediaSourceKind = .web,
        publishedTimeMillis: Int64 = 0,
        tier: Int = 2,
        tags: Set<String> = []
    ) {
        self.mediaId = mediaId
        self.mediaSourceId = mediaSourceId
        self.originalTitle = originalTitle
        self.download = download
        self.episodeRange = episodeRange
        self.properties = properties
        self.location = location
        self.kind = kind
        self.publishedTimeMillis = publishedTimeMillis
        self.tier = tier
        self.tags = tags
    }
}

/// Match quality returned by a `MediaSource` fetch.
public enum MatchKind: Int, Codable, Comparable, Sendable {
    case exact = 0
    case fuzzy = 1
    case partial = 2

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

public struct MediaMatch: Equatable, Hashable, Sendable {
    public let media: AniMediaItem
    public let kind: MatchKind

    public init(media: AniMediaItem, kind: MatchKind = .exact) {
        self.media = media
        self.kind = kind
    }
}

/// Subject-scoped media query passed to `MediaSource.fetch`.
public struct MediaFetchRequest: Equatable, Sendable {
    public let subjectId: Int
    public let subjectNames: [String]
    public let episodeSort: String
    public let episodeEp: String?
    public let episodeName: String
    public let splitSeasonOffset: Int

    public init(
        subjectId: Int,
        subjectNames: [String],
        episodeSort: String,
        episodeEp: String? = nil,
        episodeName: String = "",
        splitSeasonOffset: Int = 0
    ) {
        self.subjectId = subjectId
        self.subjectNames = subjectNames
        self.episodeSort = episodeSort
        self.episodeEp = episodeEp
        self.episodeName = episodeName
        self.splitSeasonOffset = splitSeasonOffset
    }
}

/// Manual browse candidate subject returned by `MediaSource.searchSubjects`.
public struct BrowsableSubject: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let mediaSourceId: String
    public let name: String
    public let url: String
    public let imageURL: String?

    public init(id: String, mediaSourceId: String, name: String, url: String, imageURL: String? = nil) {
        self.id = id
        self.mediaSourceId = mediaSourceId
        self.name = name
        self.url = url
        self.imageURL = imageURL
    }
}

/// Subject-scoped media source protocol matching Animeko's `MediaSource`.
public protocol MediaSource: Sendable {
    var mediaSourceId: String { get }
    var displayName: String { get }
    var kind: MediaSourceKind { get }
    var tier: Int { get }
    var tags: Set<String> { get }
    var supportsBrowsing: Bool { get }

    func fetch(query: MediaFetchRequest) async throws -> [MediaMatch]
    func searchSubjects(keyword: String) async throws -> [BrowsableSubject]
    func browseSubject(_ subject: BrowsableSubject) async throws -> [AniMediaItem]
}

public extension MediaSource {
    var tier: Int { 2 }
    var tags: Set<String> { [] }
    var supportsBrowsing: Bool { false }

    func searchSubjects(keyword: String) async throws -> [BrowsableSubject] { [] }
    func browseSubject(_ subject: BrowsableSubject) async throws -> [AniMediaItem] { [] }
}

/// Title normalization and candidate ranking utilities shared by `SelectorMediaSource` and `JsonApiMediaSource`.
public enum MediaTitleMatcher {
    /// Converts Traditional Chinese to Simplified Chinese (where supported), lowercases,
    /// and strips whitespace, punctuation, and symbols for robust cross-site comparison.
    public static func normalize(_ raw: String) -> String {
        let simplified = raw.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? raw
        let lowered = simplified.lowercased()
        let scalars = lowered.unicodeScalars.filter { scalar in
            !CharacterSet.whitespacesAndNewlines.contains(scalar)
                && !CharacterSet.punctuationCharacters.contains(scalar)
                && !CharacterSet.symbols.contains(scalar)
        }
        return String(String.UnicodeScalarView(scalars))
    }

    /// Converts Traditional Chinese characters to Simplified Chinese while preserving spacing.
    public static func toSimplified(_ raw: String) -> String {
        raw.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? raw
    }

    /// A year and a translated title can share a catalog label. Keep season and edition markers.
    private static func catalogNames(_ raw: String) -> Set<String> {
        let plain = raw.replacingOccurrences(
            of: #"\s*[\(（\[【](?:19|20)\d{2}[\)）\]】]\s*$"#, with: "", options: .regularExpression
        ).trimmingCharacters(in: .whitespacesAndNewlines)
        var names: Set<String> = [normalize(plain)]
        let release = edition(plain)
        if release.hasPrefix("s"), release.dropFirst().first?.isNumber == true {
            let stem = plain.replacingOccurrences(of: seasonPattern, with: "", options: [.regularExpression, .caseInsensitive])
            names.insert(normalize(stem) + release)
        }
        let tokens = plain.split(whereSeparator: { $0.isWhitespace || $0 == "/" || $0 == "｜" })
        if tokens.count >= 2 {
            let first = String(tokens[0])
            let rest = tokens.dropFirst().joined(separator: " ")
            let cjk = first.range(of: #"[\p{Han}]"#, options: .regularExpression) != nil
            let japanese = rest.range(of: #"[\p{Hiragana}\p{Katakana}]"#, options: .regularExpression) != nil
            let english = rest.range(of: #"^[A-Za-z][A-Za-z !'.,:-]+$"#, options: .regularExpression) != nil
            if cjk, normalize(first).count >= 3, japanese || (english && raw != plain) {
                names.insert(normalize(first))
                names.insert(normalize(rest))
            }
        }
        names.remove("")
        return names
    }

    private static let seasonPattern = #"(?:第\s*[零〇一二三四五六七八九十百0-9]+\s*[季期部]|(?:\bseason\s*|\bs)0*\d+\b|\b\d+(?:st|nd|rd|th)\s+season\b)"#

    private static func edition(_ raw: String) -> String {
        let title = toSimplified(raw).lowercased()
        let season = seasonPattern
        if let range = title.range(of: season, options: .regularExpression) {
            let token = String(title[range])
            let digits = token.filter(\.isNumber)
            if let number = Int(digits) { return "s\(number)" }
            let numeral = token.filter { "零〇一二三四五六七八九十百".contains($0) }
            if let n = ["零","一","二","三","四","五","六","七","八","九","十"].firstIndex(of: numeral) {
                return "s\(n)"
            }
            return normalize(token)
        }
        for marker in ["剧场版", "电影版", "総集編", "总集篇", "特别篇", "特別編", "外传"] where title.contains(marker) {
            return marker
        }
        if let range = title.range(of: #"\b(?:movie|ova|oad|specials?)\b"#, options: .regularExpression) {
            return String(title[range])
        }
        return ""
    }

    /// Ranks browsable search results against target subject names and returns `(subject, matchKind)` pairs.
    public static func rankSubjects(
        _ subjects: [BrowsableSubject],
        against targetNames: [String],
        limit: Int = 3
    ) -> [(subject: BrowsableSubject, kind: MatchKind)] {
        guard !subjects.isEmpty else { return [] }
        let normalizedTargets = Set(targetNames.flatMap { catalogNames($0) })
        let editions = Set(targetNames.map(edition)).subtracting([""])
        guard !normalizedTargets.isEmpty else {
            return Array(subjects.prefix(limit)).map { ($0, .fuzzy) }
        }

        let scored: [(index: Int, subject: BrowsableSubject, score: Double, kind: MatchKind)] = subjects.enumerated().map { idx, subject in
            let release = edition(subject.name)
            if !release.isEmpty && !editions.contains(release) && !(release == "s1" && editions.isEmpty) {
                return (idx, subject, -1, .fuzzy)
            }
            let cand = normalize(subject.name)
            let aliases = catalogNames(subject.name)
            guard !cand.isEmpty else { return (idx, subject, 0, .fuzzy) }

            var bestScore: Double = 0
            var bestKind: MatchKind = .fuzzy

            for target in normalizedTargets {
                if aliases.contains(target) {
                    bestScore = max(bestScore, 100.0)
                    bestKind = .exact
                } else if cand.contains(target) || target.contains(cand) {
                    let shorter = Double(min(cand.count, target.count))
                    let longer = Double(max(cand.count, target.count))
                    let ratio = longer > 0 ? (shorter / longer) : 0
                    let score = 65.0 + ratio * 30.0
                    if score > bestScore {
                        bestScore = score
                        bestKind = ratio >= 0.55 && (editions.isEmpty || editions.contains(release)) ? .exact : .fuzzy
                    }
                } else {
                    let candSet = Set(cand)
                    let targetSet = Set(target)
                    let inter = candSet.intersection(targetSet).count
                    let union = candSet.union(targetSet).count
                    let jaccard = union > 0 ? Double(inter) / Double(union) : 0
                    let score = jaccard * 55.0
                    if score > bestScore {
                        bestScore = score
                        bestKind = .fuzzy
                    }
                }
            }
            return (idx, subject, bestScore, bestKind)
        }

        let sorted = scored.filter { $0.score >= 0 }.sorted { lhs, rhs in
            if abs(lhs.score - rhs.score) > 0.5 {
                return lhs.score > rhs.score
            }
            if lhs.subject.name.count != rhs.subject.name.count {
                return lhs.subject.name.count < rhs.subject.name.count
            }
            return lhs.index < rhs.index
        }

        let positive = sorted.filter { $0.score >= 15.0 }
        let chosen = positive.isEmpty ? Array(sorted.prefix(min(limit, 2))) : Array(positive.prefix(limit))
        return chosen.map { ($0.subject, $0.kind) }
    }
}
