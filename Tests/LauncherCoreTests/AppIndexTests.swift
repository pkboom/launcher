@testable import LauncherCore
import XCTest

@MainActor
final class AppIndexTests: XCTestCase {
    var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("apps-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func index(_ names: [String]) -> AppIndex {
        AppIndex(apps: names.map { AppIndex.App(name: $0, path: "/Applications/\($0).app") })
    }

    private func engine(appFolders: [URL], config: Config = Config(workflowDirectories: [])) -> Engine {
        let engine = Engine(config: config, system: LiveSystemActions(), supportDirectory: root)
        engine.appFolders = appFolders
        return engine
    }

    func testMatchesNamePrefixAndWordStarts() {
        let apps = index(["Torrent", "Todo", "VoiceToText", "Photos", "Visual Studio Code", "Xcode-beta"])
        XCTAssertEqual(apps.search("to").map(\.name), ["Todo", "Torrent", "VoiceToText"])
        XCTAssertEqual(apps.search("stu").map(\.name), ["Visual Studio Code"])
        XCTAssertEqual(apps.search("beta").map(\.name), ["Xcode-beta"])
        XCTAssertEqual(apps.search("todo").map(\.name), ["Todo"], "an exact name ranks first")
        XCTAssertTrue(apps.search("oto").isEmpty, "the middle of a word doesn't match")
        XCTAssertTrue(apps.search(" ").isEmpty)
    }

    func testWordMatchSurvivesNamesWhoseLowercaseChangesLength() {
        XCTAssertEqual(index(["ẞẞ X"]).search("x").map(\.name), ["ẞẞ X"])
    }

    func testScanAcceptsAppBundleDirectly() throws {
        let app = root.appendingPathComponent("Finderish.app")
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/Inner.app"), withIntermediateDirectories: true)
        XCTAssertEqual(AppIndex.scan([app]).apps.map(\.name), ["Finderish"])
    }

    func testTrailingNewlineIsIgnored() {
        XCTAssertEqual(index(["Slack"]).search("slack\n").map(\.name), ["Slack"])
    }

    func testLetterAfterDigitStartsWord() {
        XCTAssertEqual(index(["1Password"]).search("pass").map(\.name), ["1Password"])
    }

    func testChangingAppFoldersRescans() async throws {
        let a = root.appendingPathComponent("a"), b = root.appendingPathComponent("b")
        for dir in [a.appendingPathComponent("Alpha.app"), b.appendingPathComponent("Beta.app")] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let engine = self.engine(appFolders: [a])
        let first = await engine.results(for: "alpha")
        XCTAssertEqual(first.map(\.title), ["Alpha"])
        engine.appFolders = [b]
        let second = await engine.results(for: "beta")
        XCTAssertEqual(second.map(\.title), ["Beta"])
    }

    func testAppRanksAboveURLGuess() async throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent("zoom.us.app"), withIntermediateDirectories: true)
        let results = await engine(appFolders: [root]).results(for: "zoom.us")
        XCTAssertEqual(results.map(\.title), ["zoom.us", "Open https://zoom.us"])
    }

    func testScanFindsAppsInFoldersAndOneLevelDown() throws {
        for path in ["Todo.app/Contents", "Adobe/Photoshop.app", "Deep/Er/Hidden.app", "notes.txt.d"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(path), withIntermediateDirectories: true)
        }
        let names = AppIndex.scan([root]).apps.map(\.name).sorted()
        XCTAssertEqual(names, ["Photoshop", "Todo"])
    }

    func testScanFindsAppsBundledInsideApps() throws {
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Xcode.app/Contents/Applications/DeviceHub.app"), withIntermediateDirectories: true)
        XCTAssertEqual(AppIndex.scan([root]).apps.map(\.name).sorted(), ["DeviceHub", "Xcode"])
    }

    func testSpacedQueryMatchesJoinedName() {
        XCTAssertEqual(index(["DeviceHub"]).search("device hub").map(\.name), ["DeviceHub"])
    }

    func testAppMatchesSuppressFallbacks() async throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Todo.app"), withIntermediateDirectories: true)
        let config = Config(
            workflowDirectories: [],
            webSearches: [WebSearch(keyword: "gg", title: "Google", url: "https://google.com/?q={query}", fallback: true)]
        )
        let results = await engine(appFolders: [root], config: config).results(for: "tod")
        XCTAssertEqual(results.map(\.title), ["Todo"])
        guard case .openURL(let url, _) = results.first?.action else { return XCTFail("expected an openURL action") }
        XCTAssertTrue(url.path.hasSuffix("/\(root.lastPathComponent)/Todo.app"), url.path)
    }
}
