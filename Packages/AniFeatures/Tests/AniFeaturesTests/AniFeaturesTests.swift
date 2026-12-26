import AniCore
import XCTest
@testable import FeatureShell

final class AniFeaturesTests: XCTestCase {
    @MainActor
    func testRouterHandlesDeepLinks() {
        let router = AppRouter()
        router.handle(deepLink: .qrLoginConfirm(requestId: "abc"))
        router.handle(deepLink: .subjectDetail(subjectId: 42))
        XCTAssertEqual(router.path, [
            .qrLoginConfirm(requestId: "abc"),
            .subjectDetail(subjectId: 42),
        ])
    }
}
