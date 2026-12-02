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
    }

    public let uid: String
    public let type: String
    public let config: [String: Any]

    public var kind: Kind {
        switch type {
        case "alfred.workflow.input.keyword": .keyword
        case "alfred.workflow.input.listfilter": .listFilter
        case "alfred.workflow.input.scriptfilter": .scriptFilter
        case "alfred.workflow.utility.conditional": .conditional
        case "alfred.workflow.utility.argument": .argument
        case "alfred.workflow.action.script": .script
        case "alfred.workflow.action.openurl": .openURL
        case "alfred.workflow.action.terminalcommand": .terminal
        case "alfred.workflow.output.notification": .notification
        default: .other(type)
        }
    }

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
        let plistURL = directory.appendingPathComponent("info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { throw LoadError.unreadable(plistURL) }

        var objects: [String: WorkflowObject] = [:]
        for raw in plist["objects"] as? [[String: Any]] ?? [] {
            guard let uid = raw["uid"] as? String, let type = raw["type"] as? String else { continue }
            objects[uid] = WorkflowObject(uid: uid, type: type, config: raw["config"] as? [String: Any] ?? [:])
        }

        var connections: [String: [Connection]] = [:]
        for (source, list) in plist["connections"] as? [String: [[String: Any]]] ?? [:] {
            connections[source] = list.compactMap { c in
                guard let destination = c["destinationuid"] as? String else { return nil }
                return Connection(destination: destination, sourceOutput: ConnectionOutput(plistValue: c["sourceoutputuid"] as? String))
            }
        }

        let variables = (plist["variables"] as? [String: Any] ?? [:]).mapValues { "\($0)" }
        let bundleID = plist["bundleid"] as? String ?? ""
        let inputs = objects.values
            .filter { $0.isInput && !$0.keyword.isEmpty }
            .sorted { ($0.keyword, $0.uid) < ($1.keyword, $1.uid) }

        return Workflow(
            id: bundleID.isEmpty ? directory.lastPathComponent : bundleID,
            name: plist["name"] as? String ?? directory.lastPathComponent,
            directory: directory,
            disabled: plist["disabled"] as? Bool ?? false,
            variables: variables,
            objects: objects,
            connections: connections,
            keywordInputs: inputs
        )
    }

    /// Loads every workflow folder found directly inside `directories`.
    public static func loadAll(from directories: [URL]) -> [Workflow] {
        let fm = FileManager.default
        var result: [Workflow] = []
        var seen = Set<String>()
        for dir in directories {
            let children = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            for child in children.sorted(by: { $0.path < $1.path })
            where fm.fileExists(atPath: child.appendingPathComponent("info.plist").path) {
                guard let wf = try? load(from: child), !wf.disabled, seen.insert(wf.id).inserted else { continue }
                result.append(wf)
            }
        }
        return result
    }

    /// The icon for an object: `<uid>.png` if present, else the workflow's `icon.png`.
    public func iconPath(for uid: String? = nil) -> String? {
        let fm = FileManager.default
        if let uid {
            let own = directory.appendingPathComponent("\(uid).png").path
            if fm.fileExists(atPath: own) { return own }
        }
        let main = directory.appendingPathComponent("icon.png").path
        return fm.fileExists(atPath: main) ? main : nil
    }

    public func icon(for uid: String? = nil) -> ResultItem.Icon {
        iconPath(for: uid).map(ResultItem.Icon.file) ?? .symbol("gearshape.2")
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
