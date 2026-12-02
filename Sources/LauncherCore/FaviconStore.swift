import AppKit
import Foundation

/// Downloads and caches each web search site's icon, fetched from the site itself.
public enum FaviconStore {
    public static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Launcher/Icons")
    }

    /// The host whose icon represents a URL template, e.g. "chatgpt.com".
    public static func host(for template: String) -> String? {
        let url = URL(string: template.replacingOccurrences(of: "{query}", with: "x"))
        guard let host = url?.host?.lowercased(), !host.isEmpty else { return nil }
        return host
    }

    public static func cachedPath(forTemplate template: String) -> String? {
        guard let host = host(for: template) else { return nil }
        let path = directory.appendingPathComponent("\(host).png").path
        return FileManager.default.fileExists(atPath: path) ? path : nil
    }

    /// Fetches icons that aren't cached yet. Failed hosts are retried on the next call.
    public static func fetchMissing(for templates: [String]) async {
        let hosts = Set(templates.compactMap(host(for:)))
            .filter { !FileManager.default.fileExists(atPath: directory.appendingPathComponent("\($0).png").path) }
        guard !hosts.isEmpty else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        await withTaskGroup(of: Void.self) { group in
            for host in hosts { group.addTask { await fetch(host) } }
        }
    }

    private static func fetch(_ host: String) async {
        // Prefer the large touch icon, then the classic favicon.
        let candidates = ["apple-touch-icon.png", "apple-touch-icon-precomposed.png", "favicon.ico"]
        var request = URLRequest(url: URL(string: "https://\(host)/")!, timeoutInterval: 8)
        request.setValue("Mozilla/5.0 (Macintosh) Launcher", forHTTPHeaderField: "User-Agent")
        for name in candidates {
            request.url = URL(string: "https://\(host)/\(name)")
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let png = pngData(data)
            else { continue }
            try? png.write(to: directory.appendingPathComponent("\(host).png"), options: .atomic)
            return
        }
        // Some sites only name their icon in the page's <link rel="icon"> tags.
        request.url = URL(string: "https://\(host)/")
        guard let (html, _) = try? await URLSession.shared.data(for: request) else { return }
        for href in iconLinks(in: String(decoding: html, as: UTF8.self)) {
            guard let url = URL(string: href, relativeTo: URL(string: "https://\(host)/")) else { continue }
            request.url = url
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let png = pngData(data)
            else { continue }
            try? png.write(to: directory.appendingPathComponent("\(host).png"), options: .atomic)
            return
        }
    }

    /// Icon hrefs from `<link>` tags, best first: touch icons, then larger sizes, PNG before SVG.
    static func iconLinks(in html: String) -> [String] {
        guard let tag = try? NSRegularExpression(pattern: #"<link\b[^>]*>"#, options: .caseInsensitive) else { return [] }
        func attribute(_ name: String, _ text: String) -> String? {
            guard let regex = try? NSRegularExpression(pattern: name + #"\s*=\s*["']([^"']*)["']"#, options: .caseInsensitive),
                  let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let r = Range(m.range(at: 1), in: text) else { return nil }
            return String(text[r])
        }
        var found: [(score: Int, href: String)] = []
        for match in tag.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            guard let r = Range(match.range, in: html) else { continue }
            let text = String(html[r])
            guard let rel = attribute("rel", text)?.lowercased(), rel.contains("icon"),
                  let href = attribute("href", text) else { continue }
            let size = Int(attribute("sizes", text)?.split(separator: "x").first ?? "") ?? 16
            var score = min(size, 512)
            if rel.contains("apple-touch") { score += 1000 }
            if href.lowercased().hasSuffix(".svg") { score -= 2000 }
            found.append((score, href))
        }
        return found.sorted { $0.score > $1.score }.map(\.href)
    }

    /// Converts any image format to PNG, picking the largest representation in an .ico file.
    private static func pngData(_ data: Data) -> Data? {
        guard let image = NSImage(data: data) else { return nil }
        let reps = image.representations.compactMap { $0 as? NSBitmapImageRep }
        if let best = reps.max(by: { $0.pixelsWide < $1.pixelsWide }), best.pixelsWide >= 16 {
            return best.representation(using: .png, properties: [:])
        }
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), rep.pixelsWide >= 16 else { return nil }
        return rep.representation(using: .png, properties: [:])
    }
}
