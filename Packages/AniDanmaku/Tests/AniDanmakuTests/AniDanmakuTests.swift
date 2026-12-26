import AniAPI
import AniData
import CoreGraphics
import XCTest
@testable import AniDanmaku

final class AniDanmakuTests: XCTestCase {
    func testDanmakuValidationAndSanitization() {
        XCTAssertEqual(DanmakuValidation.sanitize("hello\nworld"), "hello world")
        XCTAssertFalse(DanmakuValidation.isValidForSend("   "))
        XCTAssertTrue(DanmakuValidation.isValidForSend("2333"))
        XCTAssertFalse(DanmakuValidation.isValidForSend(String(repeating: "a", count: 101)))
    }

    func testFloatingCollisionDetection() {
        // Trailing faster comment catches up to slower leading comment -> clash
        XCTAssertTrue(DanmakuLayoutEngine.willClash(
            prevRightEdge: 900,
            prevSpeed: 80,
            nextLeftEdge: 1000,
            nextSpeed: 160,
            safeSeparation: 36
        ))
        // Sufficient separation and equal speed -> no clash
        XCTAssertFalse(DanmakuLayoutEngine.willClash(
            prevRightEdge: 800,
            prevSpeed: 100,
            nextLeftEdge: 1000,
            nextSpeed: 100,
            safeSeparation: 36
        ))
    }

    func testEnginePlacesAndFiltersRegex() {
        let engine = DanmakuLayoutEngine()
        engine.updateRegexFilters([DanmakuRegexFilter(name: "spam", regex: "spoiler")])
        let items = [
            DanmakuItem(id: "1", playTimeMilliseconds: 1_000, colorRGB: 0xFFFFFF, text: "Nice OP!", location: .normal),
            DanmakuItem(id: "2", playTimeMilliseconds: 1_100, colorRGB: 0xFFFFFF, text: "major spoiler here", location: .normal),
            DanmakuItem(id: "3", playTimeMilliseconds: 1_200, colorRGB: 0xFF0000, text: "Top comment", location: .top),
        ]
        engine.setTimeline(items, currentPlayTimeMs: 0, preserveActive: false)
        engine.tick(playTimeMs: 1_500, viewportSize: CGSize(width: 800, height: 450))

        XCTAssertEqual(engine.activeFloating.count, 1)
        XCTAssertEqual(engine.activeFloating[0].item.text, "Nice OP!")
        XCTAssertEqual(engine.activeTop.count, 1)
    }

    func testDandanplayCSVParser() {
        let raw = DandanplayDanmakuRaw(cid: 99, p: "12.50,5,16711680,user1", m: "Top red")
        let parsed = DandanplayDanmakuParser.parse(raw)
        XCTAssertEqual(parsed?.playTimeMilliseconds, 12_500)
        XCTAssertEqual(parsed?.location, .top)
        XCTAssertEqual(parsed?.colorRGB, 0xFF0000)
    }

    func testScriptConversionBetweenSimplifiedAndTraditional() {
        XCTAssertEqual(DanmakuLayoutEngine.convertText("简体中文", mode: .original), "简体中文")
        XCTAssertEqual(DanmakuLayoutEngine.convertText("簡體中文", mode: .simplified), "简体中文")
        XCTAssertEqual(DanmakuLayoutEngine.convertText("简体中文", mode: .traditional), "簡體中文")
    }
}
