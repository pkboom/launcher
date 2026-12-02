@testable import LauncherCore
import XCTest

final class ImporterTests: XCTestCase {
    private func writePlist(_ value: [String: Any], to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: value, format: .xml, options: 0).write(to: url)
    }

    func testImportsAlfredPreferences() throws {
        let support = FileManager.default.temporaryDirectory.appendingPathComponent("alfred-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: support) }
        let prefs = support.appendingPathComponent("sync/Alfred.alfredpreferences")
        let json = #"{"current": "\#(prefs.path)", "localhash": "abc"}"#
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try json.write(to: support.appendingPathComponent("prefs.json"), atomically: true, encoding: .utf8)

        let web = prefs.appendingPathComponent("preferences/features/websearch")
        try writePlist(["customSites": [
            "U1": ["keyword": "ai", "text": "Ask '{query}'", "url": "https://chatgpt.com/?q={query}", "enabled": true],
            "U2": ["keyword": "gmap", "text": "maps", "url": "https://m/{query}", "enabled": false],
            "U3": ["keyword": "naver", "text": "naver", "url": "https://n?q={query}", "enabled": true],
        ]], to: web.appendingPathComponent("prefs.plist"))
        try writePlist(["disabled": true, "keyword": "gg"], to: web.appendingPathComponent("google/prefs.plist"))
        try writePlist(["disabled": true], to: web.appendingPathComponent("amazon/prefs.plist"))
        try writePlist(["fallbacks": [
            "features.websearch.custom.U1.fallback",
            "features.websearch.amazon.fallback",
            "features.websearch.unknown.fallback",
        ]], to: prefs.appendingPathComponent("preferences/features/defaultresults/prefs.plist"))
        try writePlist(["default": ["key": 49, "mod": 1_048_576]],
                       to: prefs.appendingPathComponent("preferences/local/abc/hotkey/prefs.plist"))
        try writePlist(["application": 1, "custom": "tell application \"iTerm\""],
                       to: prefs.appendingPathComponent("preferences/features/terminal/prefs.plist"))

        var importer = AlfredImporter(supportDirectory: support, iTermInstalled: true)
        importer.iconDirectory = support.appendingPathComponent("icons")
        let config = try XCTUnwrap(importer.makeConfig())

        XCTAssertEqual(config.hotKey, HotKeyConfig(key: "space", modifiers: ["cmd"]))
        XCTAssertEqual(config.terminal, "iTerm")
        XCTAssertEqual(config.workflowDirectories.first, prefs.appendingPathComponent("workflows").path)

        let keywords = config.webSearches.map(\.keyword)
        XCTAssertEqual(Array(keywords.prefix(2)), ["ai", "amazon"], "fallbacks come first, in Alfred's order")
        XCTAssertTrue(keywords.contains("naver"))
        XCTAssertTrue(keywords.contains("maps"), "built-in searches without a prefs file are enabled")
        XCTAssertFalse(keywords.contains("gmap"), "disabled custom searches that aren't fallbacks are dropped")
        XCTAssertFalse(keywords.contains("gg"), "disabled built-ins that aren't fallbacks are dropped")

        let amazon = try XCTUnwrap(config.webSearches.first { $0.keyword == "amazon" })
        XCTAssertFalse(amazon.enabled)
        XCTAssertTrue(amazon.fallback)
    }

    func testReturnsNilWithoutAlfred() {
        let missing = URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)")
        XCTAssertNil(AlfredImporter(supportDirectory: missing).makeConfig())
    }

    func testConfigDecodesWithMissingKeys() throws {
        let config = try JSONDecoder().decode(Config.self, from: Data(#"{"terminal":"Terminal","webSearches":[{"keyword":"g","url":"u{query}"}]}"#.utf8))
        XCTAssertEqual(config.webSearches.first?.title, "g")
        XCTAssertEqual(config.webSearches.first?.enabled, true)
        XCTAssertEqual(config.maxResults, 20)
    }

    func testKeyCodes() {
        XCTAssertEqual(KeyCodes.code(for: "space"), 49)
        XCTAssertEqual(KeyCodes.code(for: "49"), 49)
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

    func testAdoptsAlfredCustomIcon() throws {
        let support = FileManager.default.temporaryDirectory.appendingPathComponent("alfred-icons-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: support) }
        let prefs = support.appendingPathComponent("Alfred.alfredpreferences")
        let web = prefs.appendingPathComponent("preferences/features/websearch")
        try FileManager.default.createDirectory(at: web, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["customSites": [
            "U1": ["keyword": "naver", "url": "https://n?q={query}", "text": "naver"],
        ]], format: .xml, options: 0).write(to: web.appendingPathComponent("prefs.plist"))
        let resources = prefs.appendingPathComponent("resources")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: resources.appendingPathComponent("features.websearch.custom.U1.png"))

        var config = Config()
        config.webSearches = [
            WebSearch(keyword: "naver", title: "naver", url: "https://n?q={query}"),
            WebSearch(keyword: "kept", title: "k", url: "https://n?q={query}"),
        ]
        config.webSearches[1].icon = ""
        let iconDir = support.appendingPathComponent("icons")
        var importer = AlfredImporter(supportDirectory: support)
        importer.iconDirectory = iconDir
        let adopted = try XCTUnwrap(importer.adoptIcons(into: config))
        let path = try XCTUnwrap(adopted.webSearches[0].icon)
        XCTAssertTrue(FileManager.default.fileExists(atPath: (path as NSString).expandingTildeInPath))
        XCTAssertEqual(adopted.webSearches[1].icon, "", "an explicit site-icon choice is left alone")
        XCTAssertNil(importer.adoptIcons(into: adopted))
    }
}
