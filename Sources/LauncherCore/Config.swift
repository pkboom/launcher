import Foundation

public struct WebSearch: Codable, Equatable, Sendable {
    public var keyword: String
    /// Display title. May contain `{query}`, e.g. "Ask ChatGPT '{query}'".
    public var title: String
    /// URL template. `{query}` is replaced with the URL-encoded search text.
    /// A URL without `{query}` opens as-is when you type the keyword.
    public var url: String
    /// When false, the keyword doesn't trigger it (it can still be a fallback).
    public var enabled: Bool
    /// Offered when nothing else matches the query.
    public var fallback: Bool
    /// Optional image file for the result icon. Without it, Launcher uses the site's own icon.
    public var icon: String?
    /// After the page opens, press Return once its focused text box holds the query.
    /// For sites like ChatGPT that fill the prompt from the URL but don't send it.
    public var autoSubmit: Bool

    public init(
        keyword: String, title: String, url: String,
        enabled: Bool = true, fallback: Bool = false, autoSubmit: Bool = false
    ) {
        self.keyword = keyword
        self.title = title
        self.url = url
        self.enabled = enabled
        self.fallback = fallback
        self.autoSubmit = autoSubmit
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        keyword = try c.decode(String.self, forKey: .keyword)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? keyword
        url = try c.decode(String.self, forKey: .url)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        fallback = try c.decodeIfPresent(Bool.self, forKey: .fallback) ?? false
        icon = try c.decodeIfPresent(String.self, forKey: .icon)
        autoSubmit = try c.decodeIfPresent(Bool.self, forKey: .autoSubmit) ?? false
    }

    /// The icon to show: the chosen image, else the cached site icon, else a symbol.
    public var resultIcon: ResultItem.Icon {
        if let icon, !icon.isEmpty {
            let path = (icon as NSString).expandingTildeInPath
            if FileManager.default.fileExists(atPath: path) { return .file(path) }
        }
        if let cached = FaviconStore.cachedPath(forTemplate: url) { return .file(cached) }
        return .symbol(takesQuery ? "magnifyingglass" : "link")
    }

    public var takesQuery: Bool { url.contains("{query}") }
}

public struct HotKeyConfig: Codable, Equatable, Sendable {
    /// A key name ("space", "a", "f1", …) or a numeric virtual key code ("49").
    public var key: String
    /// Any of "cmd", "option", "control", "shift".
    public var modifiers: [String]

    public init(key: String, modifiers: [String]) {
        self.key = key
        self.modifiers = modifiers
    }
}

public struct Config: Codable, Equatable, Sendable {
    public var hotKey: HotKeyConfig
    /// Folders that contain Alfred-format workflow folders. `~` is expanded.
    public var workflowDirectories: [String]
    public var webSearches: [WebSearch]
    /// "iTerm" or "Terminal", used by Terminal Command workflow actions.
    public var terminal: String
    /// Locale for the mic button's speech recognition, e.g. "en-US" or "ko-KR".
    public var dictationLocale: String

    public static let defaultLocalWorkflows = "~/Library/Application Support/Launcher/workflows"
    /// `~/Library/Application Support/Launcher`, home of usage data, icons and workflow data.
    public static let supportDirectory = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Launcher")

    public init(
        hotKey: HotKeyConfig = HotKeyConfig(key: "space", modifiers: ["option"]),
        workflowDirectories: [String] = [Config.defaultLocalWorkflows],
        webSearches: [WebSearch] = [
            WebSearch(keyword: "g", title: "Google", url: "https://www.google.com/search?q={query}", fallback: true),
        ],
        terminal: String = "Terminal",
        dictationLocale: String = "en-US"
    ) {
        self.hotKey = hotKey
        self.workflowDirectories = workflowDirectories
        self.webSearches = webSearches
        self.terminal = terminal
        self.dictationLocale = dictationLocale
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Config()
        hotKey = try c.decodeIfPresent(HotKeyConfig.self, forKey: .hotKey) ?? d.hotKey
        workflowDirectories = try c.decodeIfPresent([String].self, forKey: .workflowDirectories) ?? d.workflowDirectories
        webSearches = try c.decodeIfPresent([WebSearch].self, forKey: .webSearches) ?? d.webSearches
        terminal = try c.decodeIfPresent(String.self, forKey: .terminal) ?? d.terminal
        dictationLocale = try c.decodeIfPresent(String.self, forKey: .dictationLocale) ?? d.dictationLocale
    }

    public var workflowURLs: [URL] {
        workflowDirectories.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
    }
}

public enum ConfigStore {
    public static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/launcher/config.json")
    }

    public static func load(from url: URL = defaultURL) throws -> Config {
        try JSONDecoder().decode(Config.self, from: Data(contentsOf: url))
    }

    public static func save(_ config: Config, to url: URL = defaultURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        // Resolve first: an atomic write renames over the path and would replace a symlink.
        try encoder.encode(config).write(to: url.resolvingSymlinksInPath(), options: .atomic)
    }

    /// Loads the config, writing the defaults on first run.
    public static func loadOrCreate(at url: URL = defaultURL) throws -> Config {
        if FileManager.default.fileExists(atPath: url.path) { return try load(from: url) }
        let config = Config()
        try save(config, to: url)
        return config
    }
}
