import AppKit
import LauncherCore
import ServiceManagement
import SwiftUI

/// Edits a copy of the config and saves it on every change.
@MainActor
final class SettingsModel: ObservableObject {
    @Published var config: Config {
        didSet {
            guard config != oldValue, !suppressSave else { return }
            scheduleSave()
            if config.workflowDirectories != oldValue.workflowDirectories { editor.reload(folders: config.workflowURLs) }
        }
    }
    @Published var workflows: [Workflow] = []
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled
    @Published var recordingHotKey = false {
        didSet { onRecordingChange(recordingHotKey) }
    }
    @Published var error: String?
    let editor = WorkflowEditorModel()
    @Published var tab = "general"

    var onChange: (Config) -> Void = { _ in }
    private var saveTask: Task<Void, Never>?

    /// Saves after typing pauses, so half-typed values aren't applied on every keystroke.
    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard let self, !Task.isCancelled else { return }
            self.onChange(self.config)
        }
    }

    func flushSave() {
        guard let task = saveTask else { return }
        task.cancel()
        saveTask = nil
        onChange(config)
    }

    /// Replaces the config without saving it, e.g. after it was reloaded from disk.
    func load(_ newConfig: Config) {
        saveTask?.cancel()
        let foldersChanged = newConfig.workflowDirectories != config.workflowDirectories
        suppressSave = true
        config = newConfig
        suppressSave = false
        if foldersChanged { editor.reload(folders: newConfig.workflowURLs) }
    }
    private var suppressSave = false
    var onRecordingChange: (Bool) -> Void = { _ in }

    init(config: Config) {
        self.config = config
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            error = nil
        } catch {
            self.error = "Launch at Login: \(error.localizedDescription)"
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}

struct SettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        TabView(selection: $model.tab) {
            GeneralSettings(model: model)
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag("general")
            WebSearchSettings(model: model)
                .tabItem { Label("Web Search", systemImage: "magnifyingglass") }
                .tag("websearch")
            WorkflowEditorView(model: model.editor, settings: model)
                .tabItem { Label("Workflows", systemImage: "gearshape.2") }
                .tag("workflows")
        }
        .padding(12)
        .frame(minWidth: 900, minHeight: 560)
    }
}

// MARK: - General

struct GeneralSettings: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            LabeledContent("Launcher hotkey") {
                HStack {
                    HotKeyRecorder(model: model)
                    if model.recordingHotKey {
                        Text("Press the new shortcut, or Esc to cancel")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Picker("Terminal for workflows", selection: $model.config.terminal) {
                Text("iTerm").tag("iTerm")
                Text("Terminal").tag("Terminal")
            }
            Stepper("Maximum results: \(model.config.maxResults)", value: $model.config.maxResults, in: 5...50)
            Toggle("Launch at login", isOn: Binding(
                get: { model.launchAtLogin },
                set: { model.setLaunchAtLogin($0) }
            ))
            LabeledContent("Config file") {
                HStack {
                    Text(ConfigStore.defaultURL.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                        .foregroundStyle(.secondary).textSelection(.enabled)
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([ConfigStore.defaultURL])
                    }
                }
            }
            if let error = model.error {
                Text(error).foregroundStyle(.red)
            }
        }
        .formStyle(.grouped)
    }
}

/// A button that records the next key press with modifiers.
struct HotKeyRecorder: View {
    @ObservedObject var model: SettingsModel
    @State private var monitor: Any?

    var body: some View {
        Button(model.recordingHotKey ? "Recording…" : HotKey.describe(model.config.hotKey)) {
            model.recordingHotKey ? stop() : start()
        }
        .frame(minWidth: 120)
        .onDisappear(perform: stop)
        .onChange(of: model.recordingHotKey) { _, recording in
            if !recording, let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }
    }

    private func start() {
        model.recordingHotKey = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { stop(); return nil }  // Esc
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            var modifiers: [String] = []
            if flags.contains(.control) { modifiers.append("control") }
            if flags.contains(.option) { modifiers.append("option") }
            if flags.contains(.shift) { modifiers.append("shift") }
            if flags.contains(.command) { modifiers.append("cmd") }
            // A global hotkey needs at least one modifier other than Shift.
            guard modifiers.contains(where: { $0 != "shift" }) else { NSSound.beep(); return nil }
            let key = KeyCodes.name(for: Int(event.keyCode)) ?? String(event.keyCode)
            model.config.hotKey = HotKeyConfig(key: key, modifiers: modifiers)
            stop()
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if model.recordingHotKey { model.recordingHotKey = false }
    }
}

// MARK: - Web Search

struct WebSearchSettings: View {
    @ObservedObject var model: SettingsModel
    @State private var selection: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Type the keyword, a space, then your search. Use {query} in the URL where the search text goes. Fallbacks appear, in this order, when nothing else matches.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Table(of: IndexRow.self, selection: $selection) {
                TableColumn("On") { row in
                    Toggle("", isOn: field(row.id, \.enabled, false)).labelsHidden()
                }
                .width(28)
                TableColumn("Icon") { row in
                    SearchIconButton(search: model.config.webSearches[safe: row.id]) { path in
                        if model.config.webSearches.indices.contains(row.id) { model.config.webSearches[row.id].icon = path }
                    }
                }
                .width(34)
                TableColumn("Keyword") { row in
                    TextField("keyword", text: field(row.id, \.keyword, ""))
                }
                .width(min: 70, ideal: 90)
                TableColumn("Title") { row in
                    TextField("Title", text: field(row.id, \.title, ""))
                }
                .width(min: 100, ideal: 150)
                TableColumn("URL") { row in
                    TextField("https://example.com/?q={query}", text: field(row.id, \.url, ""))
                }
                TableColumn("Fallback") { row in
                    Toggle("", isOn: field(row.id, \.fallback, false)).labelsHidden()
                }
                .width(56)
            } rows: {
                ForEach(model.config.webSearches.indices, id: \.self) { TableRow(IndexRow(id: $0)) }
            }

            HStack(spacing: 4) {
                Button { add() } label: { Image(systemName: "plus") }
                Button { remove() } label: { Image(systemName: "minus") }
                    .disabled(selection == nil)
                Divider().frame(height: 16)
                Button { move(-1) } label: { Image(systemName: "arrow.up") }
                    .disabled((selection ?? 0) <= 0)
                Button { move(1) } label: { Image(systemName: "arrow.down") }
                    .disabled(selection.map { $0 >= model.config.webSearches.count - 1 } ?? true)
            }
            .buttonStyle(.borderless)
        }
    }

    /// A binding to one field of row `i` that tolerates the row being removed mid-edit.
    private func field<T>(_ i: Int, _ key: WritableKeyPath<WebSearch, T>, _ fallback: T) -> Binding<T> {
        Binding(
            get: { model.config.webSearches.indices.contains(i) ? model.config.webSearches[i][keyPath: key] : fallback },
            set: { if model.config.webSearches.indices.contains(i) { model.config.webSearches[i][keyPath: key] = $0 } }
        )
    }

    private func add() {
        model.config.webSearches.append(WebSearch(keyword: "new", title: "New Search", url: "https://www.google.com/search?q={query}"))
        selection = model.config.webSearches.count - 1
    }

    private func remove() {
        guard let i = selection, model.config.webSearches.indices.contains(i) else { return }
        selection = nil
        // End any text edit first so it can't write into a row that no longer exists.
        NSApp.keyWindow?.makeFirstResponder(nil)
        model.config.webSearches.remove(at: i)
    }

    private func move(_ delta: Int) {
        guard let i = selection else { return }
        let j = i + delta
        guard model.config.webSearches.indices.contains(j) else { return }
        model.config.webSearches.swapAt(i, j)
        selection = j
    }
}

/// The icon cell of a web search row. Click to choose an image; right-click to reset.
struct SearchIconButton: View {
    let search: WebSearch?
    let onChange: (String?) -> Void

    var body: some View {
        Button(action: choose) {
            Image(nsImage: IconCache.image(for: search?.resultIcon ?? .symbol("magnifyingglass")))
                .resizable().aspectRatio(contentMode: .fit).frame(width: 18, height: 18)
        }
        .buttonStyle(.borderless)
        .help("Choose an icon image")
        .contextMenu {
            Button("Choose Image…", action: choose)
            Button("Use the Site's Icon") { onChange("") }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        onChange(url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

/// Table rows need Identifiable values; this wraps an array index.
struct IndexRow: Identifiable, Hashable {
    let id: Int
}

// MARK: - Window

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    let model: SettingsModel
    private var window: NSWindow?

    init(model: SettingsModel) {
        self.model = model
    }

    func show() {
        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1180, height: 760),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered, defer: false
            )
            window.title = "Launcher Settings"
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: SettingsView(model: model))
            window.center()
            window.setFrameAutosaveName("LauncherSettings")
            window.delegate = self
            self.window = window
        }
        NSApp.setActivationPolicy(.regular)  // so the window gets a Dock icon and can take focus
        // macOS may refuse activation when the request didn't come from a key press, so also
        // bring the window forward directly.
        window?.orderFrontRegardless()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func windowWillClose(_ notification: Notification) {
        model.recordingHotKey = false
        model.flushSave()
        NSApp.setActivationPolicy(.accessory)
    }
}
