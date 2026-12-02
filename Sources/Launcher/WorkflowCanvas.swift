import AppKit
import LauncherCore
import SwiftUI

/// Sizes and port positions of nodes on the canvas.
enum NodeGeometry {
    static let width: CGFloat = 170
    static let height: CGFloat = 66
    static let headerHeight: CGFloat = 48
    static let rowHeight: CGFloat = 30

    /// Output ports of an object. A conditional has one per condition plus "else"; other objects have one.
    /// The operator symbol for each Alfred conditional match mode.
    static let operators = ["=", "≠", ">", "<", "~", "∋", "^", "$"]

    static func outputs(of object: WorkflowObject) -> [(id: String?, label: String)] {
        conditionRows(of: object).map { ($0.id, $0.label) }
    }

    /// One row per output: the condition's label, its rule ("= vpn"), and whether it's the else row.
    static func conditionRows(of object: WorkflowObject) -> [(id: String?, label: String, rule: String, isElse: Bool)] {
        guard object.kind == .conditional else { return [(nil, "", "", false)] }
        let conditions = object.config["conditions"] as? [[String: Any]] ?? []
        var rows: [(String?, String, String, Bool)] = conditions.map { c in
            let match = c["matchstring"] as? String ?? ""
            let mode = (c["matchmode"] as? NSNumber)?.intValue ?? 0
            let input = (c["inputstring"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let op = operators.indices.contains(mode) ? operators[mode] : "?"
            let rule = [input, op, match.isEmpty ? "\"\"" : match].compactMap { $0 }.joined(separator: " ")
            let label = (c["outputlabel"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? match
            return (c["uid"] as? String, label, rule, false)
        }
        if !object.bool("hideelse") {
            rows.append((nil, object.string("elselabel").isEmpty ? "else" : object.string("elselabel"), "otherwise", true))
        }
        return rows
    }

    static func frame(for object: WorkflowObject, in doc: WorkflowDocument) -> CGRect {
        let index = doc.objects.firstIndex { $0.uid == object.uid } ?? 0
        let origin = doc.position(of: object.uid)
            ?? CGPoint(x: 40 + CGFloat(index % 4) * 230, y: 40 + CGFloat(index / 4) * 120)
        let height = object.kind == .conditional
            ? headerHeight + CGFloat(outputs(of: object).count) * rowHeight
            : self.height
        return CGRect(origin: origin, size: CGSize(width: width, height: height))
    }

    static func outputPoint(frame: CGRect, object: WorkflowObject, output: String?) -> CGPoint {
        guard object.kind == .conditional else { return CGPoint(x: frame.maxX, y: frame.midY) }
        let index = outputs(of: object).firstIndex { $0.id == output } ?? 0
        return CGPoint(x: frame.maxX, y: frame.minY + headerHeight + (CGFloat(index) + 0.5) * rowHeight)
    }

    /// Where incoming connections attach: the header's middle for a conditional, else the node's middle.
    static func inputPoint(frame: CGRect, object: WorkflowObject) -> CGPoint {
        object.kind == .conditional
            ? CGPoint(x: frame.minX, y: frame.minY + headerHeight / 2)
            : CGPoint(x: frame.minX, y: frame.midY)
    }

    static func acceptsInput(_ object: WorkflowObject) -> Bool {
        object.kind != .keyword
    }
}

/// Display name, symbol, color, and one-line summary for each object type.
struct NodeStyle {
    let title: String
    let symbol: String
    let color: Color

    init(_ object: WorkflowObject) {
        switch object.kind {
        case .keyword: (title, symbol, color) = ("Keyword", "textformat", .purple)
        case .listFilter: (title, symbol, color) = ("List Filter", "list.bullet", .purple)
        case .scriptFilter: (title, symbol, color) = ("Script Filter", "line.3.horizontal.decrease", .purple)
        case .script: (title, symbol, color) = ("Run Script", "terminal", .blue)
        case .openURL: (title, symbol, color) = ("Open URL", "safari", .blue)
        case .terminal: (title, symbol, color) = ("Terminal Command", "apple.terminal", .blue)
        case .conditional: (title, symbol, color) = ("Conditional", "arrow.triangle.branch", .orange)
        case .argument: (title, symbol, color) = ("Arg and Vars", "curlybraces", .orange)
        case .notification: (title, symbol, color) = ("Post Notification", "bell", .green)
        case .other(let type):
            (title, symbol, color) = (type.components(separatedBy: ".").last?.capitalized ?? type, "questionmark.square", .gray)
        }
    }

    static func summary(_ object: WorkflowObject) -> String {
        let keyword = object.keyword
        switch object.kind {
        case .keyword:
            return keyword.isEmpty ? "No keyword" : [keyword, object.string("text")].filter { !$0.isEmpty }.joined(separator: " · ")
        case .listFilter, .scriptFilter:
            return keyword.isEmpty ? "No keyword (opened by a flow)" : keyword
        case .script:
            return ScriptLanguage.name(for: object.int("type")) + " · " + firstLine(object.string("script"))
        case .openURL: return object.string("url")
        case .terminal: return firstLine(object.string("script"))
        case .conditional: return ""
        case .argument: return object.string("argument")
        case .notification: return object.string("title")
        case .other: return "Not editable here"
        }
    }

    private static func firstLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
    }
}

enum ScriptLanguage {
    static let all: [(type: Int, name: String)] = [
        (0, "/bin/bash"), (5, "/bin/zsh"), (11, "/bin/zsh --no-rcs"), (9, "python3"),
        (6, "AppleScript"), (7, "JavaScript (JXA)"), (2, "ruby"), (4, "perl"), (1, "php"), (8, "External script file"),
    ]

    static func name(for type: Int) -> String {
        all.first { $0.type == type }?.name ?? "type \(type)"
    }

    /// Alfred's default escaping when the script embeds `{query}`.
    static func defaultEscaping(for type: Int) -> Int {
        switch type {
        case 6, 7: return 68  // double quotes and backslashes
        default: return 102  // backquotes, double quotes, dollars, backslashes
        }
    }
}

struct WorkflowCanvas: View {
    @ObservedObject var model: WorkflowEditorModel
    @Binding var editingNode: String?
    /// Start positions of the nodes being moved, by UID.
    @State private var dragOrigins: [String: CGPoint]?
    /// The rubber-band selection rectangle, and the selection when it started.
    @State private var marquee: CGRect?
    @State private var marqueeBase: Set<String> = []
    @State private var keyMonitor: Any?
    @State private var linkDrag: (source: String, output: String?, from: CGPoint, to: CGPoint)?

    var body: some View {
        if let doc = model.document {
            let objects = doc.objects
            let frames = Dictionary(uniqueKeysWithValues: objects.map { ($0.uid, NodeGeometry.frame(for: $0, in: doc)) })
            let size = CGSize(
                width: max(1400, (frames.values.map(\.maxX).max() ?? 0) + 400),
                height: max(900, (frames.values.map(\.maxY).max() ?? 0) + 300)
            )

            ScrollView([.horizontal, .vertical]) {
                ZStack(alignment: .topLeading) {
                    GridBackground()
                        .frame(width: size.width, height: size.height)
                        .contentShape(Rectangle())
                        .onTapGesture { model.selection = [] }
                        .gesture(marqueeGesture(frames: frames))

                    ConnectionLayer(doc: doc, frames: frames, linkDrag: linkDrag.map { ($0.from, $0.to) })
                        .frame(width: size.width, height: size.height)
                        .allowsHitTesting(false)

                    ForEach(objects, id: \.uid) { object in
                        if let frame = frames[object.uid] {
                            node(object, frame: frame, doc: doc, frames: frames)
                        }
                    }

                    if let marquee {
                        Rectangle()
                            .fill(Color.accentColor.opacity(0.1))
                            .overlay(Rectangle().strokeBorder(Color.accentColor.opacity(0.7), lineWidth: 1))
                            .frame(width: marquee.width, height: marquee.height)
                            .offset(x: marquee.minX, y: marquee.minY)
                            .allowsHitTesting(false)
                    }
                }
                .coordinateSpace(name: "canvas")
            }
            .background(Color(nsColor: .textBackgroundColor))
            .onAppear(perform: installKeys)
            .onDisappear(perform: removeKeys)
        }
    }

    private func marqueeGesture(frames: [String: CGRect]) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named("canvas"))
            .onChanged { value in
                if marquee == nil {
                    let flags = NSEvent.modifierFlags
                    marqueeBase = flags.contains(.shift) || flags.contains(.command) ? model.selection : []
                }
                let rect = CGRect(
                    x: min(value.startLocation.x, value.location.x), y: min(value.startLocation.y, value.location.y),
                    width: abs(value.location.x - value.startLocation.x), height: abs(value.location.y - value.startLocation.y)
                )
                marquee = rect
                model.selection = marqueeBase.union(frames.filter { $0.value.intersects(rect) }.map(\.key))
            }
            .onEnded { _ in marquee = nil }
    }

    /// Delete removes the selection and Esc clears it. Ignored while typing in a field or a sheet is open.
    private func installKeys() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [model] event in
            guard let window = event.window, window.attachedSheet == nil, window.isKeyWindow,
                  !(window.firstResponder is NSText), model.document != nil
            else { return event }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if flags.isDisjoint(with: [.command, .option, .control]) {
                switch event.keyCode {
                case 51, 117:  // Delete, Forward Delete
                    guard !model.selection.isEmpty else { return event }
                    model.deleteSelection()
                    return nil
                case 53:  // Esc
                    guard !model.selection.isEmpty else { return event }
                    model.selection = []
                    return nil
                default: break
                }
            }
            return event
        }
    }

    private func removeKeys() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    @ViewBuilder
    private func node(_ object: WorkflowObject, frame: CGRect, doc: WorkflowDocument, frames: [String: CGRect]) -> some View {
        NodeCard(object: object, selected: model.selection.contains(object.uid), hasInput: NodeGeometry.acceptsInput(object))
            .frame(width: frame.width, height: frame.height)
            .overlay(alignment: .topLeading) {
                // Output ports: drag from one to another node to connect.
                ForEach(Array(NodeGeometry.outputs(of: object).enumerated()), id: \.offset) { _, output in
                    let point = NodeGeometry.outputPoint(frame: frame, object: object, output: output.id)
                    PortDot(filled: true)
                        .position(x: frame.width, y: point.y - frame.minY)
                        .highPriorityGesture(linkGesture(source: object.uid, output: output.id, from: point, frames: frames, doc: doc))
                }
            }
            .position(x: frame.midX, y: frame.midY)
            .onTapGesture(count: 2) { editingNode = object.uid }
            .onTapGesture { model.click(object.uid) }
            .gesture(moveGesture(object.uid, frames: frames))
            .contextMenu { nodeMenu(object, doc: doc) }
    }

    /// Dragging a selected node moves the whole selection; dragging another node selects and moves just it.
    private func moveGesture(_ uid: String, frames: [String: CGRect]) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named("canvas"))
            .onChanged { value in
                if dragOrigins == nil {
                    if !model.selection.contains(uid) { model.selection = [uid] }
                    dragOrigins = Dictionary(uniqueKeysWithValues: model.selection.compactMap { id in
                        frames[id].map { (id, $0.origin) }
                    })
                }
                guard let origins = dragOrigins else { return }
                model.moveLive(origins, by: value.translation)
            }
            .onEnded { _ in
                dragOrigins = nil
                model.save()
            }
    }

    private func linkGesture(
        source: String, output: String?, from: CGPoint, frames: [String: CGRect], doc: WorkflowDocument
    ) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named("canvas"))
            .onChanged { value in linkDrag = (source, output, from, value.location) }
            .onEnded { value in
                linkDrag = nil
                guard let target = doc.objects.first(where: {
                    $0.uid != source && NodeGeometry.acceptsInput($0) && (frames[$0.uid]?.insetBy(dx: -8, dy: -8).contains(value.location) ?? false)
                }) else { return }
                model.edit { $0.connect(from: source, to: target.uid, output: output) }
            }
    }

    @ViewBuilder
    private func nodeMenu(_ object: WorkflowObject, doc: WorkflowDocument) -> some View {
        Button("Edit…") { editingNode = object.uid }
        let outgoing = doc.connections[object.uid] ?? []
        if !outgoing.isEmpty {
            Menu("Disconnect") {
                ForEach(Array(outgoing.enumerated()), id: \.offset) { _, connection in
                    let target = doc.object(connection.destination)
                    let name = target.map { NodeStyle($0).title + " " + NodeStyle.summary($0) } ?? connection.destination
                    let label = NodeGeometry.outputs(of: object).first { $0.id == connection.sourceOutput }?.label ?? ""
                    Button(label.isEmpty ? name : "\(label) → \(name)") {
                        model.edit { $0.disconnect(from: object.uid, to: connection.destination, output: connection.sourceOutput) }
                    }
                }
            }
        }
        Divider()
        let count = model.selection.contains(object.uid) ? model.selection.count : 1
        Button(count > 1 ? "Delete \(count) Objects" : "Delete", role: .destructive) {
            if !model.selection.contains(object.uid) { model.selection = [object.uid] }
            model.deleteSelection()
        }
    }
}

struct NodeCard: View {
    let object: WorkflowObject
    let selected: Bool
    let hasInput: Bool

    var body: some View {
        let style = NodeStyle(object)
        let isConditional = object.kind == .conditional
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: style.symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(RoundedRectangle(cornerRadius: 7).fill(style.color.gradient))
                VStack(alignment: .leading, spacing: 1) {
                    Text(style.title).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                    let summary = isConditional ? conditionCount : NodeStyle.summary(object)
                    if !summary.isEmpty {
                        Text(summary).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: isConditional ? NodeGeometry.headerHeight : NodeGeometry.height)
            .background(isConditional ? style.color.opacity(0.08) : Color.clear)

            if isConditional {
                ForEach(Array(NodeGeometry.conditionRows(of: object).enumerated()), id: \.offset) { _, row in
                    Divider()
                    HStack(spacing: 6) {
                        Text(row.rule)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(row.isElse ? Color.secondary : style.color)
                            .italic(row.isElse)
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(row.isElse ? Color.primary.opacity(0.05) : style.color.opacity(0.12)))
                        Spacer(minLength: 4)
                        if !row.isElse && row.label != row.rule.split(separator: " ").last.map(String.init) {
                            Text(row.label).font(.system(size: 11, weight: .medium)).lineLimit(1)
                        }
                    }
                    .padding(.leading, 10)
                    .padding(.trailing, 14)
                    .frame(height: NodeGeometry.rowHeight - 1)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.14), lineWidth: selected ? 2 : 1)
        )
        .shadow(color: .black.opacity(selected ? 0.16 : 0.08), radius: selected ? 6 : 3, y: 1)
        .overlay(alignment: .topLeading) {
            if hasInput {
                PortDot(filled: false)
                    .position(x: 0, y: isConditional ? NodeGeometry.headerHeight / 2 : NodeGeometry.height / 2)
            }
        }
    }

    private var conditionCount: String {
        let count = (object.config["conditions"] as? [[String: Any]] ?? []).count
        return count == 1 ? "1 condition" : "\(count) conditions"
    }
}

struct PortDot: View {
    let filled: Bool

    var body: some View {
        Circle()
            .fill(filled ? Color.accentColor : Color(nsColor: .controlBackgroundColor))
            .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: 1.5))
            .frame(width: 11, height: 11)
            .contentShape(Circle().inset(by: -6))
    }
}

struct ConnectionLayer: View {
    let doc: WorkflowDocument
    let frames: [String: CGRect]
    let linkDrag: (CGPoint, CGPoint)?

    var body: some View {
        Canvas { context, _ in
            let objects = Dictionary(uniqueKeysWithValues: doc.objects.map { ($0.uid, $0) })
            for (source, list) in doc.connections {
                guard let object = objects[source], let from = frames[source] else { continue }
                for connection in list {
                    guard let to = frames[connection.destination], let target = objects[connection.destination] else { continue }
                    let start = NodeGeometry.outputPoint(frame: from, object: object, output: connection.sourceOutput)
                    let end = NodeGeometry.inputPoint(frame: to, object: target)
                    context.stroke(curve(start, end), with: .color(.accentColor.opacity(0.75)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                }
            }
            if let (start, end) = linkDrag {
                context.stroke(curve(start, end), with: .color(.accentColor), style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
            }
        }
    }

    private func curve(_ a: CGPoint, _ b: CGPoint) -> Path {
        var path = Path()
        // Bend in proportion to the distance, so close nodes get a gentle curve instead of an S-loop.
        let dx = b.x - a.x
        let bend = dx > 0 ? min(max(dx * 0.5, 16), 160) : min(max(-dx * 0.5, 60), 200)
        path.move(to: a)
        path.addCurve(to: b, control1: CGPoint(x: a.x + bend, y: a.y), control2: CGPoint(x: b.x - bend, y: b.y))
        return path
    }
}

struct GridBackground: View {
    var body: some View {
        Canvas { context, size in
            let spacing: CGFloat = 20
            var path = Path()
            var x: CGFloat = 0
            while x < size.width {
                var y: CGFloat = 0
                while y < size.height {
                    path.addEllipse(in: CGRect(x: x, y: y, width: 1.5, height: 1.5))
                    y += spacing
                }
                x += spacing
            }
            context.fill(path, with: .color(.primary.opacity(0.12)))
        }
    }
}
