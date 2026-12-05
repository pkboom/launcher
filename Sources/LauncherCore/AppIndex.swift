import Foundation

public struct AppIndex: Sendable {
    public struct App: Equatable, Sendable {
        public var name: String
        public var path: String
    }

    public static let defaultFolders: [URL] = {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            "/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities",
            "/System/Library/CoreServices/Applications", "/System/Library/CoreServices/Finder.app",
        ].map { URL(fileURLWithPath: $0) } + [home.appendingPathComponent("Applications")]
    }()

    public private(set) var apps: [App] = []

    public init(apps: [App] = []) { self.apps = apps }

    /// Finds `.app` bundles in `folders` and one level of subfolders, like `/Applications/Adobe Photoshop/`,
    /// plus apps bundled inside them, like `Xcode.app/Contents/Applications/DeviceHub.app`.
    /// An `.app` URL in `folders` is added as an app, not searched.
    public static func scan(_ folders: [URL]) -> AppIndex {
        let fm = FileManager.default
        var seen = Set<String>()
        var apps: [App] = []
        func add(_ url: URL) {
            guard seen.insert(url.resolvingSymlinksInPath().path).inserted else { return }
            apps.append(App(name: url.deletingPathExtension().lastPathComponent, path: url.path))
            let bundled = url.appendingPathComponent("Contents/Applications")
            for inner in (try? fm.contentsOfDirectory(at: bundled, includingPropertiesForKeys: nil)) ?? []
            where inner.pathExtension == "app" {
                add(inner)
            }
        }
        for folder in folders {
            if folder.pathExtension == "app" {
                add(folder)
                continue
            }
            for url in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])) ?? [] {
                if url.pathExtension == "app" {
                    add(url)
                } else if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
                          !folders.contains(url) {
                    for inner in (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
                    where inner.pathExtension == "app" {
                        add(inner)
                    }
                }
            }
        }
        return AppIndex(apps: apps)
    }

    /// Apps whose name, or a word in it, starts with `query`. Best matches first.
    public func search(_ query: String) -> [App] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return [] }
        let scored: [(app: App, score: Int)] = apps.compactMap { app in
            Self.score(app.name, query: q).map { (app, $0) }
        }
        return scored.sorted { a, b in
            if a.score != b.score { return a.score > b.score }
            return a.app.name.localizedStandardCompare(b.app.name) == .orderedAscending
        }
        .map(\.app)
    }

    private enum Score {
        static let exactName = 1000, namePrefix = 800, wordPrefix = 600
    }

    private static func score(_ name: String, query: String) -> Int? {
        let lower = name.lowercased()
        if lower == query { return Score.exactName }
        if lower.hasPrefix(query) { return Score.namePrefix }
        // "device hub" finds "DeviceHub".
        let compactQuery = query.filter { $0 != " " }
        if compactQuery != query, lower.filter({ $0 != " " }).hasPrefix(compactQuery) { return Score.namePrefix }
        return wordStarts(name).contains { name[$0...].lowercased().hasPrefix(query) } ? Score.wordPrefix : nil
    }

    private static func wordStarts(_ name: String) -> [String.Index] {
        var starts: [String.Index] = []
        var previous: Character?
        for i in name.indices {
            let c = name[i]
            defer { previous = c }
            guard let p = previous else { continue }
            if " -._".contains(p) && !" -._".contains(c)
                || c.isUppercase && p.isLowercase
                || c.isNumber && p.isLetter
                || c.isLetter && p.isNumber {
                starts.append(i)
            }
        }
        return starts
    }
}
