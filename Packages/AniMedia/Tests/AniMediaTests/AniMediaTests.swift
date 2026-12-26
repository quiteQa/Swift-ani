import AniCore
import Foundation
import XCTest
@testable import AniMedia

private struct StubMediaSource: MediaSource {
    let mediaSourceId: String
    let displayName: String
    let kind: MediaSourceKind
    let matches: [MediaMatch]

    func fetch(query: MediaFetchRequest) async throws -> [MediaMatch] { matches }
}

final class AniMediaTests: XCTestCase {
    func testSwiftSoupParsesHTMLTitle() throws {
        let title = try AniHTMLParser.parseTitle(html: "<html><head><title>Animeko</title></head></html>")
        XCTAssertEqual(title, "Animeko")
    }

    func testEpisodeRangeMatchingAndSplitSeasonOffset() {
        XCTAssertTrue(EpisodeRange.parse(fromEpisodeName: "第03话").matches(episodeSort: "3"))
        XCTAssertTrue(EpisodeRange.parse(fromEpisodeName: "01-12").matches(episodeSort: "6"))
        XCTAssertFalse(EpisodeRange.parse(fromEpisodeName: "01-12").matches(episodeSort: "13"))
        // Split-season episode 15 maps to in-season episode 3 when offset is 12.
        XCTAssertTrue(EpisodeRange.single("3").matches(episodeSort: "15", splitSeasonOffset: 12))
    }

    func testSevenLevelSelectorRankingAndAutoSelection() {
        let onlineTier2 = AniMediaItem(
            mediaId: "m1",
            mediaSourceId: "web-b",
            originalTitle: "ep1",
            download: .httpStreaming(url: "https://example.com/1.m3u8"),
            episodeRange: .single("1"),
            properties: MediaProperties(subjectName: "S", episodeName: "1"),
            location: .online,
            kind: .web,
            tier: 2
        )
        let onlineTier0 = AniMediaItem(
            mediaId: "m2",
            mediaSourceId: "web-a",
            originalTitle: "ep1",
            download: .httpStreaming(url: "https://example.com/2.m3u8"),
            episodeRange: .single("1"),
            properties: MediaProperties(subjectName: "S", episodeName: "1", resolution: "1080P"),
            location: .online,
            kind: .web,
            tier: 0
        )
        let localCache = AniMediaItem(
            mediaId: "m3",
            mediaSourceId: "local-cache",
            originalTitle: "ep1",
            download: .localFile(path: "/tmp/1.mp4"),
            episodeRange: .single("1"),
            properties: MediaProperties(subjectName: "S", episodeName: "1"),
            location: .local,
            kind: .localCache,
            tier: 2
        )

        let req = MediaFetchRequest(subjectId: 1, subjectNames: ["S"], episodeSort: "1")
        let ranked = MediaSelectorAlgorithm.filterAndSort(
            matches: [MediaMatch(media: onlineTier2), MediaMatch(media: onlineTier0), MediaMatch(media: localCache)],
            request: req,
            preferences: MediaSelectionPreferences()
        )
        XCTAssertEqual(ranked.map(\.media.mediaId), ["m3", "m2", "m1"])

        let earlyWeb = MediaSelectorAlgorithm.selectAutomatically(
            rankedMatches: [MediaMatch(media: onlineTier2), MediaMatch(media: onlineTier0)],
            rememberedWebSourceID: nil,
            elapsedSeconds: 2,
            fetchCompleted: false
        )
        XCTAssertEqual(earlyWeb?.media.mediaId, "m2")
    }

    func testSelectorMediaSourceParsesSearchAndSubjectHTML() throws {
        let config = SelectorMediaSourceConfig(
            searchURLTemplate: "https://site.test/s?q={keyword}",
            baseURL: "https://site.test",
            subjectItemSelector: ".card a",
            channelNameSelector: ".tab",
            episodeListSelector: ".playlist",
            episodeItemSelector: "a",
            channelTiers: ["HD": 0]
        )
        let source = SelectorMediaSource(
            mediaSourceId: "sel-1",
            displayName: "Site",
            config: config,
            httpClient: AniHTTPClient()
        )

        let searchHTML = """
        <div class="card"><a href="/anime/42">Frieren</a></div>
        """
        let subjects = try source.parseSearchHTML(searchHTML)
        XCTAssertEqual(subjects.count, 1)
        XCTAssertEqual(subjects[0].url, "https://site.test/anime/42")

        let detailHTML = """
        <div class="tab">HD</div>
        <div class="playlist"><a href="/play/42/1">第01集</a><a href="https://cdn.test/ep2.m3u8">第02集</a></div>
        """
        let items = try source.parseSubjectHTML(detailHTML, subjectName: "Frieren")
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0].tier, 0)
        XCTAssertEqual(items[0].properties.alliance, "HD")
        if case .httpStreaming(let url, _) = items[1].download {
            XCTAssertEqual(url, "https://cdn.test/ep2.m3u8")
        } else {
            XCTFail("Expected direct httpStreaming for m3u8 link")
        }
    }

    func testJSONPathEvaluatorExtractsNestedArrays() throws {
        let jsonText = """
        {"data":{"list":[{"id":1,"name":"Ep1","play":{"url":"https://a.test/1.m3u8"}},{"id":2,"name":"Ep2","play":{"url":"https://a.test/2.m3u8"}}]}}
        """
        let obj = try JSONSerialization.jsonObject(with: Data(jsonText.utf8))
        let urls = JSONPathEvaluator.evaluate(path: "$.data.list[*].play.url", in: obj) as? [String]
        XCTAssertEqual(urls, ["https://a.test/1.m3u8", "https://a.test/2.m3u8"])
        XCTAssertEqual(JSONPathEvaluator.evaluateString(path: "$.data.list[1].name", in: obj), "Ep2")
    }

    func testHLSManifestFilterRemovesShortDiscontinuityAdBlock() {
        let manifest = """
        #EXTM3U
        #EXT-X-VERSION:3
        #EXT-X-TARGETDURATION:10
        #EXTINF:600.0,
        part1.ts
        #EXT-X-DISCONTINUITY
        #EXTINF:15.0,
        ad1.ts
        #EXTINF:15.0,
        ad2.ts
        #EXT-X-DISCONTINUITY
        #EXTINF:600.0,
        part2.ts
        #EXT-X-ENDLIST
        """
        let base = URL(string: "https://cdn.example/video/index.m3u8")!
        let (rewritten, removed) = HLSManifestFilter.filterPlaylist(manifest: manifest, baseURL: base, filterAds: true)
        XCTAssertEqual(removed, 2)
        XCTAssertFalse(rewritten.contains("ad1.ts"))
        XCTAssertTrue(rewritten.contains("https://cdn.example/video/part1.ts"))
        XCTAssertTrue(rewritten.contains("https://cdn.example/video/part2.ts"))
    }

    func testMediaFetcherFiltersOutBTByDefault() async {
        let web = StubMediaSource(mediaSourceId: "web", displayName: "Web", kind: .web, matches: [])
        let bt = StubMediaSource(mediaSourceId: "bt", displayName: "BT", kind: .bitTorrent, matches: [])
        let fetcher = MediaFetcher(sources: [web, bt], enableBitTorrentSources: false)
        let active = await fetcher.activeSources()
        XCTAssertEqual(active.map(\.mediaSourceId), ["web"])
    }
}
