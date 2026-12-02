import AppKit
import LauncherCore

/// One workflow folder shown in the editor's sidebar.
struct WorkflowEntry: Identifiable, Hashable {
    let directory: URL
    let name: String
    let disabled: Bool
    var id: URL { directory }

    var iconPath: String? {
        let path = directory.appendingPathComponent("icon.png").path
        return FileManager.default.fileExists(atPath: path) ? path : nil
    }
}

/// State for the visual workflow editor. Every change is written to info.plist right away.
@MainActor
final class WorkflowEditorModel: ObservableObject {
    @Published private(set) var entries: [WorkflowEntry] = []
    @Published var selectedDirectory: URL? {
        didSet { if selectedDirectory != oldValue { open(selectedDirectory) } }
    }
    @Published private(set) var document: WorkflowDocument?
    @Published var selection: Set<String> = []
    /// The object most recently added, so the editor can open it for editing.
    private(set) var lastAdded: String?
    @Published var error: String?

    var folders: [URL] = []
    /// Called after each save so the launcher reloads workflows.
    var onSaved: () -> Void = {}

    func reload(folders: [URL]) {
        self.folders = folders
        let fm = FileManager.default
        var found: [WorkflowEntry] = []
        for folder in folders {
            let children = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            for dir in children where fm.fileExists(atPath: dir.appendingPathComponent("info.plist").path) {
                guard let doc = try? WorkflowDocument.load(from: dir) else { continue }
                found.append(WorkflowEntry(directory: dir, name: doc.name, disabled: doc.disabled))
            }
        }
        entries = found.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        if let selected = selectedDirectory, !entries.contains(where: { $0.directory == selected }) {
            selectedDirectory = nil
        }
        if selectedDirectory == nil { selectedDirectory = entries.first?.directory }
    }

    private func open(_ directory: URL?) {
        selection = []
        guard let directory else { document = nil; return }
        do {
            document = try WorkflowDocument.load(from: directory)
        } catch {
            document = nil
            self.error = "Couldn't open workflow: \(error.localizedDescription)"
        }
    }

    // MARK: Workflows

    func createWorkflow(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        guard let folder = folders.first else {
            error = "Add a workflow folder first."
            return
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let doc = try WorkflowDocument.create(in: folder, name: trimmed)
            onSaved()
            reload(folders: folders)
            selectedDirectory = doc.directory
        } catch {
            self.error = "Couldn't create workflow: \(error.localizedDescription)"
        }
    }

    func deleteSelectedWorkflow() {
        guard let dir = selectedDirectory else { return }
        do {
            try FileManager.default.trashItem(at: dir, resultingItemURL: nil)
            selectedDirectory = nil
            onSaved()
            reload(folders: folders)
        } catch {
            self.error = "Couldn't move the workflow to the Trash: \(error.localizedDescription)"
        }
    }

    // MARK: Editing

    /// Applies a change to the open document and saves it.
    func edit(_ change: (inout WorkflowDocument) -> Void) {
        guard var doc = document else { return }
        change(&doc)
        document = doc
        save()
    }

    func save() {
        guard let doc = document else { return }
        do {
            try doc.save()
            if let i = entries.firstIndex(where: { $0.directory == doc.directory }),
               entries[i].name != doc.name || entries[i].disabled != doc.disabled {
                entries[i] = WorkflowEntry(directory: doc.directory, name: doc.name, disabled: doc.disabled)
            }
            onSaved()
        } catch {
            self.error = "Couldn't save: \(error.localizedDescription)"
        }
    }

    func addObject(type: String) {
        guard let doc = document else { return }
        // Place new nodes to the right of the rightmost node.
        let frames = doc.objects.map { NodeGeometry.frame(for: $0, in: doc) }
        let x = (frames.map(\.maxX).max() ?? 0) + 60
        let y = frames.map(\.minY).min() ?? 40
        var uid = ""
        edit { uid = $0.addObject(type: type, at: CGPoint(x: max(x, 40), y: y)) }
        selection = [uid]
        lastAdded = uid
    }

    /// Click selection. With ⇧ or ⌘ held, adds or removes the object instead of replacing the selection.
    func click(_ uid: String) {
        let flags = NSEvent.modifierFlags
        if flags.contains(.shift) || flags.contains(.command) {
            if selection.contains(uid) { selection.remove(uid) } else { selection.insert(uid) }
        } else {
            selection = [uid]
        }
    }

    func deleteSelection() {
        let doomed = selection
        guard !doomed.isEmpty else { return }
        edit { doc in for uid in doomed { doc.removeObject(uid) } }
        selection = []
    }

    /// Moves several nodes without saving: each to its drag origin plus `offset`.
    func moveLive(_ origins: [String: CGPoint], by offset: CGSize) {
        guard var doc = document else { return }
        for (uid, origin) in origins {
            doc.setPosition(CGPoint(x: max(0, origin.x + offset.width), y: max(0, origin.y + offset.height)), for: uid)
        }
        document = doc
    }
}
