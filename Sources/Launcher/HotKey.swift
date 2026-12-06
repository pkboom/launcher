import Carbon
import LauncherCore

enum HotKeyError: Error {
    case unknownKey(String)
    case rejected(OSStatus)
}

/// A system-wide hotkey through Carbon's RegisterEventHotKey (no Accessibility permission needed).
@MainActor
final class HotKey {
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private static var action: (() -> Void)?

    init(action: @escaping () -> Void) {
        HotKey.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { HotKey.action?() } }
            return noErr
        }, 1, &spec, nil, &handlerRef)
    }

    func register(_ config: HotKeyConfig) throws(HotKeyError) {
        unregister()
        guard let code = KeyCodes.code(for: config.key) else { throw HotKeyError.unknownKey(config.key) }
        let modifiers = config.modifiers.compactMap { Self.modifiers[$0.lowercased()]?.flag }.reduce(0, |)
        let id = EventHotKeyID(signature: OSType(0x4C4E_4348), id: 1)
        let status = RegisterEventHotKey(UInt32(code), modifiers, id, GetApplicationEventTarget(), 0, &hotKeyRef)
        guard status == noErr else { throw HotKeyError.rejected(status) }
    }

    func unregister() {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        hotKeyRef = nil
    }

    private static let modifiers: [String: (flag: UInt32, symbol: String)] = {
        let control = (UInt32(controlKey), "⌃"), option = (UInt32(optionKey), "⌥")
        let shift = (UInt32(shiftKey), "⇧"), command = (UInt32(cmdKey), "⌘")
        return ["control": control, "ctrl": control, "option": option, "opt": option, "alt": option,
                "shift": shift, "cmd": command, "command": command]
    }()

    static func describe(_ config: HotKeyConfig) -> String {
        let order = ["⌃", "⌥", "⇧", "⌘"]
        let mods = config.modifiers.compactMap { Self.modifiers[$0.lowercased()]?.symbol }
            .sorted { order.firstIndex(of: $0)! < order.firstIndex(of: $1)! }
        let key = config.key.lowercased() == "space" ? "Space" : config.key.uppercased()
        return mods.joined() + key
    }
}
