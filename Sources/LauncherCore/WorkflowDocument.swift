import CoreGraphics
import Foundation

/// An editable workflow `info.plist`. Keeps keys it doesn't know about, so Alfred can still open the file.
public struct WorkflowDocument {
    public let directory: URL
    private var plist: [String: Any]

    /// Object types the editor can create, with the `version` Alfred writes for each.
    public static let creatableTypes: [(type: String, version: Int)] = [
        ("alfred.workflow.input.keyword", 1),
        ("alfred.workflow.input.listfilter", 1),
        ("alfred.workflow.input.scriptfilter", 3),
        ("alfred.workflow.action.script", 2),
        ("alfred.workflow.action.openurl", 1),
        ("alfred.workflow.action.terminalcommand", 1),
        ("alfred.workflow.utility.conditional", 1),
        ("alfred.workflow.utility.argument", 1),
        ("alfred.workflow.output.notification", 1),
    ]

    public init(directory: URL, plist: [String: Any]) {
        self.directory = directory
        self.plist = plist
    }

    public static func load(from directory: URL) throws -> WorkflowDocument {
        let data = try Data(contentsOf: directory.appendingPathComponent("info.plist"))
        guard let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw Workflow.LoadError.unreadable(directory)
        }
        return WorkflowDocument(directory: directory, plist: plist)
    }

    /// Creates an empty workflow folder inside `folder`.
    public static func create(in folder: URL, name: String) throws -> WorkflowDocument {
        let directory = folder.appendingPathComponent("user.workflow.\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let slug = name.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined()
        let doc = WorkflowDocument(directory: directory, plist: [
            "bundleid": "launcher.\(slug.isEmpty ? UUID().uuidString : slug)",
            "name": name,
            "description": "",
            "createdby": "",
            "readme": "",
            "webaddress": "",
            "disabled": false,
            "objects": [[String: Any]](),
            "connections": [String: Any](),
            "uidata": [String: Any](),
            "variables": [String: Any](),
        ])
        try doc.save()
        return doc
    }

    public func save() throws {
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: directory.appendingPathComponent("info.plist").resolvingSymlinksInPath(), options: .atomic)
    }

    public var name: String {
        get { plist["name"] as? String ?? directory.lastPathComponent }
        set { plist["name"] = newValue }
    }

    public var bundleID: String {
        get { plist["bundleid"] as? String ?? "" }
        set { plist["bundleid"] = newValue }
    }

    public var disabled: Bool {
        get { plist["disabled"] as? Bool ?? false }
        set { plist["disabled"] = newValue }
    }

    public var variables: [String: String] {
        get { (plist["variables"] as? [String: Any] ?? [:]).mapValues { "\($0)" } }
        set { plist["variables"] = newValue }
    }

    public var objects: [WorkflowObject] {
        (plist["objects"] as? [[String: Any]] ?? []).compactMap { raw in
            guard let uid = raw["uid"] as? String, let type = raw["type"] as? String else { return nil }
            return WorkflowObject(uid: uid, type: type, config: raw["config"] as? [String: Any] ?? [:])
        }
    }

    public func object(_ uid: String) -> WorkflowObject? {
        objects.first { $0.uid == uid }
    }

    /// Adds an object with Alfred's default config for its type. Returns its UID.
    @discardableResult
    public mutating func addObject(type: String, at position: CGPoint) -> String {
        let uid = UUID().uuidString
        let version = Self.creatableTypes.first { $0.type == type }?.version ?? 1
        var list = plist["objects"] as? [[String: Any]] ?? []
        list.append(["uid": uid, "type": type, "version": version, "config": Self.defaultConfig(for: type)])
        plist["objects"] = list
        setPosition(position, for: uid)
        return uid
    }

    /// Replaces an object's config. Keys missing from `config` are kept from the old config.
    public mutating func updateConfig(_ uid: String, _ config: [String: Any]) {
        var list = plist["objects"] as? [[String: Any]] ?? []
        guard let i = list.firstIndex(where: { $0["uid"] as? String == uid }) else { return }
        let old = list[i]["config"] as? [String: Any] ?? [:]
        list[i]["config"] = old.merging(config) { $1 }
        plist["objects"] = list
        if list[i]["type"] as? String == "alfred.workflow.utility.conditional" {
            pruneConnections(ofRemovedConditionsIn: uid)
        }
    }

    private mutating func pruneConnections(ofRemovedConditionsIn uid: String) {
        let conditions = object(uid)?.config["conditions"] as? [[String: Any]] ?? []
        let ids = Set(conditions.compactMap { $0["uid"] as? String })
        var all = rawConnections
        all[uid] = (all[uid] ?? []).filter { c in
            guard let output = c["sourceoutputuid"] as? String else { return true }
            return ids.contains(output)
        }
        rawConnections = all
    }

    public mutating func removeObject(_ uid: String) {
        plist["objects"] = (plist["objects"] as? [[String: Any]] ?? []).filter { $0["uid"] as? String != uid }
        var all = rawConnections
        all[uid] = nil
        for key in all.keys { all[key] = all[key]?.filter { $0["destinationuid"] as? String != uid } }
        rawConnections = all
        var ui = plist["uidata"] as? [String: Any] ?? [:]
        ui[uid] = nil
        plist["uidata"] = ui
    }

    private var rawConnections: [String: [[String: Any]]] {
        get { plist["connections"] as? [String: [[String: Any]]] ?? [:] }
        set { plist["connections"] = newValue.filter { !$0.value.isEmpty } }
    }

    public var connections: [String: [Connection]] {
        rawConnections.mapValues { list in
            list.compactMap { c in
                (c["destinationuid"] as? String).map {
                    Connection(destination: $0, sourceOutput: ConnectionOutput(plistValue: c["sourceoutputuid"] as? String))
                }
            }
        }
    }

    public mutating func connect(from source: String, to destination: String, output: ConnectionOutput = .main) {
        guard source != destination else { return }
        var all = rawConnections
        var list = all[source] ?? []
        let exists = list.contains {
            $0["destinationuid"] as? String == destination && $0["sourceoutputuid"] as? String == output.plistValue
        }
        guard !exists else { return }
        var link: [String: Any] = [
            "destinationuid": destination, "modifiers": 0, "modifiersubtext": "", "vitoclose": false,
        ]
        if let uid = output.plistValue { link["sourceoutputuid"] = uid }
        list.append(link)
        all[source] = list
        rawConnections = all
    }

    public mutating func disconnect(from source: String, to destination: String, output: ConnectionOutput = .main) {
        var all = rawConnections
        all[source] = (all[source] ?? []).filter {
            !($0["destinationuid"] as? String == destination && $0["sourceoutputuid"] as? String == output.plistValue)
        }
        rawConnections = all
    }

    public func position(of uid: String) -> CGPoint? {
        guard let d = (plist["uidata"] as? [String: Any])?[uid] as? [String: Any],
              let x = (d["xpos"] as? NSNumber)?.doubleValue,
              let y = (d["ypos"] as? NSNumber)?.doubleValue
        else { return nil }
        return CGPoint(x: x, y: y)
    }

    public mutating func setPosition(_ point: CGPoint, for uid: String) {
        var ui = plist["uidata"] as? [String: Any] ?? [:]
        var d = ui[uid] as? [String: Any] ?? [:]
        d["xpos"] = Double(point.x.rounded())
        d["ypos"] = Double(point.y.rounded())
        ui[uid] = d
        plist["uidata"] = ui
    }

    public static func defaultConfig(for type: String) -> [String: Any] {
        switch type {
        case "alfred.workflow.input.keyword":
            return ["keyword": "", "withspace": true, "argumenttype": 1, "text": "", "subtext": ""]
        case "alfred.workflow.input.listfilter":
            return [
                "keyword": "", "withspace": true, "argumenttype": 1, "title": "", "subtext": "",
                "items": "[]", "fixedorder": false, "matchmode": 0, "argumenttrimmode": 0, "runningsubtext": "",
            ]
        case "alfred.workflow.input.scriptfilter":
            return [
                "keyword": "", "withspace": true, "argumenttype": 1, "title": "", "subtext": "",
                "type": 0, "script": "", "scriptfile": "", "scriptargtype": 1, "escaping": Escaping.shellDefault.rawValue,
                "alfredfiltersresults": false, "queuemode": 1, "queuedelaymode": 0,
                "queuedelayimmediatelyinitially": true, "queuedelaycustom": 3, "argumenttrimmode": 0,
                "argumenttreatemptyqueryasnil": true, "runningsubtext": "",
            ]
        case "alfred.workflow.action.script":
            return ["type": 0, "script": "", "scriptfile": "", "scriptargtype": 1, "escaping": Escaping.shellDefault.rawValue, "concurrently": false]
        case "alfred.workflow.action.openurl":
            return ["url": "", "browser": "", "skipqueryencode": false, "skipvarencode": false, "spaces": ""]
        case "alfred.workflow.action.terminalcommand":
            return ["script": "", "escaping": 0]
        case "alfred.workflow.utility.conditional":
            return ["conditions": [[String: Any]](), "elselabel": "else", "hideelse": false]
        case "alfred.workflow.utility.argument":
            return ["argument": "{query}", "passthroughargument": false, "variables": [String: Any]()]
        case "alfred.workflow.output.notification":
            return ["title": "", "text": "{query}", "onlyshowifquerypopulated": false,
                    "lastpathcomponent": false, "removeextension": false]
        default:
            return [:]
        }
    }
}
