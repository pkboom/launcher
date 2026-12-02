import AppKit
import LauncherCore
import SwiftUI

/// Alfred-style workflow editor: workflow list on the left, node canvas on the right.
struct WorkflowEditorView: View {
    @ObservedObject var model: WorkflowEditorModel
    @ObservedObject var settings: SettingsModel
    @State private var editingNode: String?
    @State private var newName = ""
    @State private var askingName = false
    @State private var confirmingDelete = false
    @State private var showingFolders = false
    @State private var showingDetails = false

    var body: some View {
        HSplitView {
            sidebar
                .frame(minWidth: 220, idealWidth: 260, maxWidth: 340)
            detail
                .frame(minWidth: 500, maxWidth: .infinity, maxHeight: .infinity)
        }
        .sheet(item: Binding(get: { editingNode.map(NodeID.init) }, set: { editingNode = $0?.id })) { id in
            if let object = model.document?.object(id.id) {
                ObjectEditorSheet(object: object) { config in
                    model.edit { $0.updateConfig(id.id, config) }
                }
            }
        }
        .alert("New Workflow", isPresented: $askingName) {
            TextField("Name", text: $newName)
            Button("Create") { model.createWorkflow(named: newName) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The workflow is saved in \(model.folders.first.map(Self.display) ?? "your workflow folder").")
        }
        .confirmationDialog(
            "Move “\(model.document?.name ?? "")” to the Trash?", isPresented: $confirmingDelete
        ) {
            Button("Move to Trash", role: .destructive) { model.deleteSelectedWorkflow() }
        }
        .alert("Error", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("OK") { model.error = nil }
        } message: {
            Text(model.error ?? "")
        }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            List(model.entries, selection: $model.selectedDirectory) { entry in
                HStack(spacing: 12) {
                    if let path = entry.iconPath, let image = NSImage(contentsOfFile: path) {
                        Image(nsImage: image).resizable().aspectRatio(contentMode: .fit).frame(width: 36, height: 36)
                    } else {
                        Image(systemName: "gearshape.2").font(.system(size: 24)).frame(width: 36, height: 36)
                    }
                    Text(entry.name).font(.system(size: 16)).lineLimit(1)
                        .foregroundStyle(entry.disabled ? .secondary : .primary)
                }
                .padding(.vertical, 5)
                .tag(entry.directory)
            }
            Divider()
            HStack(spacing: 2) {
                Button { newName = ""; askingName = true } label: { Image(systemName: "plus").frame(width: 22, height: 20) }
                    .help("New workflow")
                Button { confirmingDelete = true } label: { Image(systemName: "minus").frame(width: 22, height: 20) }
                    .disabled(model.selectedDirectory == nil)
                    .help("Move the workflow to the Trash")
                Spacer()
                Button { showingFolders = true } label: { Image(systemName: "folder").frame(width: 22, height: 20) }
                    .help("Workflow folders")
                    .popover(isPresented: $showingFolders) { FolderList(settings: settings).padding().frame(width: 460) }
            }
            .buttonStyle(.borderless)
            .padding(6)
        }
    }

    // MARK: Detail

    @ViewBuilder
    private var detail: some View {
        if let doc = model.document {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    TextField("Name", text: Binding(
                        get: { doc.name },
                        set: { name in model.edit { $0.name = name } }
                    ))
                    .textFieldStyle(.plain)
                    .font(.title3.weight(.semibold))
                    Toggle("Enabled", isOn: Binding(
                        get: { !doc.disabled },
                        set: { on in model.edit { $0.disabled = !on } }
                    ))
                    .toggleStyle(.switch).controlSize(.small)
                    addMenu
                    Button { showingDetails = true } label: { Image(systemName: "info.circle") }
                        .help("Bundle ID and workflow variables")
                        .popover(isPresented: $showingDetails) { WorkflowDetails(model: model).padding().frame(width: 420) }
                    Button { model.deleteSelection() } label: { Image(systemName: "trash") }
                        .disabled(model.selection.isEmpty)
                        .help("Delete the selected objects")
                    Button { NSWorkspace.shared.activateFileViewerSelecting([doc.directory]) } label: { Image(systemName: "folder") }
                        .help("Show in Finder")
                }
                .buttonStyle(.borderless)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                Divider()
                ZStack {
                    WorkflowCanvas(model: model, editingNode: $editingNode)
                    if doc.objects.isEmpty {
                        Text("Add an object with the + menu. Start with a Keyword, List Filter, or Script Filter.")
                            .foregroundStyle(.secondary)
                            .allowsHitTesting(false)
                    }
                }
            }
        } else {
            Text(model.entries.isEmpty ? "No workflows yet. Click + to create one." : "Select a workflow.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var addMenu: some View {
        Menu {
            Section("Inputs") {
                addButton("Keyword", "alfred.workflow.input.keyword")
                addButton("List Filter", "alfred.workflow.input.listfilter")
                addButton("Script Filter", "alfred.workflow.input.scriptfilter")
            }
            Section("Actions") {
                addButton("Run Script", "alfred.workflow.action.script")
                addButton("Open URL", "alfred.workflow.action.openurl")
                addButton("Terminal Command", "alfred.workflow.action.terminalcommand")
            }
            Section("Utilities") {
                addButton("Conditional", "alfred.workflow.utility.conditional")
                addButton("Arg and Vars", "alfred.workflow.utility.argument")
            }
            Section("Outputs") {
                addButton("Post Notification", "alfred.workflow.output.notification")
            }
        } label: {
            Image(systemName: "plus")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Add an object")
    }

    private func addButton(_ title: String, _ type: String) -> some View {
        Button(title) {
            model.addObject(type: type)
            editingNode = model.lastAdded
        }
    }

    static func display(_ url: URL) -> String {
        url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }
}

private struct NodeID: Identifiable {
    let id: String
}

/// Bundle ID and workflow-wide variables.
struct WorkflowDetails: View {
    @ObservedObject var model: WorkflowEditorModel
    @State private var rows: [KeyValueRow] = []
    @State private var bundleID = ""

    var body: some View {
        Form {
            TextField("Bundle ID", text: $bundleID)
                .onSubmit { model.edit { $0.bundleID = bundleID } }
            KeyValueEditor(title: "Workflow variables", rows: $rows)
        }
        .formStyle(.grouped)
        .frame(minHeight: 260)
        .onAppear {
            bundleID = model.document?.bundleID ?? ""
            rows = (model.document?.variables ?? [:]).map { KeyValueRow(key: $0.key, value: $0.value) }.sorted { $0.key < $1.key }
        }
        .onDisappear {
            let vars = Dictionary(rows.filter { !$0.key.isEmpty }.map { ($0.key, $0.value) }) { a, _ in a }
            let id = bundleID
            model.edit {
                $0.variables = vars
                if !id.isEmpty { $0.bundleID = id }
            }
        }
    }
}

/// The folders Launcher loads workflows from.
struct FolderList: View {
    @ObservedObject var settings: SettingsModel
    @State private var selection: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Workflow folders").font(.headline)
            Text("Launcher loads every workflow folder (one with an info.plist) inside these folders. New workflows go in the first one.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            List(selection: $selection) {
                ForEach(settings.config.workflowDirectories.indices, id: \.self) { i in
                    Text(settings.config.workflowDirectories[i]).tag(i)
                }
            }
            .frame(height: 100)
            HStack(spacing: 4) {
                Button { add() } label: { Image(systemName: "plus") }
                Button { remove() } label: { Image(systemName: "minus") }.disabled(selection == nil)
            }
            .buttonStyle(.borderless)
        }
    }

    private func add() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let path = WorkflowEditorView.display(url)
        if !settings.config.workflowDirectories.contains(path) { settings.config.workflowDirectories.append(path) }
    }

    private func remove() {
        guard let i = selection, settings.config.workflowDirectories.indices.contains(i) else { return }
        selection = nil
        settings.config.workflowDirectories.remove(at: i)
    }
}
