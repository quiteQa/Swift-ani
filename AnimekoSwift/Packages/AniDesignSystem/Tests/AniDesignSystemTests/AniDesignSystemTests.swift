import SwiftUI
import XCTest
@testable import AniDesignSystem

final class AniDesignSystemTests: XCTestCase {
    func testColorSchemeMapping() {
        XCTAssertNil(AniColorSchemePreference.automatic.colorScheme)
        XCTAssertEqual(AniColorSchemePreference.light.colorScheme, .light)
        XCTAssertEqual(AniColorSchemePreference.dark.colorScheme, .dark)
    }

    func testSeedColorPaletteHasElevenPresets() {
        XCTAssertEqual(AniThemePalette.seedColorOptionsARGB.count, 11)
        XCTAssertTrue(AniThemePalette.seedColorOptionsARGB.contains(AniThemePalette.defaultSeedARGB))
    }

    func testCSSColorParsing() {
        XCTAssertNotNil(Color(cssColor: "#FF00AA"))
        XCTAssertNotNil(Color(cssColor: "#80FF00AA"))
        XCTAssertNotNil(Color(cssColor: "#F0A"))
        XCTAssertNotNil(Color(cssColor: "red"))
        XCTAssertNil(Color(cssColor: "not-a-color"))
    }

    @MainActor
    func testToastCenterShowAndDismiss() {
        let center = ToastCenter()
        XCTAssertNil(center.current)
        center.show("Saved")
        XCTAssertEqual(center.current?.text, "Saved")
        center.dismiss()
        XCTAssertNil(center.current)
    }
}
