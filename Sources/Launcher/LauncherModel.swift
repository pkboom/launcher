import AppKit
import Dictation
import LauncherCore

@MainActor
final class LauncherModel: ObservableObject {
    static let maxResults = 20

    var lineCount: Int { 1 + query.filter(\.isNewline).count }
    @Published var query = "" {
        didSet {
            guard query != oldValue else { return }
            if 1 + oldValue.filter(\.isNewline).count != lineCount { onResultsChanged() }
            refresh()
        }
    }
    @Published private(set) var results: [ResultItem] = []
    @Published var selection = 0
    @Published private(set) var context: InputContext?

    enum VoicePhase { case idle, awaitingPermission, starting, recording, transcribing }
    @Published private(set) var voice: VoicePhase = .idle
    @Published private(set) var voiceError: String?
    private var permissionRequest: Task<Void, Never>?

    let engine: Engine
    private var dictation: Dictation!
    private var dictationLocale: String?
    weak var field: NSTextField?
    var onHide: () -> Void = {}
    var onResultsChanged: () -> Void = {}
    var holdPanelOpen: (() async -> Void) async -> Void = { await $0() }

    private var searchTask: Task<Void, Never>?
    private var generation = 0

    init(engine: Engine) {
        self.engine = engine
        refreshDictation()
    }

    func prepareVoice() {
        refreshDictation()
        dictation.prepare()
    }

    func reset(query newQuery: String, context newContext: InputContext?) {
        context = newContext
        if query == newQuery { refresh() } else { query = newQuery }
    }

    func clear() {
        cancelVoice()
        searchTask?.cancel()
        context = nil
        query = ""
        results = []
        selection = 0
    }

    func refresh() {
        searchTask?.cancel()
        generation += 1
        let current = generation
        let q = query, ctx = context
        searchTask = Task {
            let items = await engine.results(for: q, context: ctx)
            guard current == generation, !Task.isCancelled else { return }
            results = Array(items.prefix(Self.maxResults))
            selection = 0
            onResultsChanged()
        }
    }

    func move(_ delta: Int) {
        guard !results.isEmpty else { return }
        selection = (selection + delta + results.count) % results.count
    }

    func submit(index: Int? = nil) {
        let i = index ?? selection
        guard results.indices.contains(i) else { return }
        let (outcome, _) = engine.perform(results[i], query: context == nil ? query : nil)
        switch outcome {
        case .setQuery(let text): setQueryMovingCursor(text)
        case .hide: onHide()
        case .none: break
        }
    }

    func autocomplete() {
        guard results.indices.contains(selection), let text = results[selection].autocomplete else { return }
        setQueryMovingCursor(text)
    }

    func escape() {
        if voice != .idle {
            cancelVoice()
        } else if context != nil {
            context = nil
            if query.isEmpty { refresh() } else { query = "" }
        } else {
            onHide()
        }
    }

    func toggleVoice() {
        switch voice {
        case .idle: startVoice()
        case .recording: finishVoice()
        case .awaitingPermission, .starting, .transcribing: break
        }
    }

    func cancelVoice() {
        guard voice != .idle else { return }
        voice = .idle
        dictation.cancel()
    }

    private func refreshDictation() {
        let locale = engine.config.dictationLocale
        guard locale != dictationLocale, voice == .idle else { return }
        dictationLocale = locale
        dictation = Dictation(locale: Locale(identifier: locale))
        dictation.onFailure = { [weak self] in self?.failVoice($0) }
    }

    private func startVoice() {
        voiceError = nil
        refreshDictation()
        guard Dictation.needsPermissionPrompt else { return beginRecording() }
        voice = .awaitingPermission
        guard permissionRequest == nil else { return }
        permissionRequest = Task {
            await holdPanelOpen { await Dictation.requestPermissions() }
            permissionRequest = nil
            if voice == .awaitingPermission { beginRecording() }
        }
    }

    private func beginRecording() {
        voice = .starting
        Task {
            do {
                try await dictation.start()
                voice = .recording
            } catch DictationError.superseded {
            } catch {
                failVoice(error)
            }
        }
    }

    private func finishVoice() {
        voice = .transcribing
        Task {
            do {
                let text = try await dictation.stop()
                voice = .idle
                guard !text.isEmpty else { return }
                var newQuery = query
                TranscriptJoiner.append(text, to: &newQuery)
                setQueryMovingCursor(newQuery)
            } catch DictationError.superseded {
            } catch {
                failVoice(error)
            }
        }
    }

    private func failVoice(_ error: Error) {
        voice = .idle
        voiceError = error.localizedDescription
        NSSound.beep()
    }

    private func setQueryMovingCursor(_ text: String) {
        query = text
        if let field {
            field.stringValue = text
            field.currentEditor()?.selectedRange = NSRange(location: (text as NSString).length, length: 0)
        }
    }
}
