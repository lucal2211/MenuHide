import AppKit
import Carbon.HIToolbox

/// Keyboard shortcut that shows or hides the Hidden section.
enum HotKeyCombo: String, CaseIterable {
    case off, controlOptionM, controlOptionCommandM, optionCommandB

    var title: String {
        switch self {
        case .off: return L("Off")
        case .controlOptionM: return "⌃⌥ M"
        case .controlOptionCommandM: return "⌃⌥⌘ M"
        case .optionCommandB: return "⌥⌘ B"
        }
    }

    fileprivate var keyCode: UInt32 {
        self == .optionCommandB ? UInt32(kVK_ANSI_B) : UInt32(kVK_ANSI_M)
    }

    fileprivate var modifiers: UInt32 {
        switch self {
        case .off: return 0
        case .controlOptionM: return UInt32(controlKey | optionKey)
        case .controlOptionCommandM: return UInt32(controlKey | optionKey | cmdKey)
        case .optionCommandB: return UInt32(optionKey | cmdKey)
        }
    }
}

/// One system-wide hotkey through Carbon (needs no Accessibility access).
final class HotKey {
    var onPress: (() -> Void)?

    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private(set) var current: HotKeyCombo = .off

    func register(_ combo: HotKeyCombo) {
        guard combo != current else { return }
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        current = combo
        guard combo != .off else { return }

        if handler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, userData in
                guard let userData else { return noErr }
                let owner = Unmanaged<HotKey>.fromOpaque(userData).takeUnretainedValue()
                DispatchQueue.main.async { owner.onPress?() }
                return noErr
            }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        }
        let id = EventHotKeyID(signature: OSType(0x4D484944), id: 1) // "MHID"
        let status = RegisterEventHotKey(combo.keyCode, combo.modifiers, id, GetApplicationEventTarget(), 0, &hotKey)
        if status != noErr { NSLog("MenuHide: hotkey %@ is taken (%d)", combo.rawValue, status) }
    }
}
