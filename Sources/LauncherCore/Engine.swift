import Foundation

/// A workflow input (List Filter or Script Filter) that a running flow opened in the launcher.
public struct InputContext: Equatable, Sendable {
    public var workflowID: String
    public var uid: String
    public var title: String
    public var icon: ResultItem.Icon
    public var variables: [String: String]
    public var initialQuery: String
}

/// What the UI needs to do on the engine's behalf.
@MainActor
public protocol EngineHost: AnyObject {
    /// Show the launcher filtered to a workflow input.
    func presentInput(_ context: InputContext)
    /// Show the launcher with this query (Alfred's "search" AppleScript command).
    func search(_ query: String)
}

/// Turns queries into results and runs Alfred-format workflows.
@MainActor
public final class Engine {
    public enum Outcome: Equatable {
        case setQuery(String)
        case hide
        case none
    }

    public private(set) var config: Config
    public private(set) var workflows: [Workflow] = []
    private var workflowsByID: [String: Workflow] = [:]
    public weak var host: EngineHost?
    public let system: SystemActions
    /// PATH given to scripts.
    public var path = ScriptRunner.fallbackPATH
    /// Folder for `alfred_workflow_data` and `alfred_workflow_cache`.
    public let supportDirectory: URL
    public var appFolders = AppIndex.defaultFolders { didSet { appsScannedAt = nil } }
    private var apps = AppIndex()
    private var appsScannedAt: Date?
    private let appRescanInterval: TimeInterval = 30
    private var usage: UsageStore
    /// Called with stderr and failures from workflow scripts.
    public var log: (String) -> Void = { NSLog("%@", $0) }

    public init(config: Config, system: SystemActions, supportDirectory: URL? = nil) {
        self.config = config
        self.system = system
        self.supportDirectory = supportDirectory ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Launcher")
        usage = UsageStore(fileURL: self.supportDirectory.appendingPathComponent("usage.json"))
    }

    /// Replaces the config without re-reading workflow folders.
    public func setConfig(_ config: Config) {
        self.config = config
    }

    public func update(config: Config) {
        self.config = config
        reloadWorkflows()
    }

    public func reloadWorkflows() {
        workflows = Workflow.loadAll(from: config.workflowURLs)
        workflowsByID = Dictionary(workflows.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    public func workflow(id: String) -> Workflow? { workflowsByID[id] }

    public func results(for query: String, context: InputContext? = nil) async -> [ResultItem] {
        if let context {
            guard let wf = workflowsByID[context.workflowID], let object = wf.objects[context.uid] else { return [] }
            return await inputResults(wf, object, argument: query, variables: wf.variables.merging(context.variables) { $1 })
        }
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        if let keywordItems = await keywordResults(for: query) { return keywordItems }
        if let calculation = calculatorItem(for: query) { return [calculation] }
        let completions = completionResults(for: query)
        return completions.isEmpty ? fallbackResults(for: query) : usage.ranked(completions, for: query)
    }

    private func keywordResults(for query: String) async -> [ResultItem]? {
        var active: [ResultItem] = []
        var matchedKeyword = false
        for wf in workflows {
            for object in wf.keywordInputs {
                guard let arg = Self.argument(of: query, keyword: object.keyword, withSpace: object.withSpace)
                else { continue }
                if object.kind == .keyword && object.argumentType == 2 && !arg.isEmpty { continue }
                matchedKeyword = true
                active += await inputResults(wf, object, argument: arg, variables: wf.variables)
                if Task.isCancelled { return [] }
            }
        }
        for search in config.webSearches where search.enabled && search.takesQuery {
            guard let arg = Self.argument(of: query, keyword: search.keyword, withSpace: true) else { continue }
            matchedKeyword = true
            active.append(webSearchItem(search, query: arg))
        }
        return matchedKeyword ? active : nil
    }

    private func completionResults(for query: String) -> [ResultItem] {
        var partial: [(keyword: String, item: ResultItem)] = []
        let lower = query.lowercased()
        if !query.contains(" ") {
            for wf in workflows {
                for object in wf.keywordInputs where object.keyword.lowercased().hasPrefix(lower) {
                    partial.append((object.keyword, keywordSuggestion(wf, object)))
                }
            }
            for search in config.webSearches where search.enabled && search.keyword.lowercased().hasPrefix(lower) {
                partial.append((search.keyword, webSearchSuggestion(search)))
            }
        }
        partial.sort { ($0.keyword.count, $0.keyword) < ($1.keyword.count, $1.keyword) }
        var items = partial.map(\.item)
        if let url = Self.urlFromQuery(query) {
            items.insert(ResultItem(
                id: "url", title: "Open \(url.absoluteString)", subtitle: "Open in your default browser",
                icon: .symbol("globe"), action: .openURL(url)
            ), at: 0)
        }
        return appResults(for: query) + systemResults(for: query) + items
    }

    private func systemResults(for query: String) -> [ResultItem] {
        guard !query.contains(" ") else { return [] }
        return SystemCommand.matching(query).map { command in
            ResultItem(
                id: "system:\(command.rawValue)", title: command.title, subtitle: "System · \(command.keyword)",
                icon: .symbol(command.symbol), action: .system(command), autocomplete: command.keyword
            )
        }
    }

    private func fallbackResults(for query: String) -> [ResultItem] {
        config.webSearches.filter(\.fallback).map { webSearchItem($0, query: query) }
    }

    private func appResults(for query: String) -> [ResultItem] {
        if appsScannedAt.map({ Date().timeIntervalSince($0) > appRescanInterval }) ?? true {
            apps = AppIndex.scan(appFolders)
            appsScannedAt = Date()
        }
        return apps.search(query).map { app in
            ResultItem(
                id: "app:\(app.path)", title: app.name, subtitle: app.path, icon: .fileIcon(app.path),
                action: .openURL(URL(fileURLWithPath: app.path))
            )
        }
    }

    nonisolated static func argument(of query: String, keyword: String, withSpace: Bool) -> String? {
        let q = query.lowercased(), k = keyword.lowercased()
        if withSpace {
            guard q.hasPrefix(k + " ") else { return nil }
            return String(query.dropFirst(keyword.count + 1))
        }
        guard q.hasPrefix(k) else { return nil }
        return String(query.dropFirst(keyword.count).drop(while: { $0 == " " }))
    }

    nonisolated static func urlFromQuery(_ query: String) -> URL? {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, !q.contains(" ") else { return nil }
        if q.range(of: #"^[a-zA-Z][a-zA-Z0-9+.-]*://\S+$"#, options: .regularExpression) != nil {
            return URL(string: q)
        }
        let plainHTTPHost = #"^(localhost|\d{1,3}(\.\d{1,3}){3})(:\d+)?(/\S*)?$"#
        if q.range(of: plainHTTPHost, options: .regularExpression) != nil { return URL(string: "http://\(q)") }
        let domain = #"^([a-zA-Z0-9-]+\.)+[a-zA-Z]{2,}(:\d+)?([/?#]\S*)?$"#
        guard q.range(of: domain, options: .regularExpression) != nil else { return nil }
        return URL(string: "https://\(q)")
    }

    private func calculatorItem(for query: String) -> ResultItem? {
        guard let result = Calculator.evaluate(query) else { return nil }
        return ResultItem(
            id: "calc", title: result, subtitle: "\(query.trimmingCharacters(in: .whitespaces)) · Press Return to copy",
            icon: .symbol("equal.square"), action: .copy(result), autocomplete: "=\(result)"
        )
    }

    private func keywordSuggestion(_ wf: Workflow, _ object: WorkflowObject) -> ResultItem {
        let title = [object.string("title"), object.string("text"), wf.name].first { !$0.isEmpty } ?? wf.name
        let subtitle = object.string("subtext").isEmpty ? "\(wf.name) · \(object.keyword)" : object.string("subtext")
        let completion = object.keyword + (object.withSpace ? " " : "")
        let action: ResultItem.Action = object.kind == .keyword && object.argumentType == 2
            ? .runFlow(workflowID: wf.id, fromUID: object.uid, arg: "", variables: [:])
            : .autocomplete(completion)
        return ResultItem(
            id: "\(wf.id)/\(object.uid)/kw", title: title, subtitle: subtitle,
            icon: wf.icon(for: object.uid), action: action, autocomplete: completion
        )
    }

    private func inputResults(
        _ wf: Workflow, _ object: WorkflowObject, argument: String, variables: [String: String]
    ) async -> [ResultItem] {
        let icon = wf.icon(for: object.uid)
        switch object.kind {
        case .keyword:
            let title = Template.render(object.string("text").isEmpty ? wf.name : object.string("text"), query: argument)
            let ready = object.argumentType != 0 || !argument.isEmpty
            return [ResultItem(
                id: "\(wf.id)/\(object.uid)", title: title, subtitle: object.string("subtext"), icon: icon,
                action: ready ? .runFlow(workflowID: wf.id, fromUID: object.uid, arg: argument, variables: variables) : .none
            )]

        case .listFilter:
            let items = Matcher.filter(
                ListFilterItem.items(of: object), query: argument, keepOrder: object.bool("fixedorder")
            ) { $0.title }
            return items.enumerated().map { index, item in
                ResultItem(
                    id: "\(wf.id)/\(object.uid)/\(index)", title: item.title, subtitle: item.subtitle, icon: icon,
                    action: .runFlow(workflowID: wf.id, fromUID: object.uid, arg: item.arg, variables: variables),
                    autocomplete: object.keyword.isEmpty ? item.title : "\(object.keyword) \(item.title)"
                )
            }

        case .scriptFilter:
            let spec = ScriptSpec(object: object)
            guard let result = try? await ScriptRunner.run(
                spec, argument: argument, directory: wf.directory, environment: environment(for: wf, variables: variables)
            ) else { return [] }
            if !result.stderr.isEmpty { log("[\(wf.name)] \(result.stderr)") }
            guard let output = ScriptFilterOutput.parse(result.stdout, relativeTo: wf.directory) else {
                log("[\(wf.name)] script filter returned no JSON: \(result.stdout.prefix(200))")
                return []
            }
            let shared = variables.merging(output.variables) { $1 }
            return output.items.enumerated().map { index, item in
                let action: ResultItem.Action
                if item.valid {
                    action = .runFlow(
                        workflowID: wf.id, fromUID: object.uid, arg: item.arg ?? item.title,
                        variables: shared.merging(item.variables) { $1 }
                    )
                } else if let completion = item.autocomplete {
                    action = .autocomplete(object.keyword.isEmpty ? completion : "\(object.keyword) \(completion)")
                } else {
                    action = .none
                }
                return ResultItem(
                    id: "\(wf.id)/\(object.uid)/\(index)", title: item.title, subtitle: item.subtitle,
                    icon: item.icon ?? icon, action: action,
                    autocomplete: item.autocomplete.map { object.keyword.isEmpty ? $0 : "\(object.keyword) \($0)" }
                )
            }

        default:
            return []
        }
    }

    private func webSearchItem(_ search: WebSearch, query: String) -> ResultItem {
        let url = URL(string: search.url.replacingOccurrences(of: "{query}", with: Template.urlEncode(query)))
        let action: ResultItem.Action =
            if let url, !query.isEmpty { .openURL(url, submit: search.autoSubmit ? query : nil) } else { .none }
        return ResultItem(
            id: "web/\(search.keyword)", title: displayTitle(search),
            icon: search.resultIcon,
            action: action,
            autocomplete: "\(search.keyword) \(query)"
        )
    }

    private func webSearchSuggestion(_ search: WebSearch) -> ResultItem {
        let action: ResultItem.Action = search.takesQuery
            ? .autocomplete("\(search.keyword) ")
            : URL(string: search.url).map { .openURL($0) } ?? .none
        return ResultItem(
            id: "web/\(search.keyword)/kw", title: displayTitle(search), subtitle: "\(search.keyword) · \(search.url)",
            icon: search.resultIcon, action: action,
            autocomplete: search.takesQuery ? "\(search.keyword) " : nil
        )
    }

    private func displayTitle(_ search: WebSearch) -> String {
        guard search.title.contains("{query}") else { return search.takesQuery ? "Search \(search.title)" : search.title }
        return ["'{query}'", "\"{query}\"", "{query}"]
            .reduce(search.title) { $0.replacingOccurrences(of: $1, with: "") }
            .collapsingWhitespace
    }

    /// Performs a result. Returns what the UI should do now, plus the task running any workflow.
    /// Pass the top-level `query` the result came from to rank it higher for that query next time.
    @discardableResult
    public func perform(_ item: ResultItem, query: String? = nil) -> (Outcome, Task<Void, Never>?) {
        switch item.action {
        case .autocomplete, .none: break
        default: if let query { usage.record(query: query, resultID: item.id) }
        }
        switch item.action {
        case .autocomplete(let text):
            return (.setQuery(text), nil)
        case let .openURL(url, submit):
            system.open(url, submit: submit)
            return (.hide, nil)
        case .copy(let text):
            system.copy(text)
            return (.hide, nil)
        case .system(let command):
            system.run(command)
            return (.hide, nil)
        case let .runFlow(workflowID, uid, arg, variables):
            guard let wf = workflowsByID[workflowID] else { return (.none, nil) }
            let task = Task { await self.follow(wf, from: uid, arg: arg, variables: wf.variables.merging(variables) { $1 }) }
            return (.hide, task)
        case .none:
            return (.none, nil)
        }
    }

    func follow(_ wf: Workflow, from uid: String, output: ConnectionOutput = .main, arg: String, variables: [String: String]) async {
        let next = (wf.connections[uid] ?? []).filter { $0.sourceOutput == output }
        await withTaskGroup(of: Void.self) { group in
            for connection in next {
                group.addTask { await self.execute(wf, uid: connection.destination, arg: arg, variables: variables) }
            }
        }
    }

    private func execute(_ wf: Workflow, uid: String, arg: String, variables: [String: String]) async {
        guard let object = wf.objects[uid] else { return }
        func render(_ text: String) -> String { Template.render(text, query: arg, variables: variables) }

        switch object.kind {
        case .conditional:
            let conditions = object.config["conditions"] as? [[String: Any]] ?? []
            let matched = conditions.first { Self.conditionMatches($0, render: render) }
            await follow(wf, from: uid, output: ConnectionOutput(plistValue: matched?["uid"] as? String), arg: arg, variables: variables)

        case .argument:
            let newArg = object.bool("passthroughargument") ? arg : render(object.string("argument"))
            let extra = (object.config["variables"] as? [String: Any] ?? [:]).mapValues { render("\($0)") }
            await follow(wf, from: uid, arg: newArg, variables: variables.merging(extra) { $1 })

        case .script:
            let spec = ScriptSpec(object: object)
            if let query = Self.alfredSearchQuery(in: spec.script) {
                host?.search(render(query))
                return
            }
            do {
                let result = try await ScriptRunner.run(
                    spec, argument: arg, directory: wf.directory, environment: environment(for: wf, variables: variables)
                )
                if !result.stderr.isEmpty { log("[\(wf.name)] \(result.stderr)") }
                let output = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                await follow(wf, from: uid, arg: output, variables: variables)
            } catch {
                log("[\(wf.name)] script failed: \(error)")
            }

        case .openURL:
            let encode = !object.bool("skipqueryencode")
            let text = Template.render(object.string("url"), query: arg, variables: variables) {
                encode ? Template.urlEncode($0) : $0
            }
            if let url = URL(string: text) { system.open(url) } else { log("[\(wf.name)] bad URL: \(text)") }
            await follow(wf, from: uid, arg: arg, variables: variables)

        case .terminal:
            let escaped = Escaping(rawValue: object.int("escaping")).escape(arg)
            let command = Template.render(object.string("script"), query: escaped, variables: variables)
            system.runInTerminal(command, app: config.terminal)
            await follow(wf, from: uid, arg: arg, variables: variables)

        case .notification:
            if !(object.bool("onlyshowifquerypopulated") && arg.isEmpty) {
                system.notify(title: render(object.string("title")), text: render(object.string("text")))
            }
            await follow(wf, from: uid, arg: arg, variables: variables)

        case .listFilter, .scriptFilter:
            host?.presentInput(InputContext(
                workflowID: wf.id, uid: uid, title: wf.name, icon: wf.icon(for: uid), variables: variables, initialQuery: arg
            ))

        case .keyword, .other:
            log("[\(wf.name)] unsupported object \(object.type)")
        }
    }

    nonisolated static func conditionMatches(_ condition: [String: Any], render: (String) -> String) -> Bool {
        let inputTemplate = condition["inputstring"] as? String ?? ""
        var input = render(inputTemplate.isEmpty ? "{query}" : inputTemplate)
        var match = render(condition["matchstring"] as? String ?? "")
        let caseSensitive = condition["matchcasesensitive"] as? Bool ?? false
        let mode = ConditionMatchMode(condition: condition)
        if !caseSensitive && mode != .regex { input = input.lowercased(); match = match.lowercased() }
        switch mode {
        case .regex:
            let options: String.CompareOptions = caseSensitive ? .regularExpression : [.regularExpression, .caseInsensitive]
            return input.range(of: match, options: options) != nil
        case .equal: return input == match
        case .notEqual: return input != match
        case .greaterThan: return (Double(input) ?? 0) > (Double(match) ?? 0)
        case .lessThan: return (Double(input) ?? 0) < (Double(match) ?? 0)
        case .contains: return input.contains(match)
        case .hasPrefix: return input.hasPrefix(match)
        case .hasSuffix: return input.hasSuffix(match)
        }
    }

    nonisolated static func alfredSearchQuery(in script: String) -> String? {
        let pattern = #"tell application (?:id )?"(?:com\.runningwithcrayons\.Alfred|Alfred(?: \d)?)" to search "((?:[^"\\]|\\.)*)""#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: script, range: NSRange(script.startIndex..., in: script)),
              let range = Range(match.range(at: 1), in: script)
        else { return nil }
        return script[range].replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\")
    }

    func environment(for wf: Workflow, variables: [String: String]) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = path
        let data = supportDirectory.appendingPathComponent("Workflow Data/\(wf.id)")
        let cache = supportDirectory.appendingPathComponent("Workflow Cache/\(wf.id)")
        for dir in [data, cache] { try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        env["alfred_workflow_bundleid"] = wf.id
        env["alfred_workflow_uid"] = wf.directory.lastPathComponent
        env["alfred_workflow_name"] = wf.name
        env["alfred_workflow_data"] = data.path
        env["alfred_workflow_cache"] = cache.path
        env["alfred_preferences"] = wf.directory.deletingLastPathComponent().deletingLastPathComponent().path
        env["alfred_version"] = "5.5"
        env["alfred_version_build"] = "2257"
        env["alfred_debug"] = nil
        for (key, value) in variables { env[key] = value }
        return env
    }
}
