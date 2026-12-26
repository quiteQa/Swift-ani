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
