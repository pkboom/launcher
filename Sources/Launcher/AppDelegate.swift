import AppKit
import LauncherCore
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, EngineHost {
    private var engine: Engine!
    private var panel: PanelController!
    private var hotKey: HotKey!
    private var statusItem: NSStatusItem!
    private var hotKeyStatus = ""
    private var settings: SettingsWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        var config: Config
        do {
            config = try ConfigStore.loadOrCreate()
        } catch {
            showError("Couldn't read \(ConfigStore.defaultURL.path)", detail: "\(error)")
            config = Config()
        }
        if let adopted = AlfredImporter().adoptIcons(into: config) {
            config = adopted
            try? ConfigStore.save(config)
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
        buildStatusItem()

        fetchIcons()
        if CommandLine.arguments.contains("--show") { panel.show() }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == "launcher" {
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            switch url.host {
            case "search": search(items.first { $0.name == "q" }?.value ?? "")
            case "reload": reloadConfig()
            case "settings":
                openSettings()
                if let tab = items.first(where: { $0.name == "tab" })?.value { settings?.model.tab = tab }
            default: panel.show()
            }
        }
    }

    // MARK: EngineHost

    func presentInput(_ context: InputContext) {
        panel.show(query: context.initialQuery, context: context)
    }

    func search(_ query: String) {
        panel.show(query: query)
    }

    // MARK: Menu bar

    private func registerHotKey() {
        let description = HotKey.describe(engine.config.hotKey)
        if hotKey.register(engine.config.hotKey) {
            hotKeyStatus = "Show Launcher (\(description))"
        } else {
            hotKeyStatus = "Hotkey \(description) is unavailable. Quit Alfred or change it in the config."
            NSLog("Launcher: couldn't register hotkey %@", description)
        }
    }

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Launcher")
        rebuildMenu()
    }

    private func rebuildMenu() {
        let menu = NSMenu()
        menu.addItem(withTitle: hotKeyStatus, action: #selector(showPanel), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Edit Config File…", action: #selector(editConfig), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Reload Config", action: #selector(reloadConfig), keyEquivalent: "r").target = self
        menu.addItem(withTitle: "Open Workflows Folder", action: #selector(openWorkflows), keyEquivalent: "").target = self
        let login = menu.addItem(withTitle: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Launcher", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    @objc private func showPanel() { panel.show() }

    @objc func openSettings() {
        if settings == nil {
            let model = SettingsModel(config: engine.config)
            model.onChange = { [weak self] config in self?.apply(config) }
            model.onRecordingChange = { [weak self] recording in
                guard let self else { return }
                // Release the global hotkey while recording so pressing it doesn't toggle the launcher.
                if recording { self.hotKey.unregister() } else { self.registerHotKey(); self.rebuildMenu() }
            }
            model.editor.onSaved = { [weak self] in
                guard let self else { return }
                self.engine.reloadWorkflows()
                self.settings?.model.workflows = self.engine.workflows
            }
            settings = SettingsWindowController(model: model)
        }
        guard let settings else { return }
        if let fresh = try? ConfigStore.load(), fresh != engine.config {
            engine.update(config: fresh)
            registerHotKey()
            rebuildMenu()
        }
        settings.model.load(engine.config)
        settings.model.workflows = engine.workflows
        settings.model.editor.reload(folders: engine.config.workflowURLs)
        settings.show()
    }

    private func fetchIcons() {
        let templates = engine.config.webSearches.map(\.url)
        Task.detached { await FaviconStore.fetchMissing(for: templates) }
    }

    /// Saves a config edited in Settings and applies it right away.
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
            rebuildMenu()
        }
    }

    @objc private func editConfig() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-t", ConfigStore.defaultURL.path]
        try? process.run()
    }

    @objc private func reloadConfig() {
        do {
            engine.update(config: try ConfigStore.load())
            settings?.model.load(engine.config)
            fetchIcons()
            registerHotKey()
            rebuildMenu()
        } catch {
            showError("Config has an error", detail: "\(error)")
        }
    }

    @objc private func openWorkflows() {
        for url in engine.config.workflowURLs {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        if let first = engine.config.workflowURLs.first { NSWorkspace.shared.open(first) }
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            showError("Couldn't change Launch at Login", detail: "\(error)")
        }
        rebuildMenu()
    }

    private func showError(_ message: String, detail: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        NSApp.activate()
        alert.runModal()
    }
}
