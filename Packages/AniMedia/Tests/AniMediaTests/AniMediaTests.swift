import AniCore
import AniData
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
        let analysis = HLSManifestFilter.analyzePlaylist(manifest: manifest, baseURL: base, filterAds: true)
        XCTAssertEqual(analysis.removedSegments, removed)
        XCTAssertEqual(analysis.rewrittenManifest, rewritten)
        XCTAssertEqual(analysis.suspectedAdGroups.map(\.startSeconds), [600])
        XCTAssertEqual(analysis.suspectedAdGroups.map(\.durationSeconds), [30])
        XCTAssertEqual(analysis.suspectedAdGroups.map(\.segmentCount), [2])
        XCTAssertFalse(rewritten.contains("ad1.ts"))
        XCTAssertTrue(rewritten.contains("https://cdn.example/video/part1.ts"))
        XCTAssertTrue(rewritten.contains("https://cdn.example/video/part2.ts"))
    }

    func testHLSFilterPreservesPlaylistsThatNeedSegmentStateOrRefresh() {
        let base = URL(string: "https://cdn.example/video/index.m3u8")!
        for tag in ["#EXT-X-MAP:URI=\"init.mp4\"", "#EXT-X-BYTERANGE:700@0",
                    "#EXT-X-KEY:METHOD=AES-128,URI=\"key.bin\"", "#EXT-X-PART:DURATION=1,URI=\"part.m4s\"", ""] {
            let manifest = """
            #EXTM3U
            #EXT-X-TARGETDURATION:60
            #EXTINF:60,
            part1.ts
            #EXT-X-DISCONTINUITY
            #EXTINF:5,
            ad.ts
            #EXT-X-DISCONTINUITY
            \(tag)
            #EXTINF:60,
            part2.ts
            \(tag.isEmpty ? "" : "#EXT-X-ENDLIST")
            """
            let result = HLSManifestFilter.filterPlaylist(manifest: manifest, baseURL: base, filterAds: true)
            XCTAssertEqual(result.removedSegments, 0)
            XCTAssertEqual(result.rewrittenManifest, manifest)
        }
    }

    func testHLSFilterPreservesTheEndingAndRejectsMalformedLists() {
        let base = URL(string: "https://cdn.test/v/index.m3u8")!
        let playlist = """
        #EXTM3U
        #EXTINF:490,
        first.ts
        #EXT-X-DISCONTINUITY
        #EXTINF:12,
        insert.ts
        #EXT-X-DISCONTINUITY
        #EXTINF:490,
        main.ts
        #EXT-X-DISCONTINUITY
        #EXTINF:30,
        ending.ts
        #EXT-X-ENDLIST
        """
        let filtered = HLSManifestFilter.filterPlaylist(manifest: playlist, baseURL: base, filterAds: true)
        XCTAssertEqual(filtered.removedSegments, 1)
        XCTAssertTrue(filtered.rewrittenManifest.contains("https://cdn.test/v/ending.ts"))
        for replacement in ["file:///other.ts", "#EXTINF:6,\nx.ts", "", "main.ts\nextra.ts"] {
            let malformed = playlist.replacingOccurrences(of: "main.ts", with: replacement)
            let result = HLSManifestFilter.filterPlaylist(manifest: malformed, baseURL: base, filterAds: true)
            XCTAssertEqual(result.rewrittenManifest, malformed)
            XCTAssertEqual(result.removedSegments, 0)
        }
    }

    func testMediaFetcherFiltersOutBTByDefault() async {
        let web = StubMediaSource(mediaSourceId: "web", displayName: "Web", kind: .web, matches: [])
        let bt = StubMediaSource(mediaSourceId: "bt", displayName: "BT", kind: .bitTorrent, matches: [])
        let fetcher = MediaFetcher(sources: [web, bt], enableBitTorrentSources: false)
        let active = await fetcher.activeSources()
        XCTAssertEqual(active.map(\.mediaSourceId), ["web"])
    }

    func testSubscriptionPayloadParserHandlesV2AndFiltersUnsupportedPlayers() throws {
        let json = """
        {
          "name": "Test Sub",
          "description": "Online sources",
          "mediaSources": [
            {
              "id": "src-indexed",
              "factoryId": "web-selector",
              "tags": ["hls-ads"],
              "arguments": {
                "name": "IndexedSite",
                "tier": "TIER_1",
                "searchConfig": {
                  "searchUrl": "https://idx.test/s/{keyword}",
                  "subjectFormatId": "indexed",
                  "selectorSubjectFormatIndexed": {
                    "selectNames": ".title",
                    "selectLinks": ".link"
                  },
                  "channelFormatId": "no-channel",
                  "selectorChannelFormatNoChannel": {
                    "selectEpisodes": ".ep a"
                  }
                }
              }
            },
            {
              "id": "src-exo-only",
              "factoryId": "web-selector",
              "arguments": {
                "name": "ExoOnly",
                "searchConfig": {
                  "searchUrl": "https://exo.test/s/{keyword}",
                  "onlySupportsPlayers": ["exo"]
                }
              }
            },
            {
              "id": "src-mpv-supported",
              "factoryId": "web-selector",
              "arguments": {
                "name": "MpvSite",
                "searchConfig": {
                  "searchUrl": "https://mpv.test/s/{keyword}",
                  "onlySupportsPlayers": ["mpv"]
                }
              }
            },
            {
              "id": "src-json",
              "factoryId": "json-api",
              "arguments": {
                "name": "JsonSite",
                "tier": 0,
                "searchConfig": {
                  "baseUrl": "https://api.test",
                  "search": { "request": { "url": "/search?q={keyword}" }, "selectSubjects": "$.items[*]" },
                  "subject": { "request": { "url": "/anime/{id}" }, "selectEpisodes": "$.eps[*]" }
                }
              }
            }
          ]
        }
        """
        let parsed = try SubscriptionPayloadParser.parse(data: Data(json.utf8), subscriptionId: "sub-1")
        XCTAssertEqual(parsed.name, "Test Sub")
        XCTAssertEqual(parsed.instances.count, 3)
        XCTAssertEqual(parsed.instances[0].displayName, "IndexedSite")
        XCTAssertEqual(parsed.instances[0].tags, ["hls-ads"])
        if case .selector(let cfg) = parsed.instances[0].payload {
            XCTAssertEqual(cfg.subjectFormat, "indexed")
            XCTAssertEqual(cfg.channelFormat, "no-channel")
            XCTAssertEqual(cfg.tier, 1)
        } else {
            XCTFail("Expected selector payload")
        }
        XCTAssertEqual(parsed.instances[1].displayName, "MpvSite")
        if case .jsonAPI(let jcfg) = parsed.instances[2].payload {
            XCTAssertEqual(jcfg.searchURLTemplate, "https://api.test/search?q={keyword}")
            XCTAssertEqual(jcfg.tier, 0)
        } else {
            XCTFail("Expected jsonAPI payload")
        }
    }

    func testWebCaptchaDetectorAndOnnxRecognizer() async throws {
        XCTAssertEqual(
            WebCaptchaDetector.detect(
                pageURL: "https://site.test/search",
                html: "<form><input name=\"verify\" placeholder=\"请输入验证码\"><img class=\"ds-verify-img\" src=\"/index.php/verify/index.html\"></form>"
            ),
            .image
        )
        XCTAssertEqual(
            WebCaptchaDetector.detect(
                pageURL: "https://site.test/search",
                html: "<div class=\"cf-turnstile\"></div>"
            ),
            .cloudflareTurnstile
        )
        let dummyPixels = [Float](repeating: 0.5, count: 96 * 32)
        let prediction = try await OnnxImageCaptchaRecognizer.shared.recognize(preprocessedPixels: dummyPixels)
        XCTAssertEqual(prediction?.count, 4)
        XCTAssertTrue(prediction?.allSatisfy(\.isNumber) == true)
    }

    func testMediaSourceManagerPersistsCustomSourcesAndToggle() async throws {
        let tempFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("ani-media-mgr-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempFile) }

        let store = FileJSONStore(fileURL: tempFile, defaultValue: MediaSourceStorageSnapshot())
        let manager = MediaSourceManager(store: store, httpClient: AniHTTPClient())

        let custom = MediaSourceInstanceRecord(
            instanceId: "custom-1",
            factoryId: "web-selector",
            displayName: "My Source",
            enabled: true,
            payload: .selector(SelectorMediaSourceConfig(
                searchURLTemplate: "https://my.test/s?q={keyword}",
                baseURL: "https://my.test",
                subjectItemSelector: "a",
                episodeListSelector: ".episodes"
            ))
        )
        try await manager.upsertCustomSource(custom)
        var active = await manager.activeMediaSources()
        XCTAssertEqual(active.map(\.mediaSourceId), ["custom-1"])

        try await manager.setSourceEnabled(instanceId: "custom-1", enabled: false)
        active = await manager.activeMediaSources()
        XCTAssertTrue(active.isEmpty)
    }

    func testRssMediaSourceParsesMikanXMLAndMetadata() {
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <rss version="2.0">
          <channel>
            <title>Mikan</title>
            <item>
              <guid>ep-01</guid>
              <title>[ANi] FX战士久留美 - 01 [1080P][Baha][WEB-DL][AAC AVC][CHT]</title>
              <enclosure type="application/x-bittorrent" length="412000000" url="https://mikanani.me/Download/2026/ep01.torrent"/>
            </item>
            <item>
              <guid>ep-02</guid>
              <title>【喵萌奶茶屋】FX战士久留美 第02话 1080P 简日双语</title>
              <link>magnet:?xt=urn:btih:0123456789ABCDEF0123456789ABCDEF01234567</link>
            </item>
          </channel>
        </rss>
        """
        let source = RssMediaSource(
            mediaSourceId: "rss-mikan",
            displayName: "Mikan",
            config: RssMediaSourceConfig(searchURLTemplate: "https://mikanani.me/RSS/Search?searchstr={keyword}"),
            httpClient: AniHTTPClient()
        )
        let items = source.parseRSSFeed(data: Data(xml.utf8), subjectName: "FX战士久留美")
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0].properties.alliance, "ANi")
        XCTAssertEqual(items[0].properties.resolution, "1080P")
        XCTAssertEqual(items[0].properties.subtitleLanguageIDs, ["CHT"])
        XCTAssertTrue(items[0].episodeRange.matches(episodeSort: "1"))
        if case .httpTorrentFile(let url) = items[0].download {
            XCTAssertEqual(url, "https://mikanani.me/Download/2026/ep01.torrent")
        } else {
            XCTFail("Expected httpTorrentFile")
        }
        XCTAssertEqual(items[1].properties.alliance, "喵萌奶茶屋")
        XCTAssertTrue(items[1].properties.subtitleLanguageIDs.contains("CHS"))
        if case .magnetLink(let uri) = items[1].download {
            XCTAssertTrue(uri.hasPrefix("magnet:?xt=urn:btih:"))
        } else {
            XCTFail("Expected magnetLink")
        }
    }

    func testBencodeMagnetAndTorrentMetadataParsing() throws {
        let magnetHex = MagnetURI(uri: "magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567&dn=AnimeEp1&tr=http://tracker.test/announce")
        XCTAssertNotNil(magnetHex)
        XCTAssertEqual(magnetHex?.infoHashHex, "0123456789abcdef0123456789abcdef01234567")
        XCTAssertEqual(magnetHex?.displayName, "AnimeEp1")

        let infoDict: BencodeValue = .dictionary([
            "length": .integer(1048576),
            "name": .bytes(Data("Anime_01.mp4".utf8)),
            "piece length": .integer(524288),
            "pieces": .bytes(Data(repeating: 0xAB, count: 40)),
        ])
        let torrentRoot: BencodeValue = .dictionary([
            "announce": .bytes(Data("http://tracker.test/announce".utf8)),
            "info": infoDict,
        ])
        let encoded = BencodeCodec.encode(torrentRoot)
        let meta = try TorrentMetadata.parse(torrentData: encoded)
        XCTAssertEqual(meta.name, "Anime_01.mp4")
        XCTAssertEqual(meta.pieceHashes.count, 2)
        XCTAssertEqual(meta.totalLength, 1048576)
        XCTAssertTrue(meta.primaryVideoFile.isNativeAVPlayerPlayable)
    }


    func testImportedPrivateTorrentRestoresWithoutOriginalFile() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let document = root.appendingPathComponent("fixture.torrent")
        let payload: BencodeValue = .dictionary([
            "info": .dictionary([
                "name": .bytes(Data("fixture.txt".utf8)),
                "private": .integer(1),
                "piece length": .integer(4),
                "length": .integer(4),
                "pieces": .bytes(Data(repeating: 0, count: 20)),
            ]),
        ])
        let encoded = BencodeCodec.encode(payload)
        let metadata = try TorrentMetadata.parse(torrentData: encoded)
        XCTAssertTrue(metadata.isPrivate)
        XCTAssertTrue(metadata.trackers.isEmpty)
        try encoded.write(to: document)

        let storage = root.appendingPathComponent("torrents")
        let engine = PureSwiftTorrentEngine(httpClient: AniHTTPClient(), cacheDirectory: storage)
        let imported = try await engine.importTorrent(from: document, maxConnections: 1)
        XCTAssertEqual(imported.infoHashHex, metadata.infoHashHex)
        let repeated = try await engine.importTorrent(from: document, maxConnections: 1)
        XCTAssertEqual(repeated.infoHashHex, imported.infoHashHex)
        await engine.pause(infoHashHex: imported.infoHashHex)
        try FileManager.default.removeItem(at: document)

        let relaunched = PureSwiftTorrentEngine(httpClient: AniHTTPClient(), cacheDirectory: storage)
        let restored = await relaunched.listSessions()
        XCTAssertEqual(restored.count, 1)
        XCTAssertEqual(restored.first?.infoHashHex, imported.infoHashHex)
        XCTAssertEqual(restored.first?.totalBytes, 4)
        XCTAssertEqual(restored.first?.state, .paused)
    }

    func testTorrentSelectsEpisodeFileInsteadOfLargestVideo() throws {
        let info: BencodeValue = .dictionary([
            "name": .bytes(Data("Season".utf8)),
            "piece length": .integer(16),
            "pieces": .bytes(Data(repeating: 0, count: 40)),
            "files": .list([
                .dictionary(["length": .integer(8), "path": .list([.bytes(Data("Series E01.mkv".utf8))])]),
                .dictionary(["length": .integer(16), "path": .list([.bytes(Data("Series S03E02.mkv".utf8))])]),
            ]),
        ])
        let metadata = try TorrentMetadata.parseInfoDictionary(BencodeCodec.encode(info))
        XCTAssertEqual(metadata.videoIndex(episodeSort: "1"), 0)
        XCTAssertEqual(metadata.videoIndex(episodeSort: "2"), 1)
        XCTAssertNil(metadata.videoIndex(episodeSort: "3"))
        XCTAssertNil(metadata.videoIndex(episodeSort: nil))
    }

    func testTorrentRateUsesVerifiedBytesAndExpiresDuringStalls() {
        var rate = TorrentDownloadRate()
        rate.start(at: 100)
        rate.record(bytes: 2_000, at: 100.5)
        rate.record(bytes: 4_000, at: 101.5)
        XCTAssertEqual(rate.bytesPerSecond(at: 102), 3_000)
        XCTAssertEqual(rate.bytesPerSecond(at: 105), 800)
        XCTAssertEqual(rate.bytesPerSecond(at: 106), 0)
        rate.start(at: 107)
        XCTAssertEqual(rate.bytesPerSecond(at: 107.1), 0)
    }

    func testQBittorrentListDecodesTransferMetricsAndUnavailableETA() throws {
        let json = """
            [
              {"hash":"one","name":"Fixture","state":"downloading","progress":0.25,
               "size":8000,"amount_left":6000,"dlspeed":1024,"upspeed":256,"eta":6,
               "num_seeds":3,"num_leechs":2,"uploaded":500,"ratio":0.25},
              {"hash":"two","name":"Waiting","state":"stalledDL","progress":0,
               "eta":8640000,"num_seeds":-1},
              {"hash":"three","name":"Completed","state":"stoppedUP","progress":1}
            ]
            """
        let tasks = try RemoteTorrentItem.decodeList(Data(json.utf8))
        let active = try XCTUnwrap(tasks.first)
        XCTAssertEqual(active.completedBytes, 2_000)
        XCTAssertEqual(active.downloadSpeedBytesPerSec, 1_024)
        XCTAssertEqual(active.uploadSpeedBytesPerSec, 256)
        XCTAssertEqual(active.estimatedSecondsRemaining, 6)
        XCTAssertEqual(active.connectedSeeds, 3)
        XCTAssertEqual(active.connectedLeechers, 2)
        XCTAssertEqual(active.uploadedBytes, 500)
        XCTAssertEqual(active.ratio, 0.25)
        XCTAssertNil(tasks[1].estimatedSecondsRemaining)
        XCTAssertNil(tasks[1].connectedSeeds)
        XCTAssertTrue(tasks[2].isComplete)
    }
}
