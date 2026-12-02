@testable import LauncherCore
import XCTest

final class TextTests: XCTestCase {
    func testMatcherRanksPrefixAboveSubsequence() {
        let items = ["rendering-ios", "todo", "voice-to-text", "torrent"]
        XCTAssertEqual(Matcher.filter(items, query: "to") { $0 }, ["todo", "torrent", "voice-to-text"])
        XCTAssertEqual(Matcher.filter(items, query: "rios") { $0 }, ["rendering-ios"])
        XCTAssertEqual(Matcher.filter(items, query: "") { $0 }, items)
        XCTAssertEqual(Matcher.filter(items, query: "xyz") { $0 }, [])
    }

    func testMatcherKeepOrder() {
        XCTAssertEqual(Matcher.filter(["prod", "dev"], query: "", keepOrder: true) { $0 }, ["prod", "dev"])
    }

    func testShellDefaultEscapingEscapesShellSpecials() {
        XCTAssertEqual(Escaping.shellDefault.rawValue, 102)
        XCTAssertEqual(Escaping.osaScriptDefault.rawValue, 68)
        XCTAssertEqual(Escaping.shellDefault.escape(#"a "b" $c `d` \e f"#), #"a \"b\" \$c \`d\` \\e f"#)
        XCTAssertEqual(Escaping().escape("a b"), "a b")
        XCTAssertEqual(Escaping([.spaces, .semicolons]).escape("a b;c"), #"a\ b\;c"#)
    }

    func testTemplateRendersQueryAndVariables() {
        let out = Template.render("open {var:url}?q={query}", query: "a b", variables: ["url": "x"])
        XCTAssertEqual(out, "open x?q=a b")
        let encoded = Template.render("https://s?q={query}", query: "a&b c/d", transform: Template.urlEncode)
        XCTAssertEqual(encoded, "https://s?q=a%26b%20c%2Fd")
    }

    func testScriptFilterOutputParsing() throws {
        let json = """
        noise before
        {"variables":{"top":"1"},"items":[
          {"title":"todo","subtitle":"s","arg":"/x/todo","icon":{"path":"i.png"},"variables":{"v":"2"}},
          {"title":"bad","valid":false,"autocomplete":"more"},
          {"title":"multi","arg":["a","b"],"icon":{"type":"fileicon","path":"/Applications"}}
        ]}
        """
        let out = try XCTUnwrap(ScriptFilterOutput.parse(json, relativeTo: URL(fileURLWithPath: "/wf")))
        XCTAssertEqual(out.variables, ["top": "1"])
        XCTAssertEqual(out.items.count, 3)
        XCTAssertEqual(out.items[0].arg, "/x/todo")
        XCTAssertEqual(out.items[0].icon, .file("/wf/i.png"))
        XCTAssertEqual(out.items[0].variables, ["v": "2"])
        XCTAssertFalse(out.items[1].valid)
        XCTAssertEqual(out.items[1].autocomplete, "more")
        XCTAssertEqual(out.items[2].arg, "a\tb")
        XCTAssertEqual(out.items[2].icon, .fileIcon("/Applications"))
        XCTAssertNil(ScriptFilterOutput.parse("not json", relativeTo: URL(fileURLWithPath: "/")))
    }

    func testAlfredSearchShim() {
        let script = #"osascript -e 'tell application id "com.runningwithcrayons.Alfred" to search "zzawsvpn "'"#
        XCTAssertEqual(Engine.alfredSearchQuery(in: script), "zzawsvpn ")
        XCTAssertEqual(Engine.alfredSearchQuery(in: #"tell application "Alfred 5" to search "x""#), "x")
        XCTAssertNil(Engine.alfredSearchQuery(in: "echo hello"))
    }

    func testKeywordArgumentSplitting() {
        XCTAssertEqual(Engine.argument(of: "co tod", keyword: "co", withSpace: true), "tod")
        XCTAssertEqual(Engine.argument(of: "CO ", keyword: "co", withSpace: true), "")
        XCTAssertNil(Engine.argument(of: "co", keyword: "co", withSpace: true))
        XCTAssertNil(Engine.argument(of: "cot", keyword: "co", withSpace: true))
        XCTAssertEqual(Engine.argument(of: "end", keyword: "end", withSpace: false), "")
        XCTAssertEqual(Engine.argument(of: "endx", keyword: "end", withSpace: false), "x")
    }

    func testURLDetection() {
        XCTAssertEqual(Engine.urlFromQuery("github.com/apple")?.absoluteString, "https://github.com/apple")
        XCTAssertEqual(Engine.urlFromQuery("http://localhost:3000")?.absoluteString, "http://localhost:3000")
        XCTAssertEqual(Engine.urlFromQuery("localhost:3000")?.absoluteString, "http://localhost:3000")
        XCTAssertEqual(Engine.urlFromQuery("192.168.0.1/admin")?.absoluteString, "http://192.168.0.1/admin")
        XCTAssertEqual(Engine.urlFromQuery("google.com?q=x")?.absoluteString, "https://google.com?q=x")
        XCTAssertNil(Engine.urlFromQuery("2.5"))
        XCTAssertNil(Engine.urlFromQuery("hello world"))
        XCTAssertNil(Engine.urlFromQuery("todo"))
    }

    func testConditionModes() {
        let id: (String) -> String = { $0 }
        func check(_ mode: Int, _ input: String, _ match: String, cs: Bool = false) -> Bool {
            Engine.conditionMatches(
                ["inputstring": input, "matchstring": match, "matchmode": mode, "matchcasesensitive": cs], render: id
            )
        }
        XCTAssertTrue(check(0, "Bitwarden", "bitwarden"))
        XCTAssertFalse(check(0, "Bitwarden", "bitwarden", cs: true))
        XCTAssertTrue(check(1, "a", "b"))
        XCTAssertTrue(check(4, "server-12", #"^server-\d+$"#))
        XCTAssertTrue(check(5, "hello world", "lo w"))
    }
}

final class ScriptRunnerTests: XCTestCase {
    func testBackgroundChildDoesNotBlockResult() async throws {
        let start = Date()
        let result = try await ScriptRunner.run(
            ScriptSpec(type: 0, script: "echo hi; sleep 3 &"), argument: "",
            directory: FileManager.default.temporaryDirectory, environment: ProcessInfo.processInfo.environment
        )
        XCTAssertEqual(result.stdout, "hi\n")
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.5)
    }

    func testLargeOutputOnBothPipes() async throws {
        let result = try await ScriptRunner.run(
            ScriptSpec(type: 0, script: "head -c 200000 /dev/zero | tr '\\\\0' a; head -c 200000 /dev/zero | tr '\\\\0' b >&2"),
            argument: "", directory: FileManager.default.temporaryDirectory, environment: ProcessInfo.processInfo.environment
        )
        XCTAssertEqual(result.stdout.count, 200_000)
        XCTAssertEqual(result.stderr.count, 200_000)
    }

    func testArgumentAndQuerySubstitution() async throws {
        let env = ProcessInfo.processInfo.environment
        let dir = FileManager.default.temporaryDirectory
        let argv = try await ScriptRunner.run(ScriptSpec(type: 5, script: "printf %s \"$1\""), argument: "a b", directory: dir, environment: env)
        XCTAssertEqual(argv.stdout, "a b")
        let sub = try await ScriptRunner.run(
            ScriptSpec(type: 0, script: "printf %s \"{query}\"", argumentMode: 0, escaping: .shellDefault),
            argument: #"x "$HOME" `y`"#, directory: dir, environment: env
        )
        XCTAssertEqual(sub.stdout, #"x "$HOME" `y`"#)
    }
}
