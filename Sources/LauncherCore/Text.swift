import Foundation

/// Fuzzy matching used by list filters.
public enum Matcher {
    /// Returns a score for `text` against `query`, or nil when it doesn't match.
    /// Higher is better. An empty query matches everything with score 0.
    public static func score(_ text: String, query: String) -> Int? {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        if q.isEmpty { return 0 }
        let t = text.lowercased()
        if t == q { return 1000 }
        if t.hasPrefix(q) { return 800 - t.count }
        if t.contains(q) { return 500 - t.count }
        var index = t.startIndex
        var gaps = 0
        for c in q {
            guard let found = t[index...].firstIndex(of: c) else { return nil }
            gaps += t.distance(from: index, to: found)
            index = t.index(after: found)
        }
        return 200 - gaps
    }

    /// Keeps matching items. Sorts by score unless `keepOrder` is set.
    public static func filter<T>(
        _ items: [T], query: String, keepOrder: Bool = false, key: (T) -> String
    ) -> [T] {
        let scored = items.enumerated().compactMap { offset, item in
            score(key(item), query: query).map { (offset, $0, item) }
        }
        if keepOrder { return scored.map(\.2) }
        return scored.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }.map(\.2)
    }
}

/// Alfred's "escaping" bit mask for `{query}` substitution inside scripts.
public enum Escaping {
    private static let table: [(bit: Int, chars: Set<Character>)] = [
        (1, [" "]),
        (2, ["`"]),
        (4, ["\""]),
        (8, ["(", ")", "[", "]", "{", "}"]),
        (16, [";"]),
        (32, ["$"]),
        (128, ["'"]),
    ]

    public static func escape(_ text: String, mask: Int) -> String {
        guard mask != 0 else { return text }
        var out = ""
        for c in text {
            if c == "\\" {
                out += mask & 64 != 0 ? "\\\\" : "\\"
            } else if table.contains(where: { mask & $0.bit != 0 && $0.chars.contains(c) }) {
                out += "\\\(c)"
            } else {
                out.append(c)
            }
        }
        return out
    }
}

/// `{query}` and `{var:name}` substitution.
public enum Template {
    private static let variablePattern = try! NSRegularExpression(pattern: #"\{var:([^}]+)\}"#)

    public static func render(
        _ template: String, query: String, variables: [String: String] = [:],
        transform: (String) -> String = { $0 }
    ) -> String {
        var out = template
        let ns = out as NSString
        let matches = variablePattern.matches(in: out, range: NSRange(location: 0, length: ns.length))
        for match in matches.reversed() {
            let name = ns.substring(with: match.range(at: 1))
            let value = transform(variables[name] ?? "")
            out = (out as NSString).replacingCharacters(in: match.range, with: value)
        }
        return out.replacingOccurrences(of: "{query}", with: transform(query))
    }

    /// Percent-encodes a value for use inside a URL query string.
    public static func urlEncode(_ value: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#/")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}
