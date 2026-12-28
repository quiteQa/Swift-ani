import Foundation
import XCTest
@testable import AniCore

final class AniCoreTests: XCTestCase {
    func testDeepLinkParsing() {
        XCTAssertEqual(
            AniDeepLink(url: URL(string: "ani://qr-login?requestId=req-123")!),
            .qrLoginConfirm(requestId: "req-123")
        )
        XCTAssertEqual(
            AniDeepLink(url: URL(string: "ani://subjects/425998")!),
            .subjectDetail(subjectId: 425998)
        )
        XCTAssertEqual(
            AniDeepLink(url: URL(string: "ani://subjects/425998?ep=12.5")!),
            .subjectEpisodeBySort(subjectId: 425998, episodeSort: "12.5")
        )
        XCTAssertEqual(
            AniDeepLink(url: URL(string: "ani://episodes/987654")!),
            .episodeDetail(episodeId: 987654)
        )
        XCTAssertNil(AniDeepLink(url: URL(string: "https://animeko.org/subjects/1")!))
        XCTAssertNil(AniDeepLink(url: URL(string: "ani://qr-login")!))
    }

    func testServerOrderingByTimezone() {
        let shanghai = TimeZone(secondsFromGMT: 8 * 3600)!
        let utc = TimeZone(secondsFromGMT: 0)!
        XCTAssertEqual(AniServers.orderedEndpoints(timeZone: shanghai)[1], AniServers.cn)
        XCTAssertEqual(AniServers.orderedEndpoints(timeZone: utc)[1], AniServers.global)
    }

    func testLocalizationCatalogLoadsKnownKey() {
        XCTAssertEqual(AniL10n.string(forKey: "settings"), "Settings")
    }

    func testStartupDatabaseErrorIsExportedWhileLoggingIsOff() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let message = "[SQLite 11] database disk image is malformed"
        let writer = DailyRollingFileLogWriter(logsDirectory: directory, startupError: message)

        await writer.flushStartupError()
        await writer.append(level: .error, category: "Test", message: "filtered")
        let first = await writer.exportCombinedLogsData()
        let second = await writer.exportCombinedLogsData()
        for data in [first, second] {
            let exported = String(decoding: data, as: UTF8.self)
            XCTAssertEqual(exported.components(separatedBy: "[ERROR] [Database] \(message)").count, 2)
            XCTAssertFalse(exported.contains("filtered"))
        }
    }

    func testStartupDatabaseErrorRemainsExportableIfLogDirectoryIsUnwritable() async throws {
        let blockedDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data().write(to: blockedDirectory)
        defer { try? FileManager.default.removeItem(at: blockedDirectory) }
        let message = "[SQLite 14] unable to open database file"
        let writer = DailyRollingFileLogWriter(logsDirectory: blockedDirectory, startupError: message)

        await writer.flushStartupError()
        let data = await writer.exportCombinedLogsData()
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("[ERROR] [Database] \(message)"))
    }
}
