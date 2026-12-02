import Foundation

/// How to run one Alfred script object.
public struct ScriptSpec: Equatable, Sendable {
    /// Alfred's language code. 0 bash, 1 php, 2 ruby, 3 python, 4 perl, 5 zsh,
    /// 6 AppleScript, 7 JavaScript for Automation, 8 external file, 9 python3, 11 zsh --no-rcs.
    public var type: Int
    public var script: String
    public var scriptFile: String
    /// 0 = substitute `{query}` into the script, 1 = pass the argument as `$1` / argv.
    public var argumentMode: Int
    public var escaping: Int

    public init(type: Int, script: String, scriptFile: String = "", argumentMode: Int = 1, escaping: Int = 0) {
        self.type = type
        self.script = script
        self.scriptFile = scriptFile
        self.argumentMode = argumentMode
        self.escaping = escaping
    }

    public init(object: WorkflowObject) {
        self.init(
            type: object.int("type"),
            script: object.string("script"),
            scriptFile: object.string("scriptfile"),
            argumentMode: object.int("scriptargtype", default: 1),
            escaping: object.int("escaping")
        )
    }
}

public struct ScriptResult: Sendable {
    public var stdout: String
    public var stderr: String
    public var status: Int32
}

/// Output collected from one pipe. Thread-safe.
private final class Output: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()
    private var finished = false

    var data: Data { lock.withLock { buffer } }

    func append(_ chunk: Data) { lock.withLock { buffer.append(chunk) } }

    /// Marks the pipe done. Returns true only the first time.
    func finish() -> Bool {
        lock.withLock {
            defer { finished = true }
            return !finished
        }
    }
}

public enum ScriptRunner {
    public static let fallbackPATH =
        "/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

    /// The PATH a login shell sees, so scripts find `node`, `code`, `jq`, …
    public static func loginShellPATH() -> String {
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: shell)
        process.arguments = ["-l", "-c", "printf %s \"$PATH\""]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return fallbackPATH }
        let deadline = Date().addingTimeInterval(3)
        while process.isRunning && Date() < deadline { usleep(20_000) }
        if process.isRunning { process.terminate(); return fallbackPATH }
        let path = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        guard !path.isEmpty else { return fallbackPATH }
        let parts = path.split(separator: ":").map(String.init)
        let extra = fallbackPATH.split(separator: ":").map(String.init).filter { !parts.contains($0) }
        return (parts + extra).joined(separator: ":")
    }

    /// Builds the executable and arguments for a spec. Returns a temp file to delete afterwards, if any.
    static func command(for spec: ScriptSpec, argument: String, directory: URL) throws
        -> (executable: String, arguments: [String], tempFile: URL?)
    {
        let substitute = spec.argumentMode == 0
        let body = substitute
            ? spec.script.replacingOccurrences(of: "{query}", with: Escaping.escape(argument, mask: spec.escaping))
            : spec.script
        let args = substitute ? [] : [argument]

        func temp(_ ext: String) throws -> URL {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("launcher-\(UUID().uuidString).\(ext)")
            try body.write(to: url, atomically: true, encoding: .utf8)
            return url
        }

        switch spec.type {
        case 1:
            let file = try temp("php")
            return ("/usr/bin/env", ["php", file.path] + args, file)
        case 2: return ("/usr/bin/ruby", ["-e", body] + args, nil)
        case 3, 9: return ("/usr/bin/env", ["python3", "-c", body] + args, nil)
        case 4: return ("/usr/bin/perl", ["-e", body] + args, nil)
        case 5: return ("/bin/zsh", ["-c", body, "zsh"] + args, nil)
        case 11: return ("/bin/zsh", ["--no-rcs", "-c", body, "zsh"] + args, nil)
        case 6:
            let file = try temp("applescript")
            return ("/usr/bin/osascript", [file.path] + args, file)
        case 7:
            let file = try temp("js")
            return ("/usr/bin/osascript", ["-l", "JavaScript", file.path] + args, file)
        case 8:
            let path = (spec.scriptFile as NSString).expandingTildeInPath
            let file = path.hasPrefix("/") ? path : directory.appendingPathComponent(path).path
            return (file, [argument], nil)
        default:
            return ("/bin/bash", ["-c", body, "bash"] + args, nil)
        }
    }

    /// Runs a script and returns its output. Cancelling the task kills the process.
    public static func run(
        _ spec: ScriptSpec, argument: String, directory: URL, environment: [String: String]
    ) async throws -> ScriptResult {
        let (executable, arguments, tempFile) = try command(for: spec, argument: argument, directory: directory)
        defer { if let tempFile { try? FileManager.default.removeItem(at: tempFile) } }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                // Collect output as it arrives. When the script exits, wait briefly for the rest,
                // then return even if a background child still holds the pipe open.
                let stdout = Output(), stderr = Output()
                let group = DispatchGroup()
                for (pipe, sink) in [(out, stdout), (err, stderr)] {
                    group.enter()
                    pipe.fileHandleForReading.readabilityHandler = { handle in
                        let chunk = handle.availableData
                        if chunk.isEmpty {
                            handle.readabilityHandler = nil
                            if sink.finish() { group.leave() }
                        } else {
                            sink.append(chunk)
                        }
                    }
                }
                process.terminationHandler = { p in
                    DispatchQueue.global().async {
                        if group.wait(timeout: .now() + 0.3) == .timedOut {
                            for (pipe, sink) in [(out, stdout), (err, stderr)] {
                                pipe.fileHandleForReading.readabilityHandler = nil
                                if sink.finish() { group.leave() }
                            }
                        }
                        continuation.resume(returning: ScriptResult(
                            stdout: String(decoding: stdout.data, as: UTF8.self),
                            stderr: String(decoding: stderr.data, as: UTF8.self),
                            status: p.terminationStatus
                        ))
                    }
                }
                do {
                    try process.run()
                } catch {
                    process.terminationHandler = nil
                    out.fileHandleForReading.readabilityHandler = nil
                    err.fileHandleForReading.readabilityHandler = nil
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }
}
