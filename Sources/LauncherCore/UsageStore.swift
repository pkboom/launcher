import Foundation

/// Remembers which result was picked for each query, so picked results rank first next time, as in Alfred.
public struct UsageStore: Sendable {
    /// Picks per query, keyed by lowercased query, then result ID.
    public private(set) var counts: [String: [String: Int]] = [:]
    public let fileURL: URL?

    public init(fileURL: URL?) {
        self.fileURL = fileURL
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode([String: [String: Int]].self, from: data) {
            counts = saved
        }
    }

    public mutating func record(query: String, resultID: String) {
        let key = Self.key(query)
        guard !key.isEmpty else { return }
        counts[key, default: [:]][resultID, default: 0] += 1
        save()
    }

    /// `items` with the most-picked ones for `query` first. Ties keep their order.
    public func ranked(_ items: [ResultItem], for query: String) -> [ResultItem] {
        guard let picks = counts[Self.key(query)], !picks.isEmpty else { return items }
        return items.enumerated()
            .sorted { a, b in
                let ca = picks[a.element.id] ?? 0, cb = picks[b.element.id] ?? 0
                return ca != cb ? ca > cb : a.offset < b.offset
            }
            .map(\.element)
    }

    private static func key(_ query: String) -> String {
        query.trimmingCharacters(in: .whitespaces).lowercased()
    }

    private func save() {
        guard let fileURL, let data = try? JSONEncoder().encode(counts) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }
}
