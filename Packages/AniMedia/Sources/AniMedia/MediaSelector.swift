import AniData
import Foundation

/// User preference overrides used during media ranking and auto-selection.
public struct MediaSelectionPreferences: Equatable, Sendable {
    public let preferredKind: MediaSourceKind
    public let preferredSourceID: String?
    public let preferredAlliance: String?
    public let preferredResolution: String?
    public let preferredSubtitleLanguage: String?

    public init(
        preferredKind: MediaSourceKind = .web,
        preferredSourceID: String? = nil,
        preferredAlliance: String? = nil,
        preferredResolution: String? = "1080P",
        preferredSubtitleLanguage: String? = "CHS"
    ) {
        self.preferredKind = preferredKind
        self.preferredSourceID = preferredSourceID
        self.preferredAlliance = preferredAlliance
        self.preferredResolution = preferredResolution
        self.preferredSubtitleLanguage = preferredSubtitleLanguage
    }
}

/// 7-level deterministic media filtering & ranking algorithm matching `MediaSelectorFilterSortAlgorithm`.
public enum MediaSelectorAlgorithm {
    /// Filters candidates to those matching the requested episode (or keeps all if `includeUnmatched`).
    public static func filterAndSort(
        matches: [MediaMatch],
        request: MediaFetchRequest,
        preferences: MediaSelectionPreferences,
        includeUnmatched: Bool = false,
        performance: [String: SourcePerformance] = [:]
    ) -> [MediaMatch] {
        let filtered: [MediaMatch]
        if includeUnmatched {
            filtered = matches
        } else {
            filtered = matches.filter {
                $0.media.episodeRange.matches(
                    episodeSort: request.episodeSort,
                    episodeEp: request.episodeEp,
                    splitSeasonOffset: request.splitSeasonOffset
                )
            }
        }

        let now = Date()
        // Stable tie-broken sort across Animeko's 7 priority levels.
        return filtered.enumerated().sorted { lhs, rhs in
            let a = lhs.element
            let b = rhs.element

            // 1. Exact episode match before fuzzy/partial
            if a.kind != b.kind { return a.kind < b.kind }

            // 2. Subtitle compatibility (prefer non-empty or matching preferred language)
            let aSub = subtitleScore(a.media, preferred: preferences.preferredSubtitleLanguage)
            let bSub = subtitleScore(b.media, preferred: preferences.preferredSubtitleLanguage)
            if aSub != bSub { return aSub > bSub }

            // 3. LocalCache always wins, then preferred source kind
            let aKindScore = kindPriority(a.media.kind, preferred: preferences.preferredKind)
            let bKindScore = kindPriority(b.media.kind, preferred: preferences.preferredKind)
            if aKindScore != bKindScore { return aKindScore < bKindScore }

            // 4. Locality (Local < LAN < Online)
            if a.media.location != b.media.location { return a.media.location < b.media.location }

            // Within the same locality honor an explicit preference, then weigh tier against observed reliability.
            if a.media.kind == .web && b.media.kind == .web && !performance.isEmpty {
                let pinnedA = a.media.mediaSourceId == preferences.preferredSourceID
                let pinnedB = b.media.mediaSourceId == preferences.preferredSourceID
                if pinnedA != pinnedB { return pinnedA }
                let scoreA = (performance[a.media.mediaSourceId]?.cost(at: now) ?? 4) + Double(a.media.tier) * 0.25
                let scoreB = (performance[b.media.mediaSourceId]?.cost(at: now) ?? 4) + Double(b.media.tier) * 0.25
                if scoreA != scoreB { return scoreA < scoreB }
            }
            if a.media.tier != b.media.tier { return a.media.tier < b.media.tier }

            // 6. Preferred source / alliance / resolution boost
            let aPref = preferenceBoost(a.media, preferences: preferences)
            let bPref = preferenceBoost(b.media, preferences: preferences)
            if aPref != bPref { return aPref > bPref }

            let aCost = performance[a.media.mediaSourceId]?.cost(at: now) ?? 4
            let bCost = performance[b.media.mediaSourceId]?.cost(at: now) ?? 4
            if aCost != bCost { return aCost < bCost }

            // 7. Newer publish time first, then preserve original order
            if a.media.publishedTimeMillis != b.media.publishedTimeMillis {
                return a.media.publishedTimeMillis > b.media.publishedTimeMillis
            }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    /// 2-stage auto-selection heuristic prioritizing local caches, remembered sources,
    /// and online (`.web`) streams before BitTorrent sources.
    public static func selectAutomatically(
        rankedMatches: [MediaMatch],
        rememberedWebSourceID: String?,
        elapsedSeconds: TimeInterval,
        fetchCompleted: Bool,
        fastStart: Bool = true,
        hasCachedCatalog: Bool = false
    ) -> MediaMatch? {
        if let local = rankedMatches.first(where: { $0.media.kind == .localCache }) {
            return local
        }
        if let rememberedWebSourceID,
           let remembered = rankedMatches.first(where: { $0.media.kind == .web && $0.media.mediaSourceId == rememberedWebSourceID && $0.kind == .exact }) {
            return remembered
        }
        if elapsedSeconds < (fastStart ? 0.8 : 5) && !fetchCompleted && !(fastStart && hasCachedCatalog) {
            return rankedMatches.first { $0.media.kind == .web && $0.media.tier == 0 && $0.kind == .exact }
        }
        if elapsedSeconds < (fastStart ? 2 : 15) && !fetchCompleted {
            return rankedMatches.first { $0.media.kind == .web && $0.kind == .exact }
        }
        if let exact = rankedMatches.first(where: { $0.media.kind == .web && $0.kind == .exact }) { return exact }
        if let rememberedWebSourceID,
           let rememberedAny = rankedMatches.first(where: { $0.media.kind == .web && $0.media.mediaSourceId == rememberedWebSourceID }) {
            return rememberedAny
        }
        if let online = rankedMatches.first(where: { $0.media.kind == .web }) {
            return online
        }
        return fetchCompleted || elapsedSeconds >= 15 ? rankedMatches.first : nil
    }

    private static func subtitleScore(_ media: AniMediaItem, preferred: String?) -> Int {
        guard let preferred, !preferred.isEmpty else { return 0 }
        let target = preferred.lowercased()
        if media.properties.subtitleLanguageIDs.contains(where: { $0.lowercased() == target }) {
            return 2
        }
        return media.properties.subtitleLanguageIDs.isEmpty ? 1 : 0
    }

    private static func kindPriority(_ kind: MediaSourceKind, preferred: MediaSourceKind) -> Int {
        if kind == .localCache { return 0 }
        if kind == preferred { return 1 }
        return 2
    }

    private static func preferenceBoost(_ media: AniMediaItem, preferences: MediaSelectionPreferences) -> Int {
        var score = 0
        if let src = preferences.preferredSourceID, media.mediaSourceId == src { score += 4 }
        if let alliance = preferences.preferredAlliance, !alliance.isEmpty,
           media.properties.alliance.caseInsensitiveCompare(alliance) == .orderedSame {
            score += 2
        }
        if let res = preferences.preferredResolution, !res.isEmpty,
           media.properties.resolution.localizedCaseInsensitiveContains(res) {
            score += 1
        }
        return score
    }
}
