import AniCore
import AniData
import Foundation
import XCTest
@testable import AniMedia

private actor Probe {
    var active = 0
    var peak = 0
    var order: [String] = []

    func run(id: String, delay: Int) async throws {
        active += 1
        peak = max(peak, active)
        order.append(id)
        defer { active -= 1 }
        try await Task.sleep(for: .milliseconds(delay))
    }
}

private struct SearchStub: MediaSource {
    let mediaSourceId: String
    var displayName: String { mediaSourceId }
    let kind = MediaSourceKind.web
    let probe: Probe
    var delay: Int = 20
    var result: [MediaMatch] = []
    func fetch(query: MediaFetchRequest) async throws -> [MediaMatch] {
        try await probe.run(id: mediaSourceId, delay: delay)
        return result
    }
}

final class MediaDiscoveryTests: XCTestCase {
    private let query = MediaFetchRequest(subjectId: 42, subjectNames: ["Example"], episodeSort: "2")

    private func item(_ source: String, episode: String = "2", host: String = "a.test") -> AniMediaItem {
        AniMediaItem(mediaId: source + episode, mediaSourceId: source, originalTitle: "Example",
                     download: .webVideo(url: "https://\(host)/play/\(episode)"), episodeRange: .single(episode),
                     properties: MediaProperties(subjectName: "Example", episodeName: episode))
    }

    private func selector(_ host: String = "a.test") -> SelectorMediaSource {
        SelectorMediaSource(mediaSourceId: "A", displayName: "A", config: SelectorMediaSourceConfig(
            searchURLTemplate: "https://\(host)/q/{keyword}", subjectItemSelector: "a", episodeListSelector: ".list"
        ), httpClient: AniHTTPClient())
    }

    func testEpisodeCacheIsScopedAndMissesNewEpisodes() async {
        let cache = MediaDiscovery()
        let now = Date()
        let first = MediaFetchRequest(subjectId: 42, subjectNames: ["Example"], episodeSort: "1")
        let third = MediaFetchRequest(subjectId: 42, subjectNames: ["Example"], episodeSort: "3")
        let matches = [MediaMatch(media: item("A", episode: "1")), MediaMatch(media: item("A")),
                       MediaMatch(media: item("A", episode: "3"), kind: .fuzzy)]
        await cache.store(matches, source: selector(), query: first, owner: "alice", now: now)
        let second = await cache.lookup(source: selector(), query: query, owner: "alice")
        let wrongOwner = await cache.lookup(source: selector(), query: query, owner: "bob")
        let wrongConfig = await cache.lookup(source: selector("b.test"), query: query, owner: "alice")
        let missing = await cache.lookup(source: selector(), query: third, owner: "alice")
        let expired = await cache.lookup(source: selector(), query: query, owner: "alice", now: now.addingTimeInterval(901))
        XCTAssertEqual(second, [matches[1]])
        XCTAssertNil(wrongOwner)
        XCTAssertNil(wrongConfig)
        XCTAssertNil(missing)
        XCTAssertNil(expired)
        await cache.record(.failed, sourceID: "A", subjectID: 42, owner: "alice", learn: false)
        let invalidated = await cache.lookup(source: selector(), query: query, owner: "alice")
        XCTAssertNil(invalidated)
    }

    func testConcurrencyAndHealthySourceFirst() async {
        let probe = Probe()
        let cache = MediaDiscovery()
        await cache.record(.verification, sourceID: "0", subjectID: 42, owner: "", learn: true)
        await cache.record(.ready(seconds: 0.5), sourceID: "6", subjectID: 42, owner: "", learn: true)
        let sources = (0..<7).map { SearchStub(mediaSourceId: String($0), probe: probe) }
        let fetcher = MediaFetcher(sources: sources)
        var finished = false
        for await snapshot in await fetcher.fetchStream(query: query, discovery: cache, remembered: "0", concurrency: 2) {
            finished = snapshot.hasCompleted
        }
        let order = await probe.order
        let peak = await probe.peak
        XCTAssertTrue(finished)
        XCTAssertEqual(order.count, 7)
        XCTAssertEqual(order.first, "6")
        XCTAssertEqual(order.last, "0")
        XCTAssertLessThanOrEqual(peak, 2)
    }

    func testActualPlaybackOutranksSearchHitsAndRecoversAfterEarlierFailures() {
        let now = Date()
        var searchable = SourcePerformance(), playing = SourcePerformance()
        for i in 0..<9 { searchable.record(.search(seconds: 2.1, matched: i < 8), now: now) }
        for _ in 0..<2 { searchable.record(.failed, now: now) }
        for _ in 0..<7 { playing.record(.search(seconds: 1.56, matched: true), now: now) }
        for _ in 0..<11 { playing.record(.failed, now: now) }
        XCTAssertGreaterThan(playing.cost(at: now), searchable.cost(at: now))
        playing.record(.ready(seconds: 3.4), now: now)
        XCTAssertLessThan(playing.cost(at: now), searchable.cost(at: now))
        let matches = [item("search"), item("playing")].map { MediaMatch(media: $0) }
        let performance = ["search": searchable, "playing": playing]
        let best = MediaSelectorAlgorithm.filterAndSort(matches: matches, request: query,
            preferences: .init(), performance: performance)
        XCTAssertEqual(best.first?.media.mediaSourceId, "playing")
        let pinned = MediaSelectorAlgorithm.filterAndSort(matches: matches, request: query,
            preferences: .init(preferredSourceID: "search"), performance: performance)
        XCTAssertEqual(pinned.first?.media.mediaSourceId, "search")
        playing.record(.verification, now: now)
        XCTAssertGreaterThan(playing.cost(at: now), searchable.cost(at: now))
    }

    func testDeadlineSelectsExactBeforeSlowSourceFinishes() async {
        let probe = Probe()
        let quick = MediaMatch(media: item("A"))
        let fetcher = MediaFetcher(sources: [SearchStub(mediaSourceId: "A", probe: probe, result: [quick]),
                                             SearchStub(mediaSourceId: "B", probe: probe, delay: 3500)])
        let start = Date()
        var early: MediaMatch?
        for await snapshot in await fetcher.fetchStream(query: query) {
            if snapshot.hasCompleted { break }
            early = MediaSelectorAlgorithm.selectAutomatically(
                rankedMatches: snapshot.cumulativeMatches, rememberedWebSourceID: nil,
                elapsedSeconds: Date().timeIntervalSince(start), fetchCompleted: false)
            if early != nil { break }
        }
        XCTAssertEqual(early, quick)
        XCTAssertLessThan(Date().timeIntervalSince(start), 2.5)
        XCTAssertNil(MediaSelectorAlgorithm.selectAutomatically(rankedMatches: [quick], rememberedWebSourceID: nil,
            elapsedSeconds: 1, fetchCompleted: false, fastStart: false))
    }

    func testVerificationCoalescesAndSkipsSameSite() throws {
        var fallback = VerificationFallback()
        let first = item("A")
        let challenge = try XCTUnwrap(URL(string: "https://verify.test/"))
        fallback.deferChallenge(first, url: challenge)
        XCTAssertFalse(fallback.allows(item("A", host: "elsewhere.test")))
        XCTAssertFalse(fallback.allows(item("B")))
        XCTAssertFalse(fallback.allows(item("B", host: "verify.test")))
        XCTAssertTrue(fallback.allows(item("C", host: "c.test")))
        fallback.deferChallenge(item("C", host: "c.test"), url: challenge)
        XCTAssertEqual(fallback.takePrompt()?.media, first)
        XCTAssertNil(fallback.takePrompt())
    }

    func testRateLimitAndCooldown() {
        XCTAssertEqual(MediaRateLimit.delay("120"), 120)
        XCTAssertEqual(MediaRateLimit.delay(nil), 30)
        XCTAssertEqual(MediaRateLimit.delay("Thu, 01 Jan 1970 00:01:00 GMT", now: Date(timeIntervalSince1970: 0)), 60)
        var score = SourcePerformance()
        let now = Date()
        score.record(.verification, now: now)
        XCTAssertTrue(score.cooling(at: now))
        XCTAssertFalse(score.cooling(at: now.addingTimeInterval(301)))
        score.record(.ready(seconds: 0.45), now: now)
        XCTAssertFalse(score.cooling(at: now))
        XCTAssertEqual(score.ready, 1)
    }

    func testOlderPreferencesKeepDefaultsAndRoundTrip() throws {
        var options = try JSONDecoder().decode(MediaSelectorSettings.self, from: Data(#"{"preferredResolution":"720P"}"#.utf8))
        XCTAssertTrue(options.automaticSourceChecks && options.deduplicateSources)
        XCTAssertTrue(options.fastStart && options.learnSourceQuality && options.cacheEpisodeLists)
        XCTAssertTrue(options.preloadOnWiFi && options.parallelResolution && options.deferVerification)
        XCTAssertEqual(options.preferredResolution, "720P")
        XCTAssertEqual(options.searchConcurrency, 5)
        options.fastStart = false
        options.searchConcurrency = 2
        let decoded = try JSONDecoder().decode(MediaSelectorSettings.self, from: JSONEncoder().encode(options))
        XCTAssertEqual(options, decoded)
    }

    func testCachedCatalogReturnsWithoutSearchAndCanBeCleared() async {
        let cache = MediaDiscovery()
        let exact = MediaMatch(media: item("A"))
        await cache.store([exact], source: selector(), query: query, owner: "alice")
        let fetcher = MediaFetcher(sources: [selector()])
        var updates: [MediaFetchSessionSnapshot] = []
        for await snapshot in await fetcher.fetchStream(query: query, discovery: cache, owner: "alice") {
            updates.append(snapshot)
        }
        XCTAssertEqual(updates.count, 1)
        XCTAssertEqual(updates.first?.cacheHits, 1)
        XCTAssertEqual(updates.first?.cumulativeMatches, [exact])
        XCTAssertTrue(updates.first?.hasCompleted == true)
        await cache.clear()
        let result = await cache.lookup(source: selector(), query: query, owner: "alice")
        XCTAssertNil(result)
    }

    func testSourceHistoryOnlyBreaksRankingTies() {
        let now = Date()
        var reliable = SourcePerformance()
        reliable.record(.ready(seconds: 0.4), now: now)
        let a = MediaMatch(media: item("A"))
        let b = MediaMatch(media: item("B"))
        let history = ["B": reliable]
        let ranked = MediaSelectorAlgorithm.filterAndSort(matches: [a,b], request: query,
                                                          preferences: .init(), performance: history)
        XCTAssertEqual(ranked, [b,a])
        let preferred = MediaSelectorAlgorithm.filterAndSort(matches: [a,b], request: query,
            preferences: .init(preferredSourceID: "A"), performance: history)
        XCTAssertEqual(preferred, [a,b])
        let fuzzy = MediaMatch(media: item("B"), kind: .fuzzy)
        XCTAssertEqual(MediaSelectorAlgorithm.filterAndSort(matches: [fuzzy,a], request: query,
            preferences: .init(), performance: history).first, a)
    }

    func testConcurrentSearchCapAndCancellation() async throws {
        let probe = Probe()
        let sources = (0..<10).map { SearchStub(mediaSourceId: String($0), probe: probe, delay: 3000) }
        let fetcher = MediaFetcher(sources: sources)
        let query = query
        let consumer = Task {
            for await _ in await fetcher.fetchStream(query: query, concurrency: 5) {}
        }
        for _ in 0..<50 {
            if await probe.active == 3 { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let peak = await probe.peak
        XCTAssertEqual(peak, 3)
        consumer.cancel()
        await consumer.value
        for _ in 0..<50 {
            if await probe.active == 0 { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let active = await probe.active
        let started = await probe.order
        XCTAssertEqual(active, 0)
        XCTAssertEqual(started.count, 3)
    }

    func testRetryAfterAppliesToSameHostOnly() async throws {
        let limits = MediaRequestLimits()
        do {
            try await limits.reject("https://site.test/search", retryAfter: "120")
        } catch let error as MediaRateLimit {
            XCTAssertEqual(error.seconds, 120)
        }
        do {
            try await limits.check("https://site.test/episodes")
            XCTFail("Requests for this host should wait")
        } catch let error as MediaRateLimit {
            XCTAssertTrue((119...120).contains(error.seconds))
        }
        try await limits.check("https://other.test/search")
    }

    func testServerBackoffSurvivesShorterRetryAndIsNotAPlaybackFailure() async throws {
        let now = Date()
        let limits = MediaRequestLimits()
        let first = MediaRateLimit(seconds: 45, now: now)
        XCTAssertEqual(first.retryAt, now.addingTimeInterval(45))
        XCTAssertEqual(MediaRateLimit.delay("0"), 1)
        XCTAssertEqual(MediaRateLimit(seconds: Int.max).seconds, Int(Int32.max))
        XCTAssertEqual(MediaRateLimit.matching(first)?.seconds, 45)
        XCTAssertEqual(MediaRateLimit.matching(AniHTTPError.httpError(statusCode: 429, errorCode: nil, bodyPreview: ""))?.seconds, 30)
        XCTAssertNil(MediaRateLimit.matching(URLError(.timedOut)))
        await limits.record(first, for: "https://test.invalid/stream")
        await limits.record(.init(seconds: 5), for: "https://TEST.invalid/page")
        do {
            try await limits.check("https://test.invalid/episode")
            XCTFail("Server backoff ignored")
        } catch let limit as MediaRateLimit {
            XCTAssertGreaterThan(limit.seconds, 40)
        }
        try await limits.check("https://other.invalid/episode")
    }

    func testRedirectedPlaylistBackoffIncludesTheFinalHostAndExpires() async throws {
        let id = UUID().uuidString
        let url = try XCTUnwrap(URL(string: "https://origin-\(id).invalid/one.m3u8"))
        let cdn = try XCTUnwrap(URL(string: "https://media-\(id).invalid/two.m3u8"))
        let other = try XCTUnwrap(URL(string: "https://third-\(id).invalid/other.m3u8"))
        let expired = MediaRateLimit(seconds: 10, now: Date().addingTimeInterval(-11))
        await expired.record(for: url, redirectedTo: cdn)
        try await MediaRateLimit.check(url)
        try await MediaRateLimit.check(cdn)
        await MediaRateLimit(retryAfter: "2245").record(for: url, redirectedTo: cdn)
        for address in [url, cdn] {
            do {
                try await MediaRateLimit.check(address)
                XCTFail("A rate-limited host should not be requested")
            } catch let error as MediaRateLimit {
                XCTAssertTrue((2240...2245).contains(error.seconds))
            }
        }
        try await MediaRateLimit.check(other)
    }

    func testWarmupUsesCachedCatalogAndPreservesLocalPriority() async {
        let cache = MediaDiscovery()
        let result = MediaMatch(media: item("A"))
        await cache.store([result], source: selector(), query: query, owner: "alice")
        await cache.preloadIfMissing(source: selector(), query: query, owner: "alice")
        let saved = await cache.lookup(source: selector(), query: query, owner: "alice")
        XCTAssertEqual(saved, [result])
        let local = MediaMatch(media: AniMediaItem(mediaId: "file", mediaSourceId: "local", originalTitle: "Example",
            download: .localFile(path: "local.mp4"), episodeRange: .single("2"),
            properties: MediaProperties(subjectName: "Example", episodeName: "2"), kind: .localCache))
        let choice = MediaSelectorAlgorithm.selectAutomatically(rankedMatches: [result, local],
            rememberedWebSourceID: "A", elapsedSeconds: 0, fetchCompleted: false, hasCachedCatalog: true)
        XCTAssertEqual(choice, local)
        let cached = MediaSelectorAlgorithm.selectAutomatically(rankedMatches: [result],
            rememberedWebSourceID: nil, elapsedSeconds: 0, fetchCompleted: false, hasCachedCatalog: true)
        XCTAssertEqual(cached, result)
    }

    func testSeparateBreakersAndTimedRecovery() {
        let now = Date()
        var state = SourcePerformance()
        for _ in 0..<2 { state.record(.searchFailed, now: now) }
        XCTAssertEqual(state.retrySeconds(at: now), 0)
        state.record(.searchFailed, now: now)
        XCTAssertEqual(state.retrySeconds(at: now), 900)
        XCTAssertFalse(state.due(at: now))
        XCTAssertTrue(state.due(at: now.addingTimeInterval(901)))
        XCTAssertEqual(state.retrySeconds(at: now.addingTimeInterval(901)), 0)
        state.record(.search(seconds: 1, matched: true), now: now)
        XCTAssertEqual(state.retrySeconds(at: now), 0)
        for _ in 0..<3 {
            state.record(.failed, now: now)
            state.record(.search(seconds: 1, matched: true), now: now)
        }
        XCTAssertEqual(state.retrySeconds(at: now), 900)
        state.record(.ready(seconds: 1), now: now)
        XCTAssertEqual(state.retrySeconds(at: now), 0)
    }

    func testSlowAndChallengedSourcesCostMore() {
        let now = Date()
        var quick = SourcePerformance()
        var slow = SourcePerformance()
        for _ in 0..<3 {
            quick.record(.search(seconds: 1, matched: true), now: now)
            slow.record(.search(seconds: 8, matched: true), now: now)
        }
        XCTAssertLessThan(quick.cost(at: now), slow.cost(at: now))
        quick.record(.verification, now: now)
        XCTAssertEqual(quick.prompts, 0)
        XCTAssertGreaterThan(quick.cost(at: now), slow.cost(at: now))
        quick.record(.prompt, now: now)
        XCTAssertEqual(quick.prompts, 1)
        XCTAssertEqual(quick.ready, 0)
    }

    func testDuplicateRuleRequiresIdenticalHeadersAndParser() {
        func copy(_ id: String, _ cfg: SelectorMediaSourceConfig) -> SelectorMediaSource {
            SelectorMediaSource(mediaSourceId: id, displayName: "same", config: cfg, httpClient: AniHTTPClient())
        }
        let a = selector()
        var b = a.config
        b.tier = 4
        var c = b
        c.customHeaders["Referer"] = "https://other.test"
        var d = b
        d.subjectItemSelector = "div"
        let kept = OnlineSourcePlan.representatives([a, copy("B", b), copy("C", c), copy("D", d)])
        XCTAssertEqual(kept.map(\.mediaSourceId), ["A", "C", "D"])
    }

    func testSuspendedSearchSkipsNetworkAndSurvivesRestart() async {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let cache = MediaDiscovery(historyURL: url)
        await cache.recordSearchError(CancellationError(), sourceID: "A")
        await cache.recordSearchError(URLError(.notConnectedToInternet), sourceID: "A")
        await cache.recordSearchError(MediaRateLimit(seconds: 10), sourceID: "A")
        for _ in 0..<3 { await cache.recordSearchError(URLError(.timedOut), sourceID: "A") }
        await cache.flush()
        let restored = MediaDiscovery(historyURL: url)
        let stats = await restored.statistics()
        XCTAssertEqual(stats["A"]?.searchErrors, 3)
        let fetcher = MediaFetcher(sources: [selector()])
        var last: MediaFetchSessionSnapshot?
        for await value in await fetcher.fetchStream(query: query, discovery: restored) { last = value }
        guard case .suspended(let wait) = last?.statesBySourceID["A"] else { return XCTFail("not suspended") }
        XCTAssertGreaterThan(wait, 0)
        XCTAssertEqual(last?.hasCompleted, true)
        await restored.clear()
        let empty = await MediaDiscovery(historyURL: url).statistics()
        XCTAssertTrue(empty.isEmpty)
    }

    func testEmptyCatalogDoesNotTripBreaker() {
        let now = Date()
        var state = SourcePerformance()
        for _ in 0..<4 { state.record(.search(seconds: 1, matched: false), now: now) }
        XCTAssertEqual(state.hits, 0)
        XCTAssertEqual(state.searchErrors, 0)
        XCTAssertEqual(state.retrySeconds(at: now), 0)
        XCTAssertFalse(state.due(at: now))
        XCTAssertTrue(state.due(at: now.addingTimeInterval(21601)))
    }


    func testTranslatedTitlesWithYearAndSeasonConflicts() {
        func kinds(_ name: String, _ title: String) -> [MatchKind] {
            let entry = BrowsableSubject(id: "1", mediaSourceId: "A", name: name, url: "https://a.test")
            return MediaTitleMatcher.rankSubjects([entry], against: [title]).map(\.kind)
        }
        XCTAssertEqual(kinds("孤独摇滚！ ぼっち・ざ・ろっく！ (2022)", "孤独摇滚"), [.exact])
        XCTAssertEqual(kinds("葬送的芙莉莲 葬送のフリーレン (2023)", "葬送的芙莉莲"), [.exact])
        XCTAssertEqual(kinds("紫罗兰永恒花园 ヴァイオレット・エヴァーガーデン (2018)", "紫罗兰永恒花园"), [.exact])
        XCTAssertEqual(kinds("葬送的芙莉莲 第2期", "葬送的芙莉莲"), [])
        XCTAssertEqual(kinds("葬送的芙莉莲 第2期", "葬送的芙莉莲 第二季"), [.exact])
        XCTAssertEqual(kinds("葬送的芙莉莲 Season 2 (2026)", "葬送的芙莉莲"), [])
        XCTAssertEqual(kinds("孤独摇滚！ 剧场版", "孤独摇滚"), [])
    }

    func testPreferredSiblingAndChallengeIsolation() {
        let a = item("A")
        let b = item("B", host: "b.test")
        let alt = AniMediaItem(mediaId: "alt", mediaSourceId: "A", originalTitle: "Example",
                               download: .webVideo(url: "https://a.test/alternative"),
                               episodeRange: .single("2"), properties: MediaProperties(subjectName: "Example",
                               episodeName: "2", alliance: "alt"))
        var verification = VerificationFallback()
        let matches = [MediaMatch(media: a), MediaMatch(media: b), MediaMatch(media: alt)]
        XCTAssertEqual(PlaybackRoutes.next(after: a, matches: matches, tried: [],
                                           verification: verification, exactOnly: true), alt)
        verification.deferChallenge(a, url: URL(string: "https://a.test/verify")!)
        XCTAssertEqual(PlaybackRoutes.next(after: a, matches: matches, tried: [],
                                           verification: verification, exactOnly: true), b)
        XCTAssertNil(PlaybackRoutes.next(after: a, matches: matches, tried: [b.mediaId],
                                          verification: verification, exactOnly: true))
    }

    func testRaceAcceptsFirstConfirmedStreamAndCancelsSlowAttempt() async throws {
        let a = item("A")
        let b = item("B", host: "b.test")
        let probe = Probe()
        let attempts = try await PlaybackRoutes.race(a, delay: .milliseconds(5), alternative: { b }) { media in
            do {
                try await probe.run(id: media.mediaSourceId, delay: media == a ? 3000 : 20)
                return .init(media: media, result: .success(.init(streamURL: URL(string: "https://b.test/a.mp4")!)),
                             timings: StreamTimings())
            } catch { return .init(media: media, result: .failure(error), timings: StreamTimings()) }
        }
        let peak = await probe.peak
        let active = await probe.active
        XCTAssertEqual(peak, 2)
        XCTAssertEqual(active, 0)
        XCTAssertEqual(attempts.map(\.media), [b])
    }

    func testRaceWaitsForPrimaryWhenSecondaryFails() async throws {
        let a = item("A")
        let b = item("B", host: "b.test")
        let attempts = try await PlaybackRoutes.race(a, delay: .milliseconds(1), alternative: { b }) { media in
            if media == b { return .init(media: b, result: .failure(URLError(.badServerResponse)), timings: StreamTimings()) }
            try? await Task.sleep(for: .milliseconds(60))
            return .init(media: media, result: .success(.init(streamURL: URL(string: "https://a.test/a.mp4")!)),
                         timings: StreamTimings())
        }
        XCTAssertEqual(attempts.map(\.media), [b, a])
    }

    func testNestedMediaLocation() {
        let matcher = WebVideoURLMatcher(pattern: #"play\?url=(?<v>[^&]+)"#)
        XCTAssertEqual(matcher.extractURL(from: "https://a.test/play?url=https%3A%2F%2Fb.test%2Fa.m3u8%3Fv%3D2"),
                       "https://b.test/a.m3u8?v=2")
    }

    func testMatcherKeepsSignedPathsAndRejectsWrapperPages() {
        let matcher = WebVideoURLMatcher()
        XCTAssertFalse(matcher.matches("https://example.test/watch?url=https://cdn.test/1.m3u8"))
        XCTAssertTrue(matcher.matches("https://cdn.test/v.M3U8?token=1#variant"))
        let captured = WebVideoURLMatcher(pattern: #"video=(?<v>https://.+)"#)
        XCTAssertEqual(captured.extractURL(from: "https://example.test/play?video=https://cdn.test/v.mp4?q=a%2Fb"),
                       "https://cdn.test/v.mp4?q=a%2Fb")
    }

    func testStreamPrefixValidation() {
        XCTAssertFalse(WebVideoURLMatcher.accepts(prefix: [], playlist: false))
        XCTAssertFalse(WebVideoURLMatcher.accepts(prefix: [0], playlist: false))
        XCTAssertFalse(WebVideoURLMatcher.accepts(prefix: Array("暂不支持该地区访问".utf8), playlist: false))
        XCTAssertFalse(WebVideoURLMatcher.accepts(prefix: Array("Access denied".utf8), playlist: false))
        XCTAssertFalse(WebVideoURLMatcher.accepts(prefix: Array("   <html>".utf8), playlist: false))
        XCTAssertFalse(WebVideoURLMatcher.accepts(prefix: Array("{\"error\":403}".utf8), playlist: false))
        XCTAssertTrue(WebVideoURLMatcher.accepts(prefix: [0,0,0,32,102,116,121,112], playlist: false))
        XCTAssertTrue(WebVideoURLMatcher.accepts(prefix: Array("\u{FEFF}#EXTM3U\n".utf8), playlist: true))
        XCTAssertFalse(WebVideoURLMatcher.accepts(prefix: Array("login".utf8), playlist: true))
    }

    func testCancelledRaceCannotCommitAnAttempt() async {
        let a = item("A")
        let b = item("B")
        let task = Task {
            try await PlaybackRoutes.race(a, delay: .milliseconds(10), alternative: { b }) { media in
                try? await Task.sleep(for: .seconds(2))
                return .init(media: media, result: .failure(URLError(.cancelled)), timings: StreamTimings())
            }
        }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("cancelled resolution returned a candidate")
        } catch { XCTAssertTrue(error is CancellationError) }
    }
}
