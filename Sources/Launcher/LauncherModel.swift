import AppKit
import LauncherCore

/// State behind the launcher window: query, results, selection.
@MainActor
final class LauncherModel: ObservableObject {
    @Published var query = "" {
        didSet { if query != oldValue { refresh() } }
    }
    @Published private(set) var results: [ResultItem] = []
    @Published var selection = 0
    @Published private(set) var context: InputContext?

    let engine: Engine
    weak var field: NSTextField?
    var onHide: () -> Void = {}
    var onResultsChanged: () -> Void = {}

    private var searchTask: Task<Void, Never>?
    private var generation = 0

    init(engine: Engine) {
        self.engine = engine
    }

    func reset(query newQuery: String, context newContext: InputContext?) {
        context = newContext
        if query == newQuery { refresh() } else { query = newQuery }
    }

    func clear() {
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
            results = Array(items.prefix(engine.config.maxResults))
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
        let (outcome, _) = engine.perform(results[i])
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
        if context != nil {
            context = nil
            if query.isEmpty { refresh() } else { query = "" }
        } else {
            onHide()
        }
    }

    private func setQueryMovingCursor(_ text: String) {
        query = text
        if let field {
            field.stringValue = text
            field.currentEditor()?.selectedRange = NSRange(location: (text as NSString).length, length: 0)
        }
    }
}
