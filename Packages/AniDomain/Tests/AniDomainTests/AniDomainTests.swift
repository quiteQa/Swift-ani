import Foundation
import XCTest
@testable import AniDomain

final class AniDomainTests: XCTestCase {
    @MainActor
    func testInMemoryAppContainerInitializesAllCoreServices() async throws {
        let container = try AppContainer.makeInMemory()
        XCTAssertEqual(container.apiBaseURL.host, "api.animeko.org")
        try await container.searchHistoryRepository.recordQuery("Test")
        let queries = try await container.searchHistoryRepository.recentQueries()
        XCTAssertEqual(queries.map(\.content), ["Test"])
    }
}

extension AniDomainTests {
    @MainActor
    func testMCPSelectorDiagnosticsAreAvailableOverAuthenticatedHTTP() async throws {
        let server = try AppContainer.makeInMemory().mcpServer
        let token = UUID().uuidString
        let port = try await server.start(
            bindHost: "127.0.0.1", port: Int.random(in: 49_152...65_535), authToken: token, requireAuth: true
        )
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/mcp"))

        func rpc(_ method: String, params: [String: Any] = [:]) async throws -> [String: Any] {
            var request = URLRequest(url: url, timeoutInterval: 5)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.httpBody = try JSONSerialization.data(withJSONObject: [
                "jsonrpc": "2.0", "id": 1, "method": method, "params": params,
            ])
            let (data, response) = try await URLSession.shared.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
            let envelope = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            return try XCTUnwrap(envelope["result"] as? [String: Any])
        }

        func tool(_ name: String, arguments: [String: Any]) async throws -> [String: Any] {
            let result = try await rpc("tools/call", params: ["name": name, "arguments": arguments])
            XCTAssertEqual(result["isError"] as? Bool, false)
            let blocks = try XCTUnwrap(result["content"] as? [[String: String]])
            let json = try XCTUnwrap(blocks.first?["text"])
            return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        }

        do {
            let listing = try await rpc("tools/list")
            let registered = try XCTUnwrap(listing["tools"] as? [[String: Any]]).compactMap { $0["name"] as? String }
            XCTAssertEqual(registered.count, 32)
            XCTAssertEqual(Set(registered).count, 32)
            XCTAssertTrue(registered.contains("list_media_sources"))
            XCTAssertTrue(registered.contains("probe_video"))
            let available = try XCTUnwrap(listing["tools"] as? [[String: Any]])
            for name in ["test_subject_episode_source", "probe_video"] {
                let definition = try XCTUnwrap(available.first { $0["name"] as? String == name })
                let schema = try XCTUnwrap(definition["inputSchema"] as? [String: Any])
                let fields = try XCTUnwrap(schema["properties"] as? [String: Any])
                let engine = try XCTUnwrap(fields["engine"] as? [String: Any])
                XCTAssertEqual(Set(engine["enum"] as? [String] ?? []), ["avplayer", "mpv"])
                XCTAssertNotNil(fields["analyze"])
                XCTAssertNotNil(fields["playSeconds"])
                if name == "test_subject_episode_source" {
                    XCTAssertNotNil(fields["channel"])
                    XCTAssertNotNil(fields["probeVideo"])
                }
            }

            for name in ["get_source_health", "start_source_diagnostics", "get_source_diagnostics", "cancel_source_diagnostics"] {
                XCTAssertTrue(registered.contains(name))
            }
            let health = try await tool("get_source_health", arguments: [:])
            XCTAssertNotNil(health["sources"] as? [[String: Any]])
            for (name, arguments) in [("start_source_diagnostics", ["keywords": []] as [String: Any]),
                                      ("get_source_diagnostics", ["jobId": "missing"]),
                                      ("cancel_source_diagnostics", ["jobId": "missing"])] {
                let error = try await rpc("tools/call", params: ["name": name, "arguments": arguments])
                XCTAssertEqual(error["isError"] as? Bool, true)
            }

            let config: [String: Any] = [
                "factoryId": "web-selector",
                "arguments": [
                    "name": "Sample",
                    "searchConfig": [
                        "searchUrl": "https://example.test/search?q={keyword}",
                        "selectorSubjectFormatA": ["selectLists": ".result a"],
                        "selectorChannelFormatNoChannel": ["selectEpisodes": ".episodes a"],
                    ],
                ],
            ]
            let validation = try await tool("validate_selector_config", arguments: ["config": config])
            XCTAssertEqual(validation["ok"] as? Bool, true)
            let selection = try await tool("selector_run_step", arguments: [
                "step": "selectSubjects", "config": config,
                "html": #"<div class="result"><a href="/titles/12">Sample</a></div>"#,
            ])
            let subjects = try XCTUnwrap(selection["subjects"] as? [[String: String]])
            XCTAssertEqual(subjects.first?["url"], "https://example.test/titles/12")
            let episodes = try await tool("selector_run_step", arguments: [
                "step": "selectEpisodes", "config": config, "subjectUrl": "https://example.test/titles/12",
                "html": #"<div class="episodes"><a href="play/1">第1集</a></div>"#,
            ])
            let entries = try XCTUnwrap(episodes["episodes"] as? [[String: Any]])
            XCTAssertEqual(entries.first?["playUrl"] as? String, "https://example.test/titles/play/1")
            let invalid = try await tool("validate_selector_config", arguments: [
                "config": ["searchURLTemplate": "https://example.test/?q={keyword}", "subjectItemSelector": "["],
            ])
            XCTAssertEqual(invalid["ok"] as? Bool, false)
        } catch {
            await server.stop()
            throw error
        }
        await server.stop()
    }
}
