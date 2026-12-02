import AppKit
import LauncherCore

/// `Launcher --query "co tod"` prints the results for a query and exits.
/// Add `--perform N` to run result N (1-based), including any workflow it starts.
@MainActor
func runCommandLine(_ args: [String]) async -> Int32 {
    guard let i = args.firstIndex(of: "--query"), i + 1 < args.count else { return 64 }
    let query = args[i + 1]
    let config = (try? ConfigStore.loadOrCreate()) ?? Config()
    let engine = Engine(config: config, system: LiveSystemActions())
    engine.path = ScriptRunner.loginShellPATH()
    engine.log = { FileHandle.standardError.write(Data(("\($0)\n").utf8)) }
    engine.reloadWorkflows()

    let results = await engine.results(for: query)
    for (n, item) in results.enumerated() {
        print("\(n + 1). \(item.title)\(item.subtitle.isEmpty ? "" : "  —  \(item.subtitle)")")
        print("   \(item.action)")
    }
    if let p = args.firstIndex(of: "--perform"), p + 1 < args.count, let n = Int(args[p + 1]),
       results.indices.contains(n - 1) {
        let (outcome, task) = engine.perform(results[n - 1])
        print("outcome: \(outcome)")
        await task?.value
    }
    return 0
}

let arguments = CommandLine.arguments
if arguments.contains("--query") {
    Task { @MainActor in exit(await runCommandLine(arguments)) }
    RunLoop.main.run()
} else {
    MainActor.assumeIsolated {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}
