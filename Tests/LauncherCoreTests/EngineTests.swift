@testable import LauncherCore
import XCTest

@MainActor
final class Recorder: SystemActions, EngineHost {
    var opened: [URL] = []
    var submitted: [(url: URL, text: String)] = []
    var copied: [String] = []
    var notifications: [(title: String, text: String)] = []
    var terminalCommands: [(command: String, app: String)] = []
    var presented: [InputContext] = []
    var searches: [String] = []
    var systemCommands: [SystemCommand] = []

    func open(_ url: URL, submit: String?) {
        opened.append(url)
        if let submit { submitted.append((url, submit)) }
    }
    func copy(_ text: String) { copied.append(text) }
    func notify(title: String, text: String) { notifications.append((title, text)) }
    func runInTerminal(_ command: String, app: String) { terminalCommands.append((command, app)) }
    func run(_ command: SystemCommand) { systemCommands.append(command) }
    func presentInput(_ context: InputContext) { presented.append(context) }
    func search(_ query: String) { searches.append(query) }
}

enum Fixture {
    static func object(_ uid: String, _ type: String, _ config: [String: Any]) -> [String: Any] {
        ["uid": uid, "type": "alfred.workflow.\(type)", "config": config]
    }

    static func link(_ destination: String, from output: ConnectionOutput = .main) -> [String: Any] {
        var d: [String: Any] = ["destinationuid": destination, "modifiers": 0]
        if let uid = output.plistValue { d["sourceoutputuid"] = uid }
        return d
    }

    static func write(
        in root: URL, folder: String, bundleID: String, name: String,
        objects: [[String: Any]], connections: [String: [[String: Any]]],
        variables: [String: String] = [:], disabled: Bool = false
    ) throws {
        let dir = root.appendingPathComponent(folder)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "bundleid": bundleID, "name": name, "objects": objects,
            "connections": connections, "variables": variables, "disabled": disabled,
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: dir.appendingPathComponent("info.plist"))
    }

    static func makeAll(in root: URL) throws {
        try writeAWSFixture(in: root)
        try writeChainFixture(in: root)
        try writeEndFixture(in: root)
    }

    static func writeAWSFixture(in root: URL) throws {
        try write(
            in: root, folder: "aws", bundleID: "t.aws", name: "aws",
            objects: [
                object("LF", "input.listfilter", [
                    "keyword": "aws", "withspace": true, "argumenttype": 1,
                    "items": #"[{"title":"profile_file","arg":"profile_file"},{"title":"vpn","arg":"vpn"},{"title":"say","arg":"say"}]"#,
                ]),
                object("COND", "utility.conditional", ["conditions": [
                    ["matchstring": "profile_file", "matchmode": 0, "uid": "C1", "inputstring": ""],
                    ["matchstring": "vpn", "matchmode": 0, "uid": "C2", "inputstring": ""],
                ]]),
                object("URL", "action.openurl", ["url": "https://example.com/{var:page}?q={query}"]),
                object("SH", "action.script", [
                    "type": 5, "scriptargtype": 1,
                    "script": #"echo -n "got:$1:$region""#,
                ]),
                object("NOTE", "output.notification", ["title": "VPN", "text": "{query}"]),
                object("ALFRED", "action.script", [
                    "type": 0, "scriptargtype": 1,
                    "script": #"osascript -e 'tell application id "com.runningwithcrayons.Alfred" to search "zzvpn "'"#,
                ]),
            ],
            connections: [
                "LF": [link("COND")],
                "COND": [link("URL", from: .condition(uid: "C1")), link("SH", from: .condition(uid: "C2")), link("ALFRED")],
                "SH": [link("NOTE")],
            ],
            variables: ["page": "profiles", "region": "ca"]
        )
    }

    static func writeChainFixture(in root: URL) throws {
        try write(
            in: root, folder: "chain", bundleID: "t.chain", name: "Chain",
            objects: [
                object("LF", "input.listfilter", [
                    "keyword": "in", "withspace": true, "items": #"[{"title":"branches","arg":"branches"}]"#,
                ]),
                object("ARG", "utility.argument", ["argument": "", "passthroughargument": false, "variables": ["mode": "x{query}"]]),
                object("SF", "input.scriptfilter", [
                    "type": 0, "scriptargtype": 1, "withspace": false,
                    "script": #"printf '{"items":[{"title":"main","arg":"main-%s"},{"title":"dev","arg":"dev"},{"title":"more","valid":false,"autocomplete":"m"}]}' "$1""#,
                ]),
                object("RUN", "action.script", [
                    "type": 0, "scriptargtype": 0, "escaping": Escaping.shellDefault.rawValue,
                    "script": #"echo "ran {query} $mode""#,
                ]),
                object("NOTE", "output.notification", ["title": "Done", "text": "{query}"]),
            ],
            connections: [
                "LF": [link("ARG")], "ARG": [link("SF")], "SF": [link("RUN")], "RUN": [link("NOTE")],
            ]
        )
    }

    static func writeEndFixture(in root: URL) throws {
        try write(
            in: root, folder: "end", bundleID: "t.end", name: "End",
            objects: [
                object("KW", "input.keyword", ["keyword": "end", "withspace": false, "argumenttype": 2, "text": "End"]),
                object("NOTE", "output.notification", ["title": "Ended", "text": "bye"]),
                object("CLONE", "input.keyword", ["keyword": "clone", "withspace": true, "argumenttype": 0, "text": "git clone"]),
                object("TERM", "action.terminalcommand", ["escaping": 0, "script": "cd ~/code\ngit clone {query}"]),
            ],
            connections: ["KW": [link("NOTE")], "CLONE": [link("TERM")]]
        )

        try write(
            in: root, folder: "off", bundleID: "t.off", name: "Off",
            objects: [object("KW", "input.keyword", ["keyword": "end", "argumenttype": 2])],
            connections: [:], disabled: true
        )
    }
}

@MainActor
final class EngineTests: XCTestCase {
    var root: URL!
    var recorder: Recorder!
    var engine: Engine!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("launcher-tests-\(UUID().uuidString)")
        try Fixture.makeAll(in: root.appendingPathComponent("workflows"))
        recorder = Recorder()
        var config = Config()
        config.workflowDirectories = [root.appendingPathComponent("workflows").path]
        config.terminal = "iTerm"
        config.webSearches = [
            WebSearch(keyword: "gg", title: "Google", url: "https://google.com/search?q={query}", fallback: true),
            WebSearch(keyword: "ai", title: "Ask ChatGPT '{query}'", url: "https://chatgpt.com/?q={query}", fallback: true, autoSubmit: true),
            WebSearch(keyword: "github", title: "my github", url: "https://github.com/me"),
            WebSearch(keyword: "amazon", title: "Amazon", url: "https://amazon.com/s?k={query}", enabled: false, fallback: true),
        ]
        engine = Engine(config: config, system: recorder, supportDirectory: root.appendingPathComponent("support"))
        engine.host = recorder
        engine.appFolders = []
        engine.reloadWorkflows()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func run(_ item: ResultItem) async -> Engine.Outcome {
        let (outcome, task) = engine.perform(item)
        await task?.value
        return outcome
    }

    func testLoadsEnabledWorkflowsOnly() {
        XCTAssertEqual(Set(engine.workflows.map(\.id)), ["t.aws", "t.chain", "t.end"])
    }

    func testPartialKeywordSuggestsCompletion() async {
        let results = await engine.results(for: "a")
        XCTAssertEqual(results.map(\.action), [.autocomplete("ai "), .autocomplete("aws ")])
        let exact = await engine.results(for: "aws")
        XCTAssertEqual(exact.first?.action, .autocomplete("aws "))
    }

    func testListFilterFiltersItems() async {
        let all = await engine.results(for: "aws ")
        XCTAssertEqual(all.map(\.title), ["profile_file", "vpn", "say"])
        let some = await engine.results(for: "aws vp")
        XCTAssertEqual(some.map(\.title), ["vpn"])
    }

    func testConditionalBranchToOpenURLWithVariables() async {
        let item = await engine.results(for: "aws profile").first!
        let outcome = await run(item)
        XCTAssertEqual(outcome, .hide)
        XCTAssertEqual(recorder.opened.map(\.absoluteString), ["https://example.com/profiles?q=profile_file"])
    }

    func testScriptOutputFlowsIntoNotification() async {
        let item = await engine.results(for: "aws vpn").first!
        _ = await run(item)
        XCTAssertEqual(recorder.notifications.map(\.text), ["got:vpn:ca"])
        XCTAssertEqual(recorder.notifications.map(\.title), ["VPN"])
    }

    func testElseBranchAndAlfredSearchShim() async {
        let item = await engine.results(for: "aws say").first!
        _ = await run(item)
        XCTAssertEqual(recorder.searches, ["zzvpn "])
        XCTAssertTrue(recorder.opened.isEmpty)
    }

    func testChainedScriptFilterOpensAsNestedInput() async throws {
        let item = await engine.results(for: "in br").first!
        _ = await run(item)
        let context = try XCTUnwrap(recorder.presented.first)
        XCTAssertEqual(context.uid, "SF")
        XCTAssertEqual(context.initialQuery, "")
        XCTAssertEqual(context.variables["mode"], "xbranches", "argument variables render {query} with the incoming arg")

        let nested = await engine.results(for: "q", context: context)
        XCTAssertEqual(nested.map(\.title), ["main", "dev", "more"])
        XCTAssertEqual(nested[2].action, .autocomplete("m"))

        _ = await run(nested[0])
        XCTAssertEqual(recorder.notifications.map(\.text), ["ran main-q xbranches"])
    }

    func testKeywordWithoutArgumentRunsDirectly() async {
        let partial = await engine.results(for: "en")
        XCTAssertEqual(partial.count, 1, "the disabled workflow must not show up")
        _ = await run(partial[0])
        XCTAssertEqual(recorder.notifications.map(\.title), ["Ended"])
        let withArg = await engine.results(for: "end x")
        XCTAssertFalse(withArg.contains { $0.title == "End" })
    }

    func testRequiredArgumentKeywordToTerminal() async {
        let empty = await engine.results(for: "clone ")
        XCTAssertEqual(empty.first?.action, ResultItem.Action.none)
        let item = await engine.results(for: "clone git@github.com:a/b.git").first!
        XCTAssertEqual(item.title, "git clone")
        _ = await run(item)
        XCTAssertEqual(recorder.terminalCommands.first?.command, "cd ~/code\ngit clone git@github.com:a/b.git")
        XCTAssertEqual(recorder.terminalCommands.first?.app, "iTerm")
    }

    func testWebSearchKeywordAndStaticURL() async {
        let gg = await engine.results(for: "gg swift & c")
        XCTAssertEqual(gg.map(\.title), ["Search Google"])
        XCTAssertEqual(gg.first?.action, .openURL(URL(string: "https://google.com/search?q=swift%20%26%20c")!))

        let ai = await engine.results(for: "ai why")
        XCTAssertEqual(ai.first?.title, "Ask ChatGPT")
        XCTAssertEqual(ai.first?.action, .openURL(URL(string: "https://chatgpt.com/?q=why")!, submit: "why"))
        _ = await run(ai[0])
        XCTAssertEqual(recorder.submitted.map(\.text), ["why"])

        let github = await engine.results(for: "github")
        XCTAssertEqual(github.first?.action, .openURL(URL(string: "https://github.com/me")!))

        let disabled = await engine.results(for: "amazon shoes")
        XCTAssertEqual(disabled.first?.title, "Search Google", "a disabled keyword falls through to fallbacks")
    }

    func testFallbacksWhenNothingMatches() async {
        let results = await engine.results(for: "what is love")
        XCTAssertEqual(results.map(\.title), [
            "Search Google", "Ask ChatGPT", "Search Amazon",
        ])
    }

    func testURLQueryOpensURL() async {
        let results = await engine.results(for: "example.org/x")
        XCTAssertEqual(results.first?.action, .openURL(URL(string: "https://example.org/x")!))
    }

    func testCalculationCopiesResult() async {
        let results = await engine.results(for: "2+3*4")
        XCTAssertEqual(results.map(\.title), ["14"])
        _ = await run(results[0])
        XCTAssertEqual(recorder.copied, ["14"])

        let keyword = await engine.results(for: "gg 2+2")
        XCTAssertEqual(keyword.first?.title, "Search Google", "a keyword wins over the calculator")
    }

    func testShutdownMatchesByPrefix() async {
        let results = await engine.results(for: "sh")
        let shutdown = try? XCTUnwrap(results.first { $0.action == .system(.shutDown) })
        XCTAssertNotNil(shutdown)
        let outcome = await run(shutdown!)
        XCTAssertEqual(outcome, .hide)
        XCTAssertEqual(recorder.systemCommands, [.shutDown])
        let down = await engine.results(for: "down")
        XCTAssertEqual(down.map(\.action), [.system(.shutDown)])
    }

    func testPickedResultRanksFirstForThatQuery() async throws {
        engine.appFolders = [URL(fileURLWithPath: "/System/Applications/Shortcuts.app")]
        let before = await engine.results(for: "sh")
        XCTAssertEqual(before.map(\.action).first, .openURL(URL(fileURLWithPath: "/System/Applications/Shortcuts.app")))
        let shutdown = try XCTUnwrap(before.first { $0.action == .system(.shutDown) })
        _ = engine.perform(shutdown, query: "sh")
        let after = await engine.results(for: "sh")
        XCTAssertEqual(after.first?.action, .system(.shutDown))
        let other = await engine.results(for: "shor")
        XCTAssertEqual(other.first?.title, "Shortcuts")

        let reloaded = Engine(config: engine.config, system: recorder, supportDirectory: root.appendingPathComponent("support"))
        reloaded.appFolders = engine.appFolders
        let persisted = await reloaded.results(for: "sh")
        XCTAssertEqual(persisted.first?.action, .system(.shutDown))
    }

    func testEmptyQueryHasNoResults() async {
        let results = await engine.results(for: "  ")
        XCTAssertTrue(results.isEmpty)
        let newline = await engine.results(for: "\n")
        XCTAssertTrue(newline.isEmpty)
    }
}
