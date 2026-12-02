import AppKit
import LauncherCore
import SwiftUI

final class LauncherPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// Owns the floating launcher window.
@MainActor
final class PanelController: NSObject, NSWindowDelegate {
    let panel: LauncherPanel
    let model: LauncherModel
    private var keyMonitor: Any?
    var onOpenSettings: () -> Void = {}

    init(engine: Engine) {
        model = LauncherModel(engine: engine)
        panel = LauncherPanel(
            contentRect: NSRect(x: 0, y: 0, width: Layout.width, height: Layout.searchHeight),
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        super.init()

        // Transparent window; LauncherView draws the rounded background and the shadow follows its shape.
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isMovable = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = .clear
        panel.delegate = self
        panel.contentView = NSHostingView(rootView: LauncherView(model: model))

        model.onHide = { [weak self] in self?.hide() }
        model.onResultsChanged = { [weak self] in self?.layout() }

        // ⌘1…⌘9 run the matching row; ⌘, opens Settings.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel.isKeyWindow,
                  event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command
            else { return event }
            let key = event.charactersIgnoringModifiers ?? ""
            if key == "," {
                self.hide()
                self.onOpenSettings()
                return nil
            }
            guard let digit = Int(key), (1...9).contains(digit) else { return event }
            self.model.submit(index: digit - 1)
            return nil
        }
    }

    var isVisible: Bool { panel.isVisible }

    func toggle() {
        isVisible ? hide() : show()
    }

    func show(query: String = "", context: InputContext? = nil) {
        model.engine.reloadWorkflows()
        model.reset(query: query, context: context)
        layout(reposition: true)
        panel.makeKeyAndOrderFront(nil)
        if let field = model.field {
            panel.makeFirstResponder(field)
            field.currentEditor()?.selectedRange = NSRange(location: (query as NSString).length, length: 0)
        }
    }

    func hide() {
        panel.orderOut(nil)
        model.clear()
    }

    /// Sizes the window to the result count, keeping its top edge fixed.
    func layout(reposition: Bool = false) {
        let height = Layout.height(rows: model.results.count)
        var frame = panel.frame
        if reposition || !panel.isVisible {
            let mouse = NSEvent.mouseLocation
            let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
            let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            let top = visible.maxY - visible.height * 0.2
            frame = NSRect(x: visible.midX - Layout.width / 2, y: top - height, width: Layout.width, height: height)
        } else {
            frame.origin.y += frame.height - height
            frame.size.height = height
        }
        panel.setFrame(frame, display: true)
        panel.invalidateShadow()
    }

    func windowDidResignKey(_ notification: Notification) {
        hide()
    }
}
