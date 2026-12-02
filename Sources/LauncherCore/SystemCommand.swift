import Foundation

/// Alfred's built-in system commands. Only "shutdown" for now.
public enum SystemCommand: String, CaseIterable, Sendable {
    case shutDown

    public var keyword: String { "shutdown" }
    public var title: String { "Shut Down" }
    public var symbol: String { "power" }

    /// Commands whose keyword or title starts with `query`, like "sh" → Shut Down.
    public static func matching(_ query: String) -> [SystemCommand] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return [] }
        return allCases.filter { command in
            command.keyword.hasPrefix(q) || command.title.lowercased().split(separator: " ").contains { $0.hasPrefix(q) }
        }
    }
}
