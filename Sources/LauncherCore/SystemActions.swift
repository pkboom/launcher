import AppKit
import Foundation

/// Side effects the engine needs from the system. Tests swap in a recorder.
@MainActor
public protocol SystemActions: AnyObject {
    /// Opens the URL. With `submit`, presses Return once the focused text box holds it.
    func open(_ url: URL, submit: String?)
    func copy(_ text: String)
    func notify(title: String, text: String)
    func runInTerminal(_ command: String, app: String)
    func run(_ command: SystemCommand)
}

extension SystemActions {
    public func open(_ url: URL) { open(url, submit: nil) }
}

@MainActor
public final class LiveSystemActions: SystemActions {
    public init() {}

    public func open(_ url: URL, submit: String?) {
        NSWorkspace.shared.open(url)
        if let submit { AutoSubmit.start(url: url, text: submit) }
    }

    public func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    public func notify(title: String, text: String) {
        Self.osascript("""
        on run argv
            display notification (item 2 of argv) with title (item 1 of argv)
        end run
        """, title, text)
    }

    public func runInTerminal(_ command: String, app: String) {
        if app.lowercased().hasPrefix("iterm") {
            Self.osascript("""
            on run argv
                set cmd to item 1 of argv
                set wasRunning to application "iTerm" is running
                tell application "iTerm"
                    activate
                    if not wasRunning then
                        repeat 100 times
                            if (count of windows) > 0 then exit repeat
                            delay 0.05
                        end repeat
                    end if
                    if (count of windows) = 0 then
                        create window with default profile
                    else if wasRunning then
                        tell current window to create tab with default profile
                    end if
                    tell current session of current window to write text cmd
                end tell
            end run
            """, command)
        } else {
            Self.osascript("""
            on run argv
                tell application "Terminal"
                    activate
                    do script (item 1 of argv)
                end tell
            end run
            """, command)
        }
    }

    public func run(_ command: SystemCommand) {
        switch command {
        case .shutDown: Self.osascript(#"tell application "System Events" to shut down"#)
        }
    }

    static func osascript(_ source: String, _ arguments: String...) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", source, "--"] + arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
    }
}
