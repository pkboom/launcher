@testable import LauncherCore
import XCTest

final class ConfigTests: XCTestCase {
    func testConfigDecodesWithMissingKeys() throws {
        let config = try JSONDecoder().decode(Config.self, from: Data(#"{"terminal":"Terminal","webSearches":[{"keyword":"g","url":"u{query}"}]}"#.utf8))
        XCTAssertEqual(config.webSearches.first?.title, "g")
        XCTAssertEqual(config.webSearches.first?.enabled, true)
    }

    func testKeyCodes() {
        XCTAssertEqual(KeyCodes.code(for: "space"), 49)
        XCTAssertEqual(KeyCodes.code(for: "49"), 49)
        XCTAssertEqual(KeyCodes.code(for: "1"), 18)
        XCTAssertEqual(KeyCodes.code(for: "K"), 40)
        XCTAssertNil(KeyCodes.code(for: "nope"))
    }
}

final class IconTests: XCTestCase {
    func testIconLinksPreferTouchIconsAndPNG() {
        let html = """
        <link rel="icon" href="/a.svg" type="image/svg+xml"/>
        <link rel="icon" href="/b-48.png" sizes="48x48"/>
        <link rel="apple-touch-icon" href="/c-180.png" sizes="180x180"/>
        <link rel="stylesheet" href="/x.css"/>
        """
        XCTAssertEqual(FaviconStore.iconLinks(in: html), ["/c-180.png", "/b-48.png", "/a.svg"])
    }

    func testEmptyIconMeansSiteIcon() {
        var search = WebSearch(keyword: "x", title: "X", url: "https://nonexistent.invalid/?q={query}")
        search.icon = ""
        XCTAssertEqual(search.resultIcon, .symbol("magnifyingglass"))
        search.icon = "/System/Library/CoreServices/Finder.app/Contents/Resources/Finder.icns"
        XCTAssertEqual(search.resultIcon, .file(search.icon!))
    }
}
