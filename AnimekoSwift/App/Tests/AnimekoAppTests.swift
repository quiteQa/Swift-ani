import AniCore
import FeatureShell
import XCTest
@testable import Animeko

final class AnimekoAppTests: XCTestCase {
    @MainActor
    func testAppRouterHandlesSchemeDeepLink() {
        let router = AppRouter()
        let url = URL(string: "ani://subjects/425998")!
        let deepLink = AniDeepLink(url: url)
        XCTAssertNotNil(deepLink)
        if let deepLink {
            router.handle(deepLink: deepLink)
        }
        XCTAssertEqual(router.path, [.subjectDetail(subjectId: 425998)])
    }
}
