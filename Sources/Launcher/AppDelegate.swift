import AppKit
import LauncherCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, EngineHost {
    private var engine: Engine!
    private var panel: PanelController!
    private var hotKey: HotKey!
    private var settings: SettingsWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        var config: Config
        do {
            config = try ConfigStore.loadOrCreate()
        } catch {
            showError("Couldn't read \(ConfigStore.defaultURL.path)", detail: "\(error)")
            config = Config()
        }
        engine = Engine(config: config, system: LiveSystemActions())
        engine.host = self
        engine.reloadWorkflows()
        Task.detached {
            let path = ScriptRunner.loginShellPATH()
            await MainActor.run { self.engine.path = path }
        }

        panel = PanelController(engine: engine)
        panel.onOpenSettings = { [weak self] in self?.openSettings() }
        hotKey = HotKey { [weak self] in self?.panel.toggle() }
        registerHotKey()
        buildMainMenu()

        fetchIcons()
        if CommandLine.arguments.contains("--show") { panel.show() }
        _ = requestAccessibilityIfNeeded()
    }

    func presentInput(_ context: InputContext) {
        panel.show(query: context.initialQuery, context: context)
    }

    func search(_ query: String) {
        panel.show(query: query)
    }

    private func registerHotKey() {
        let description = HotKey.describe(engine.config.hotKey)
        do throws(HotKeyError) {
            try hotKey.register(engine.config.hotKey)
        } catch {
            switch error {
            case .unknownKey(let key):
                NSLog("Launcher: unknown hotkey key %@", key)
            case .rejected(let status):
                NSLog("Launcher: couldn't register hotkey %@ (status %d)", description, status)
            }
        }
    }

    /// Text fields find ⌘C, ⌘V, ⌘X, ⌘A and ⌘Z through the main menu, so an app without one can't copy or paste.
    private func buildMainMenu() {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let editItem = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        editItem.submenu = edit
        let app = NSMenu(title: "Launcher")
        app.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "Close Settings", action: #selector(closeSettings), keyEquivalent: "q").target = self
        app.addItem(withTitle: "Quit Launcher", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        let appItem = NSMenuItem(title: "Launcher", action: nil, keyEquivalent: "")
        appItem.submenu = app
        let file = NSMenu(title: "File")
        file.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let fileItem = NSMenuItem(title: "File", action: nil, keyEquivalent: "")
        fileItem.submenu = file
        let main = NSMenu()
        main.addItem(appItem)
        main.addItem(fileItem)
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    @objc private func closeSettings() { settings?.close() }

    @objc func openSettings() {
        if settings == nil {
            let model = SettingsModel(config: engine.config)
            model.onChange = { [weak self] config in self?.apply(config) }
            model.onRecordingChange = { [weak self] recording in
                guard let self else { return }
                if recording { self.hotKey.unregister() } else { self.registerHotKey() }
            }
            model.editor.onSaved = { [weak self] in
                guard let self else { return }
                self.engine.reloadWorkflows()
                self.settings?.model.workflows = self.engine.workflows
            }
            settings = SettingsWindowController(model: model)
        }
        guard let settings else { return }
        settings.model.flushSave()
        if let fresh = try? ConfigStore.load(), fresh != engine.config {
            engine.update(config: fresh)
            registerHotKey()
        }
        settings.model.replaceWithoutSaving(engine.config)
        settings.model.workflows = engine.workflows
        settings.model.editor.reload(folders: engine.config.workflowURLs)
        settings.show()
    }

    private func fetchIcons() {
        let templates = engine.config.webSearches.map(\.url)
        Task.detached { await FaviconStore.fetchMissing(for: templates) }
    }

    private func apply(_ config: Config) {
        do {
            try ConfigStore.save(config)
        } catch {
            settings?.model.error = "Couldn't save config: \(error.localizedDescription)"
            return
        }
        let hotKeyChanged = config.hotKey != engine.config.hotKey
        let foldersChanged = config.workflowDirectories != engine.config.workflowDirectories
        if foldersChanged { engine.update(config: config) } else { engine.setConfig(config) }
        fetchIcons()
        settings?.model.workflows = engine.workflows
        if hotKeyChanged && settings?.model.recordingHotKey != true {
            registerHotKey()
        }
    }

    @objc private func reloadConfig() {
        do {
            engine.update(config: try ConfigStore.load())
            settings?.model.replaceWithoutSaving(engine.config)
            fetchIcons()
            registerHotKey()
        } catch {
            showError("Config has an error", detail: "\(error)")
        }
    }

    private func showError(_ message: String, detail: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        NSApp.activate()
        alert.runModal()
    }
}
