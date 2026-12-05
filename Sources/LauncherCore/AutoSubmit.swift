import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// True when Launcher has Accessibility access. Otherwise asks macOS to show its grant prompt and returns false.
public func requestAccessibilityIfNeeded() -> Bool {
    let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
    return AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
}

@MainActor
enum AutoSubmit {
    private static let pollInterval: Duration = .milliseconds(200)
    private static let timeout: Duration = .seconds(15)
    private static let messagingTimeout: Float = 0.25

    private static var current: Task<Void, Never>?

    static func start(url: URL, text: String) {
        current?.cancel()
        let wanted = text.collapsingWhitespace
        guard !wanted.isEmpty, requestAccessibilityIfNeeded(),
              let browser = NSWorkspace.shared.urlForApplication(toOpen: url)?.standardizedFileURL
        else { return }
        current = Task { @MainActor in
            let deadline = ContinuousClock.now + timeout
            while ContinuousClock.now < deadline, !Task.isCancelled {
                try? await Task.sleep(for: pollInterval)
                guard let app = NSWorkspace.shared.frontmostApplication,
                      app.bundleURL?.standardizedFileURL == browser
                else { continue }
                let appElement = AXUIElementCreateApplication(app.processIdentifier)
                AXUIElementSetMessagingTimeout(appElement, messagingTimeout)
                // Chromium browsers build the page's accessibility tree only after a client asks for it this way.
                AXUIElementSetAttributeValue(appElement, "AXManualAccessibility" as CFString, kCFBooleanTrue)
                guard let value = focusedValue(in: appElement), value.collapsingWhitespace == wanted else { continue }
                pressReturn()
                return
            }
        }
    }

    private static func focusedValue(in app: AXUIElement) -> String? {
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID()
        else { return nil }
        let element = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(element, messagingTimeout)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &value) == .success
        else { return nil }
        return value as? String
    }

    private static func pressReturn() {
        let source = CGEventSource(stateID: .hidSystemState)
        let returnKey = CGKeyCode(kVK_Return)
        CGEvent(keyboardEventSource: source, virtualKey: returnKey, keyDown: true)?.post(tap: .cghidEventTap)
        CGEvent(keyboardEventSource: source, virtualKey: returnKey, keyDown: false)?.post(tap: .cghidEventTap)
    }
}
