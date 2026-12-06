import AppKit

func unsetInheritedClaudeCodeVariables() {
    for name in ProcessInfo.processInfo.environment.keys where name.hasPrefix("CLAUDE") {
        unsetenv(name)
    }
}

unsetInheritedClaudeCodeVariables()

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
