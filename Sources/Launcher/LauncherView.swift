import AppKit
import LauncherCore
import SwiftUI

enum Layout {
    static let width: CGFloat = 680
    static let searchHeight: CGFloat = 54
    static let rowHeight: CGFloat = 54
    static let visibleRows = 8
    static let cornerRadius: CGFloat = 16
    static let lineHeight: CGFloat = 34
    static let maxLines = 8

    static func searchHeight(lines: Int) -> CGFloat {
        searchHeight + CGFloat(min(max(lines, 1), maxLines) - 1) * lineHeight
    }

    static func height(rows: Int, lines: Int = 1) -> CGFloat {
        let search = searchHeight(lines: lines)
        return rows == 0 ? search : search + 1 + CGFloat(min(rows, visibleRows)) * rowHeight + 6
    }
}

struct LauncherView: View {
    @ObservedObject var model: LauncherModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(.secondary)
                SearchField(model: model)
                    .frame(height: CGFloat(min(model.lineCount, Layout.maxLines)) * Layout.lineHeight)
                if let context = model.context {
                    Image(nsImage: IconCache.image(for: context.icon))
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 40, height: 40)
                        .help(context.title)
                }
                MicButton(model: model)
            }
            .padding(.horizontal, 18)
            .frame(height: Layout.searchHeight(lines: model.lineCount))

            if !model.results.isEmpty {
                Divider()
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(model.results.enumerated()), id: \.offset) { index, item in
                                ResultRow(item: item, index: index, selected: index == model.selection)
                                    .id(index)
                                    .contentShape(Rectangle())
                                    .onTapGesture { model.submit(index: index) }
                            }
                        }
                        .padding(.vertical, 3)
                    }
                    .scrollIndicators(.never)
                    .onChange(of: model.selection) { _, new in proxy.scrollTo(new) }
                }
            }
        }
        .frame(width: Layout.width, height: Layout.height(rows: model.results.count, lines: model.lineCount), alignment: .top)
        .background(Color.white)
        .environment(\.colorScheme, .light)
        .clipShape(RoundedRectangle(cornerRadius: Layout.cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Layout.cornerRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
        )
    }
}

struct MicButton: View {
    @ObservedObject var model: LauncherModel

    var body: some View {
        Button(action: model.toggleVoice) {
            Group {
                if model.voice == .transcribing {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: model.voice == .recording ? "mic.fill" : "mic")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(model.voice == .recording ? Color.red : Color.secondary)
                        .opacity(model.voice == .starting || model.voice == .awaitingPermission ? 0.4 : 1)
                        .symbolEffect(.pulse, isActive: model.voice == .recording)
                }
            }
            .frame(width: 30, height: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { if $0 { model.prepareVoice() } }
        .help(tooltip)
    }

    private var tooltip: String {
        switch model.voice {
        case .idle: model.voiceError ?? "Dictate"
        case .awaitingPermission, .starting: "Starting the microphone"
        case .recording: "Click to stop (Esc cancels)"
        case .transcribing: "Transcribing"
        }
    }
}

struct ResultRow: View {
    let item: ResultItem
    let index: Int
    let selected: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: IconCache.image(for: item.icon))
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.system(size: 19))
                    .lineLimit(1)
                if !item.subtitle.isEmpty {
                    Text(item.subtitle)
                        .font(.system(size: 14))
                        .foregroundStyle(selected ? Color.white.opacity(0.85) : .secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
        }
        .foregroundStyle(selected ? Color.white : Color.primary)
        .padding(.horizontal, 12)
        .frame(height: Layout.rowHeight)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(selected ? Color.accentColor : Color.clear)
        )
        .padding(.horizontal, 6)
    }
}

/// An NSTextField so arrow keys, Return, Tab and Escape reach the model before the field editor.
struct SearchField: NSViewRepresentable {
    @ObservedObject var model: LauncherModel
    static let font = NSFont.systemFont(ofSize: 28, weight: .regular)

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = Self.font
        field.cell?.usesSingleLineMode = false
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.delegate = context.coordinator
        model.field = field
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        if field.stringValue != model.query {
            field.stringValue = model.query
            field.currentEditor()?.selectedRange = NSRange(location: (model.query as NSString).length, length: 0)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        let model: LauncherModel
        init(model: LauncherModel) { self.model = model }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            model.query = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.moveUp(_:)): model.move(-1)
            case #selector(NSResponder.moveDown(_:)): model.move(1)
            case #selector(NSResponder.insertNewline(_:)):
                if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                    textView.insertNewlineIgnoringFieldEditor(nil)
                } else {
                    model.submit()
                }
            case #selector(NSResponder.insertTab(_:)): model.autocomplete()
            case #selector(NSResponder.cancelOperation(_:)): model.escape()
            default: return false
            }
            return true
        }
    }
}

@MainActor
enum IconCache {
    private static var cache: [ResultItem.Icon: NSImage] = [:]

    static func image(for icon: ResultItem.Icon) -> NSImage {
        if let cached = cache[icon] { return cached }
        let image: NSImage
        switch icon {
        case .file(let path):
            image = NSImage(contentsOfFile: path) ?? NSWorkspace.shared.icon(forFile: path)
        case .fileIcon(let path):
            image = NSWorkspace.shared.icon(forFile: path)
        case .symbol(let name):
            let config = NSImage.SymbolConfiguration(pointSize: 22, weight: .regular)
            image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(config) ?? NSImage()
            image.isTemplate = true
        }
        cache[icon] = image
        return image
    }
}

extension ResultItem.Icon: Hashable {
    public func hash(into hasher: inout Hasher) {
        switch self {
        case .file(let p): hasher.combine(0); hasher.combine(p)
        case .fileIcon(let p): hasher.combine(1); hasher.combine(p)
        case .symbol(let s): hasher.combine(2); hasher.combine(s)
        }
    }
}
