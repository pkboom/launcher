import Foundation

public enum ConnectionOutput: Hashable, Sendable {
    case main
    case condition(uid: String)

    public init(plistValue: String?) {
        self = plistValue.map { .condition(uid: $0) } ?? .main
    }

    public var plistValue: String? {
        switch self {
        case .main: nil
        case .condition(let uid): uid
        }
    }
}

public struct Connection: Sendable, Equatable {
    public let destination: String
    public let sourceOutput: ConnectionOutput
}

public enum ConditionMatchMode: Int, CaseIterable, Sendable {
    case equal = 0, notEqual, greaterThan, lessThan, regex, contains, hasPrefix, hasSuffix

    public init(condition: [String: Any]) {
        self = (condition["matchmode"] as? NSNumber).flatMap { Self(rawValue: $0.intValue) } ?? .equal
    }

    public var symbol: String {
        switch self {
        case .equal: "="
        case .notEqual: "≠"
        case .greaterThan: ">"
        case .lessThan: "<"
        case .regex: "~"
        case .contains: "∋"
        case .hasPrefix: "^"
        case .hasSuffix: "$"
        }
    }

    public var label: String {
        switch self {
        case .equal: "is equal to"
        case .notEqual: "is not equal to"
        case .greaterThan: "is greater than"
        case .lessThan: "is less than"
        case .regex: "matches regex"
        case .contains: "contains"
        case .hasPrefix: "begins with"
        case .hasSuffix: "ends with"
        }
    }
}

/// One node of an Alfred workflow graph, read from `info.plist`.
public struct WorkflowObject: @unchecked Sendable {
    public enum Kind: Equatable, Sendable {
        case keyword, listFilter, scriptFilter
        case conditional, argument
        case script, openURL, terminal, notification
        case other(String)

        public init(type: String) {
            switch type {
            case "alfred.workflow.input.keyword": self = .keyword
            case "alfred.workflow.input.listfilter": self = .listFilter
            case "alfred.workflow.input.scriptfilter": self = .scriptFilter
            case "alfred.workflow.utility.conditional": self = .conditional
            case "alfred.workflow.utility.argument": self = .argument
            case "alfred.workflow.action.script": self = .script
            case "alfred.workflow.action.openurl": self = .openURL
            case "alfred.workflow.action.terminalcommand": self = .terminal
            case "alfred.workflow.output.notification": self = .notification
            default: self = .other(type)
            }
        }
    }

    public let uid: String
    public let type: String
    public let config: [String: Any]

    public var kind: Kind { Kind(type: type) }

    public var isInput: Bool { [.keyword, .listFilter, .scriptFilter].contains(kind) }

    public func string(_ key: String) -> String { config[key] as? String ?? "" }
    public func int(_ key: String, default value: Int = 0) -> Int {
        (config[key] as? NSNumber)?.intValue ?? value
    }
    public func bool(_ key: String, default value: Bool = false) -> Bool {
        (config[key] as? NSNumber)?.boolValue ?? value
    }

    public var keyword: String { string("keyword") }
    public var withSpace: Bool { bool("withspace", default: true) }
    /// 0 = argument required, 1 = optional, 2 = no argument.
    public var argumentType: Int { int("argumenttype") }
    /// A Conditional's rules, in match order.
    public var conditions: [[String: Any]] { config["conditions"] as? [[String: Any]] ?? [] }
    /// A Conditional's label for the output taken when no rule matches.
    public var elseLabel: String { string("elselabel").isEmpty ? "else" : string("elselabel") }
}

/// An Alfred workflow folder (`info.plist` plus scripts).
public struct Workflow: @unchecked Sendable, Identifiable {
    public let id: String
    public let name: String
    public let directory: URL
    public let disabled: Bool
    public let variables: [String: String]
    public let objects: [String: WorkflowObject]
    public let connections: [String: [Connection]]
    /// Input objects with a keyword, in a stable order.
    public let keywordInputs: [WorkflowObject]

    public enum LoadError: Error { case unreadable(URL) }

    public static func load(from directory: URL) throws -> Workflow {
        let doc = try WorkflowDocument.load(from: directory)
        let objects = Dictionary(doc.objects.map { ($0.uid, $0) }, uniquingKeysWith: { $1 })
        let inputs = objects.values
            .filter { $0.isInput && !$0.keyword.isEmpty }
            .sorted { ($0.keyword, $0.uid) < ($1.keyword, $1.uid) }

        return Workflow(
            id: doc.bundleID.isEmpty ? directory.lastPathComponent : doc.bundleID,
            name: doc.name,
            directory: directory,
            disabled: doc.disabled,
            variables: doc.variables,
            objects: objects,
            connections: doc.connections,
            keywordInputs: inputs
        )
    }

    /// Workflow folders (those holding an `info.plist`) directly inside `directory`, sorted by path.
    public static func folders(in directory: URL) -> [URL] {
        let fm = FileManager.default
        let children = (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return children
            .filter { fm.fileExists(atPath: $0.appendingPathComponent("info.plist").path) }
            .sorted { $0.path < $1.path }
    }

    /// Loads every enabled workflow folder found directly inside `directories`. The first folder with a given ID wins.
    public static func loadAll(from directories: [URL]) -> [Workflow] {
        var seen = Set<String>()
        return directories.flatMap(folders(in:)).compactMap { folder in
            guard let wf = try? load(from: folder), !wf.disabled, seen.insert(wf.id).inserted else { return nil }
            return wf
        }
    }

    /// The icon for an object: `<uid>.png` if present, else the workflow's `icon.png`.
    public func iconPath(for uid: String? = nil) -> String? {
        Self.iconPath(in: directory, for: uid)
    }

    public static func iconPath(in directory: URL, for uid: String? = nil) -> String? {
        let fm = FileManager.default
        if let uid {
            let own = directory.appendingPathComponent("\(uid).png").path
            if fm.fileExists(atPath: own) { return own }
        }
        let main = directory.appendingPathComponent("icon.png").path
        return fm.fileExists(atPath: main) ? main : nil
    }

    public func icon(for uid: String? = nil) -> ResultItem.Icon {
        Self.icon(in: directory, for: uid)
    }

    public static func icon(in directory: URL, for uid: String? = nil) -> ResultItem.Icon {
        iconPath(in: directory, for: uid).map(ResultItem.Icon.file) ?? .symbol("gearshape.2")
    }
}

extension URL {
    func resolving(_ path: String) -> String {
        let expanded = (path as NSString).expandingTildeInPath
        return expanded.hasPrefix("/") ? expanded : appendingPathComponent(expanded).path
    }
}

/// One entry of a List Filter's static item list.
public struct ListFilterItem: Equatable, Sendable {
    public var title: String
    public var subtitle: String
    public var arg: String

    public static func items(of object: WorkflowObject) -> [ListFilterItem] {
        guard let data = object.string("items").data(using: .utf8),
              let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else { return [] }
        return array.map { d in
            let title = d["title"] as? String ?? ""
            return ListFilterItem(
                title: title,
                subtitle: d["subtitle"] as? String ?? "",
                arg: d["arg"].map { "\($0)" } ?? title
            )
        }
    }
}
