import AppKit
import ApplicationServices

/// A menu bar icon as reported by the Accessibility API.
struct MenuBarItem {
    let pid: pid_t
    let bundleID: String?
    let frame: CGRect
    let identifier: String?
}

/// Uses the Accessibility API to find where each icon sits in the menu bar.
/// On macOS 27 this is the only way, even for our own status items.
enum MenuBarScanner {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt for Accessibility access.
    static func requestTrust() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Do not call on the main thread: queries for our own items
    /// have to be answered by the main thread.
    static func scan(apps: [(pid: pid_t, bundleID: String?)]) -> [MenuBarItem] {
        var result: [MenuBarItem] = []
        for app in apps {
            let appElement = AXUIElementCreateApplication(app.pid)
            AXUIElementSetMessagingTimeout(appElement, 0.25)
            guard let bar = element(appElement, "AXExtrasMenuBar") else { continue }

            for child in elements(bar, "AXChildren") {
                guard let frame = frame(of: child), frame.height > 0 else { continue }
                let identifier = copy(child, "AXIdentifier") as? String
                result.append(MenuBarItem(pid: app.pid, bundleID: app.bundleID,
                                          frame: frame, identifier: identifier))
            }
        }
        return result
    }

    // MARK: AX helpers

    private static func copy(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value
    }

    private static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let value = copy(element, attribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func elements(_ element: AXUIElement, _ attribute: String) -> [AXUIElement] {
        (copy(element, attribute) as? [AXUIElement]) ?? []
    }

    private static func frame(of element: AXUIElement) -> CGRect? {
        guard let posValue = copy(element, "AXPosition"), CFGetTypeID(posValue) == AXValueGetTypeID(),
              let sizeValue = copy(element, "AXSize"), CFGetTypeID(sizeValue) == AXValueGetTypeID()
        else { return nil }

        var point = CGPoint.zero
        var size = CGSize.zero
        AXValueGetValue(posValue as! AXValue, .cgPoint, &point)
        AXValueGetValue(sizeValue as! AXValue, .cgSize, &size)
        return CGRect(origin: point, size: size)
    }
}
