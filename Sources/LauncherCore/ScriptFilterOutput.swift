import Foundation

/// Parsed Alfred Script Filter JSON (`{"items": [...]}`).
public struct ScriptFilterOutput: Equatable, Sendable {
    public struct Item: Equatable, Sendable {
        public var title: String
        public var subtitle: String
        public var arg: String?
        public var valid: Bool
        public var autocomplete: String?
        public var icon: ResultItem.Icon?
        public var variables: [String: String]
    }

    public var items: [Item]
    public var variables: [String: String]

    public static func parse(_ text: String, relativeTo directory: URL) -> ScriptFilterOutput? {
        // Tolerate log lines printed before the JSON.
        guard let start = text.firstIndex(of: "{"),
              let data = String(text[start...]).data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }

        let items = (root["items"] as? [[String: Any]] ?? []).map { d -> Item in
            Item(
                title: string(d["title"]) ?? "",
                subtitle: string(d["subtitle"]) ?? "",
                arg: argument(d["arg"]),
                valid: (d["valid"] as? Bool) ?? true,
                autocomplete: string(d["autocomplete"]),
                icon: icon(d["icon"], directory: directory),
                variables: stringMap(d["variables"])
            )
        }
        return ScriptFilterOutput(items: items, variables: stringMap(root["variables"]))
    }

    private static func string(_ value: Any?) -> String? {
        switch value {
        case let s as String: s
        case let n as NSNumber: n.stringValue
        default: nil
        }
    }

    private static func argument(_ value: Any?) -> String? {
        if let list = value as? [Any] { return list.compactMap(string).joined(separator: "\t") }
        return string(value)
    }

    private static func stringMap(_ value: Any?) -> [String: String] {
        (value as? [String: Any] ?? [:]).compactMapValues(string)
    }

    private static func icon(_ value: Any?, directory: URL) -> ResultItem.Icon? {
        guard let d = value as? [String: Any], let path = d["path"] as? String, !path.isEmpty else { return nil }
        let expanded = (path as NSString).expandingTildeInPath
        let absolute = expanded.hasPrefix("/") ? expanded : directory.appendingPathComponent(expanded).path
        return (d["type"] as? String) == "fileicon" ? .fileIcon(absolute) : .file(absolute)
    }
}
