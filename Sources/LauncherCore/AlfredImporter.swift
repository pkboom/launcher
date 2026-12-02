import Foundation

/// Builds a first-run config from an existing Alfred installation.
public struct AlfredImporter {
    /// `~/Library/Application Support/Alfred`, which holds `prefs.json`.
    public var supportDirectory: URL
    public var iTermInstalled: Bool
    /// Where adopted Alfred icons are copied.
    public var iconDirectory: URL = FaviconStore.directory

    public init(
        supportDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Alfred"),
        iTermInstalled: Bool = FileManager.default.fileExists(atPath: "/Applications/iTerm.app")
    ) {
        self.supportDirectory = supportDirectory
        self.iTermInstalled = iTermInstalled
    }

    /// Alfred's built-in web searches, by preference folder name.
    static let builtIns: [String: (title: String, url: String)] = [
        "google": ("Google", "https://www.google.com/search?q={query}"),
        "amazon": ("Amazon", "https://www.amazon.com/s?k={query}"),
        "maps": ("Google Maps", "https://www.google.com/maps/search/{query}"),
        "applemaps": ("Apple Maps", "maps://?q={query}"),
        "wiki": ("Wikipedia", "https://en.wikipedia.org/wiki/Special:Search?search={query}"),
        "youtube": ("YouTube", "https://www.youtube.com/results?search_query={query}"),
        "duckduckgo": ("DuckDuckGo", "https://duckduckgo.com/?q={query}"),
        "bing": ("Bing", "https://www.bing.com/search?q={query}"),
        "yahoo": ("Yahoo", "https://search.yahoo.com/search?p={query}"),
        "images": ("Google Images", "https://www.google.com/search?tbm=isch&q={query}"),
        "gmail": ("Gmail", "https://mail.google.com/mail/u/0/#search/{query}"),
        "imdb": ("IMDb", "https://www.imdb.com/find?q={query}"),
        "ebay": ("eBay", "https://www.ebay.com/sch/i.html?_nkw={query}"),
        "twitter": ("Twitter", "https://twitter.com/search?q={query}"),
        "gtranslate": ("Google Translate", "https://translate.google.com/?text={query}"),
        "wolfram": ("Wolfram Alpha", "https://www.wolframalpha.com/input/?i={query}"),
        "linkedin": ("LinkedIn", "https://www.linkedin.com/search/results/all/?keywords={query}"),
    ]

    /// Icon files Alfred ships for its built-in searches, by preference folder name.
    static let builtInIcons: [String: String] = [
        "google": "google", "images": "google", "amazon": "amazon", "maps": "googlemaps", "applemaps": "applemaps",
        "wiki": "wiki", "youtube": "youtube", "duckduckgo": "duckduckgo", "bing": "bing", "yahoo": "yahoo",
        "gmail": "gmail", "imdb": "imdb", "ebay": "ebay", "twitter": "twitter", "gtranslate": "googletranslate",
        "wolfram": "wolfram", "linkedin": "linkedin",
    ]

    /// Alfred's framework resources folder, which holds the built-in search icons.
    func alfredResources() -> URL? {
        let apps = (try? FileManager.default.contentsOfDirectory(atPath: "/Applications")) ?? []
        for app in apps.filter({ $0.hasPrefix("Alfred") && $0.hasSuffix(".app") }).sorted().reversed() {
            let dir = URL(fileURLWithPath: "/Applications/\(app)/Contents/Frameworks/Alfred Framework.framework/Versions/A/Resources")
            if FileManager.default.fileExists(atPath: dir.path) { return dir }
        }
        return nil
    }

    /// Alfred's icon for each web search URL template: custom icons first, then built-in icons.
    public func iconFiles() -> [String: URL] {
        guard let (root, _) = preferencesLocation() else { return [:] }
        let fm = FileManager.default
        var result: [String: URL] = [:]
        if let resources = alfredResources() {
            for (name, file) in Self.builtInIcons {
                guard let url = Self.builtIns[name]?.url else { continue }
                let icon = resources.appendingPathComponent("\(file).png")
                if fm.fileExists(atPath: icon.path) { result[url] = icon }
            }
        }
        let prefs = plist(root.appendingPathComponent("preferences/features/websearch/prefs.plist")) ?? [:]
        for (uid, raw) in prefs["customSites"] as? [String: [String: Any]] ?? [:] {
            guard let url = raw["url"] as? String else { continue }
            let icon = root.appendingPathComponent("resources/features.websearch.custom.\(uid).png")
            if fm.fileExists(atPath: icon.path) { result[url] = icon }
        }
        return result
    }

    /// Fills in Alfred's icon for searches that have no icon yet, copying each file into `iconDirectory`.
    /// Returns nil when nothing changed. An empty `icon` means "use the site's icon" and is left alone.
    public func adoptIcons(into config: Config) -> Config? {
        let icons = iconFiles()
        guard !icons.isEmpty else { return nil }
        var updated = config
        var changed = false
        try? FileManager.default.createDirectory(at: iconDirectory, withIntermediateDirectories: true)
        for i in updated.webSearches.indices where updated.webSearches[i].icon == nil {
            guard let source = icons[updated.webSearches[i].url] else { continue }
            let name = "alfred-" + updated.webSearches[i].keyword.map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined() + ".png"
            let destination = iconDirectory.appendingPathComponent(name)
            try? FileManager.default.removeItem(at: destination)
            guard (try? FileManager.default.copyItem(at: source, to: destination)) != nil else { continue }
            updated.webSearches[i].icon = destination.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
            changed = true
        }
        return changed ? updated : nil
    }

    /// The active `Alfred.alfredpreferences` folder and this Mac's local hash.
    public func preferencesLocation() -> (root: URL, localHash: String?)? {
        let prefsJSON = supportDirectory.appendingPathComponent("prefs.json")
        if let data = try? Data(contentsOf: prefsJSON),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let current = json["current"] as? String {
            let root = URL(fileURLWithPath: (current as NSString).expandingTildeInPath)
            if FileManager.default.fileExists(atPath: root.path) {
                return (root, json["localhash"] as? String)
            }
        }
        let local = supportDirectory.appendingPathComponent("Alfred.alfredpreferences")
        return FileManager.default.fileExists(atPath: local.path) ? (local, nil) : nil
    }

    public func makeConfig() -> Config? {
        guard let (root, localHash) = preferencesLocation() else { return nil }
        var config = Config()
        config.workflowDirectories = [root.appendingPathComponent("workflows").path, Config.defaultLocalWorkflows]
        config.webSearches = webSearches(root: root)
        if let hotKey = hotKey(root: root, localHash: localHash) { config.hotKey = hotKey }
        config.terminal = terminal(root: root)
        return adoptIcons(into: config) ?? config
    }

    func webSearches(root: URL) -> [WebSearch] {
        let dir = root.appendingPathComponent("preferences/features/websearch")
        let prefs = plist(dir.appendingPathComponent("prefs.plist")) ?? [:]
        var searches: [String: WebSearch] = [:]

        for (uid, raw) in prefs["customSites"] as? [String: [String: Any]] ?? [:] {
            guard let keyword = raw["keyword"] as? String, let url = raw["url"] as? String else { continue }
            searches["custom.\(uid)"] = WebSearch(
                keyword: keyword,
                title: raw["text"] as? String ?? keyword,
                url: url,
                enabled: raw["enabled"] as? Bool ?? true
            )
        }
        for (name, builtIn) in Self.builtIns {
            let p = plist(dir.appendingPathComponent("\(name)/prefs.plist")) ?? [:]
            searches[name] = WebSearch(
                keyword: p["keyword"] as? String ?? name,
                title: builtIn.title,
                url: builtIn.url,
                enabled: !(p["disabled"] as? Bool ?? false)
            )
        }

        // Fallback IDs look like "features.websearch.custom.<UUID>.fallback" or "features.websearch.amazon.fallback".
        let defaults = plist(root.appendingPathComponent("preferences/features/defaultresults/prefs.plist")) ?? [:]
        var fallbackOrder: [String] = []
        for id in defaults["fallbacks"] as? [String] ?? [] {
            guard id.hasPrefix("features.websearch."), id.hasSuffix(".fallback") else { continue }
            let key = String(id.dropFirst("features.websearch.".count).dropLast(".fallback".count))
            if searches[key] != nil {
                searches[key]?.fallback = true
                fallbackOrder.append(key)
            }
        }

        // Keep searches that are enabled or used as fallbacks, fallbacks first in Alfred's order.
        let rest = searches.keys.filter { !fallbackOrder.contains($0) && searches[$0]!.enabled }
            .sorted { searches[$0]!.keyword < searches[$1]!.keyword }
        return (fallbackOrder + rest).compactMap { searches[$0] }
    }

    func hotKey(root: URL, localHash: String?) -> HotKeyConfig? {
        guard let localHash,
              let p = plist(root.appendingPathComponent("preferences/local/\(localHash)/hotkey/prefs.plist")),
              let d = p["default"] as? [String: Any],
              let code = (d["key"] as? NSNumber)?.intValue,
              let mod = (d["mod"] as? NSNumber)?.intValue
        else { return nil }
        var modifiers: [String] = []
        if mod & (1 << 20) != 0 { modifiers.append("cmd") }
        if mod & (1 << 19) != 0 { modifiers.append("option") }
        if mod & (1 << 18) != 0 { modifiers.append("control") }
        if mod & (1 << 17) != 0 { modifiers.append("shift") }
        return HotKeyConfig(key: KeyCodes.name(for: code) ?? String(code), modifiers: modifiers)
    }

    func terminal(root: URL) -> String {
        let p = plist(root.appendingPathComponent("preferences/features/terminal/prefs.plist")) ?? [:]
        let application = (p["application"] as? NSNumber)?.intValue ?? 0
        let custom = p["custom"] as? String ?? ""
        return application != 0 && iTermInstalled && (custom.isEmpty || custom.contains("iTerm")) ? "iTerm" : "Terminal"
    }

    private func plist(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    }
}

/// Virtual key codes for hotkey names (US layout positions).
public enum KeyCodes {
    public static let table: [String: Int] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
        "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19,
        "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28,
        "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "return": 36, "l": 37,
        "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46,
        ".": 47, "tab": 48, "space": 49, "`": 50, "escape": 53,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100,
        "f9": 101, "f10": 109, "f11": 103, "f12": 111,
    ]

    public static func code(for name: String) -> Int? {
        Int(name) ?? table[name.lowercased()]
    }

    public static func name(for code: Int) -> String? {
        table.first { $0.value == code }?.key
    }
}
