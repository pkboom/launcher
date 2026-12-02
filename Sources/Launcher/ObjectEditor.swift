import LauncherCore
import SwiftUI

struct KeyValueRow: Identifiable, Equatable {
    let id = UUID()
    var key: String
    var value: String
}

struct ListItemRow: Identifiable, Equatable {
    let id = UUID()
    var title: String
    var subtitle: String
    var arg: String
}

struct ConditionRow: Identifiable, Equatable {
    let id = UUID()
    var uid: String
    var input: String
    var mode: Int
    var match: String
    var caseSensitive: Bool
    var label: String
}

struct ObjectDraft {
    var keyword = ""
    var withSpace = true
    var argumentType = 1
    var title = ""
    var subtext = ""
    var text = ""
    var scriptType = 0
    var script = ""
    var scriptFile = ""
    var argumentMode = 1
    var url = ""
    var skipEncode = false
    var items: [ListItemRow] = []
    var fixedOrder = false
    var conditions: [ConditionRow] = []
    var elseLabel = "else"
    var hideElse = false
    var argument = ""
    var passthrough = false
    var variables: [KeyValueRow] = []
    var notificationTitle = ""
    var notificationText = ""

    init(_ object: WorkflowObject) {
        keyword = object.keyword
        withSpace = object.withSpace
        argumentType = object.argumentType
        title = object.string("title")
        subtext = object.string("subtext")
        text = object.string("text")
        scriptType = object.int("type")
        script = object.string("script")
        scriptFile = object.string("scriptfile")
        argumentMode = object.int("scriptargtype", default: 1)
        url = object.string("url")
        skipEncode = object.bool("skipqueryencode")
        items = ListFilterItem.items(of: object).map { ListItemRow(title: $0.title, subtitle: $0.subtitle, arg: $0.arg) }
        fixedOrder = object.bool("fixedorder")
        conditions = (object.config["conditions"] as? [[String: Any]] ?? []).map { c in
            ConditionRow(
                uid: c["uid"] as? String ?? UUID().uuidString,
                input: c["inputstring"] as? String ?? "",
                mode: (c["matchmode"] as? NSNumber)?.intValue ?? 0,
                match: c["matchstring"] as? String ?? "",
                caseSensitive: c["matchcasesensitive"] as? Bool ?? false,
                label: c["outputlabel"] as? String ?? ""
            )
        }
        elseLabel = object.string("elselabel").isEmpty ? "else" : object.string("elselabel")
        hideElse = object.bool("hideelse")
        argument = object.string("argument")
        passthrough = object.bool("passthroughargument")
        variables = (object.config["variables"] as? [String: Any] ?? [:])
            .map { KeyValueRow(key: $0.key, value: "\($0.value)") }
            .sorted { $0.key < $1.key }
        notificationTitle = object.string("title")
        notificationText = object.string("text")
    }

    func config(for kind: WorkflowObject.Kind) -> [String: Any] {
        let scriptConfig: [String: Any] = [
            "type": scriptType, "script": script, "scriptfile": scriptFile, "scriptargtype": argumentMode,
            "escaping": (argumentMode == 0 ? ScriptLanguage.defaultEscaping(for: scriptType) : .shellDefault).rawValue,
        ]
        switch kind {
        case .keyword:
            return ["keyword": keyword, "withspace": withSpace, "argumenttype": argumentType, "text": text, "subtext": subtext]
        case .listFilter:
            let list = items.map { ["title": $0.title, "subtitle": $0.subtitle, "arg": $0.arg.isEmpty ? $0.title : $0.arg] }
            let json = (try? JSONSerialization.data(withJSONObject: list)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
            return ["keyword": keyword, "withspace": withSpace, "argumenttype": argumentType,
                    "title": title, "subtext": subtext, "items": json, "fixedorder": fixedOrder]
        case .scriptFilter:
            return scriptConfig.merging(["keyword": keyword, "withspace": withSpace, "argumenttype": argumentType,
                                         "title": title, "subtext": subtext]) { $1 }
        case .script:
            return scriptConfig
        case .openURL:
            return ["url": url, "skipqueryencode": skipEncode]
        case .terminal:
            return ["script": script, "escaping": 0]
        case .conditional:
            let list = conditions.map { c -> [String: Any] in
                ["uid": c.uid, "inputstring": c.input, "matchmode": c.mode, "matchstring": c.match,
                 "matchcasesensitive": c.caseSensitive, "outputlabel": c.label]
            }
            return ["conditions": list, "elselabel": elseLabel, "hideelse": hideElse]
        case .argument:
            let vars = Dictionary(variables.filter { !$0.key.isEmpty }.map { ($0.key, $0.value) }) { a, _ in a }
            return ["argument": argument, "passthroughargument": passthrough, "variables": vars]
        case .notification:
            return ["title": notificationTitle, "text": notificationText]
        case .other:
            return [:]
        }
    }
}

struct ObjectEditorSheet: View {
    let object: WorkflowObject
    let directory: URL?
    let onSave: ([String: Any]) -> Void
    @State private var draft: ObjectDraft
    @Environment(\.dismiss) private var dismiss

    init(object: WorkflowObject, directory: URL?, onSave: @escaping ([String: Any]) -> Void) {
        self.object = object
        self.directory = directory
        self.onSave = onSave
        _draft = State(initialValue: ObjectDraft(object))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                let style = NodeStyle(object)
                Image(systemName: style.symbol).foregroundStyle(style.color)
                Text(style.title).font(.headline)
                Spacer()
            }
            .padding()

            Form { fields }
                .formStyle(.grouped)

            HStack {
                Text("Use {query} for the input and {var:name} for a variable.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    onSave(draft.config(for: object.kind))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding()
        }
        .frame(width: 620, height: 560)
    }

    @ViewBuilder
    private var fields: some View {
        switch object.kind {
        case .keyword:
            keywordSection(argument: true)
            Section("Display") {
                TextField("Title", text: $draft.text, prompt: Text("Shown in results. {query} works here."))
                TextField("Subtitle", text: $draft.subtext)
            }
        case .listFilter:
            keywordSection(argument: false)
            Section("Display") {
                TextField("Title", text: $draft.title)
                TextField("Subtitle", text: $draft.subtext)
                Toggle("Keep item order (don't sort by match)", isOn: $draft.fixedOrder)
            }
            listItems
        case .scriptFilter:
            keywordSection(argument: true, optionalKeyword: true)
            Section("Display") {
                TextField("Title", text: $draft.title)
                TextField("Subtitle", text: $draft.subtext)
            }
            scriptSection(hint: "Print Alfred JSON: {\"items\": [{\"title\": \"…\", \"arg\": \"…\"}]}")
        case .script:
            scriptSection(hint: "Its output becomes {query} for the next object.")
        case .openURL:
            Section {
                TextField("URL", text: $draft.url, prompt: Text("https://example.com/search?q={query}"))
                Toggle("Don't URL-encode {query}", isOn: $draft.skipEncode)
            }
        case .terminal:
            Section("Command (runs in your terminal app)") {
                codeEditor($draft.script)
            }
        case .conditional:
            conditionsSection
        case .argument:
            Section {
                TextField("Argument", text: $draft.argument, prompt: Text("{query}"))
                Toggle("Pass the incoming argument through unchanged", isOn: $draft.passthrough)
            }
            KeyValueEditor(title: "Variables", rows: $draft.variables)
        case .notification:
            Section {
                TextField("Title", text: $draft.notificationTitle)
                TextField("Text", text: $draft.notificationText, prompt: Text("{query}"))
            }
        case .other:
            Section { Text("Launcher can't edit this object type. Edit its info.plist directly.") }
        }
    }

    private func keywordSection(argument: Bool, optionalKeyword: Bool = false) -> some View {
        Section("Keyword") {
            TextField("Keyword", text: $draft.keyword,
                      prompt: Text(optionalKeyword ? "Leave empty when another object opens it" : "e.g. gh"))
            Toggle("Require a space after the keyword", isOn: $draft.withSpace)
            if argument {
                Picker("Argument", selection: $draft.argumentType) {
                    Text("Required").tag(0)
                    Text("Optional").tag(1)
                    Text("None").tag(2)
                }
            }
        }
    }

    private func scriptSection(hint: String) -> some View {
        Section {
            Picker("Language", selection: $draft.scriptType) {
                ForEach(ScriptLanguage.all, id: \.type) { Text($0.name).tag($0.type) }
            }
            if draft.scriptType == 8 {
                TextField("Script file", text: $draft.scriptFile, prompt: Text("Path relative to the workflow folder"))
            } else {
                Picker("Input", selection: $draft.argumentMode) {
                    Text("As argument ($1 or argv)").tag(1)
                    Text("Replace {query} in the script").tag(0)
                }
                codeEditor($draft.script)
            }
            openFolderButton
        } header: {
            Text("Script")
        } footer: {
            Text(hint).font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var openFolderButton: some View {
        if let directory, let vsCode = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.microsoft.VSCode") {
            Button("Open Workflow Folder in VS Code") {
                NSWorkspace.shared.open([directory], withApplicationAt: vsCode, configuration: NSWorkspace.OpenConfiguration())
            }
        }
    }

    private func codeEditor(_ text: Binding<String>) -> some View {
        CodeTextView(text: text)
            .frame(minHeight: 160)
            .padding(4)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
    }

    private var listItems: some View {
        Section("Items") {
            ForEach($draft.items) { $item in
                HStack {
                    TextField("Title", text: $item.title)
                    TextField("Subtitle", text: $item.subtitle)
                    TextField("Argument", text: $item.arg, prompt: Text("same as title"))
                    Button { draft.items.removeAll { $0.id == item.id } } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                }
                .labelsHidden()
            }
            Button("Add Item") { draft.items.append(ListItemRow(title: "", subtitle: "", arg: "")) }
        }
    }

    private var conditionsSection: some View {
        Section {
            ForEach($draft.conditions) { $c in
                HStack {
                    TextField("Input", text: $c.input, prompt: Text("{query}")).frame(width: 90)
                    Picker("", selection: $c.mode) {
                        ForEach(ConditionMatchMode.allCases, id: \.self) { Text($0.label).tag($0.rawValue) }
                        if ConditionMatchMode(rawValue: c.mode) == nil { Text("Unknown (\(c.mode))").tag(c.mode) }
                    }
                    .frame(width: 130)
                    TextField("Value", text: $c.match)
                    TextField("Label", text: $c.label, prompt: Text("label")).frame(width: 80)
                    Toggle("Aa", isOn: $c.caseSensitive).toggleStyle(.button).help("Case sensitive")
                    Button { draft.conditions.removeAll { $0.id == c.id } } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                }
                .labelsHidden()
            }
            Button("Add Condition") {
                draft.conditions.append(ConditionRow(uid: UUID().uuidString, input: "", mode: ConditionMatchMode.equal.rawValue, match: "", caseSensitive: false, label: ""))
            }
            Toggle("Show an else output", isOn: Binding(get: { !draft.hideElse }, set: { draft.hideElse = !$0 }))
            if !draft.hideElse { TextField("Else label", text: $draft.elseLabel) }
        } header: {
            Text("Conditions")
        } footer: {
            Text("The first matching condition's output runs. Each condition has its own output port.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct KeyValueEditor: View {
    let title: String
    @Binding var rows: [KeyValueRow]

    var body: some View {
        Section(title) {
            ForEach($rows) { $row in
                HStack {
                    TextField("Name", text: $row.key)
                    TextField("Value", text: $row.value)
                    Button { rows.removeAll { $0.id == row.id } } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                }
                .labelsHidden()
            }
            Button("Add Variable") { rows.append(KeyValueRow(key: "", value: "")) }
        }
    }
}

/// SwiftUI's `TextEditor` shows a permanent legacy scroll track when a mouse is connected or System Settings says "Always".
struct CodeTextView: NSViewRepresentable {
    @Binding var text: String

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        // The system resets the style when the user's scroller preference changes.
        context.coordinator.observer = NotificationCenter.default.addObserver(
            forName: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil, queue: .main
        ) { [weak scroll] _ in
            MainActor.assumeIsolated { scroll?.scrollerStyle = .overlay }
        }

        let textView = scroll.documentView as! NSTextView
        textView.delegate = context.coordinator
        textView.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        textView.drawsBackground = false
        textView.isRichText = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.string = text
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.text = $text
        let textView = scroll.documentView as! NSTextView
        if textView.string != text { textView.string = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        var observer: NSObjectProtocol?

        init(text: Binding<String>) { self.text = text }

        deinit { observer.map(NotificationCenter.default.removeObserver) }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            text.wrappedValue = textView.string
        }
    }
}
