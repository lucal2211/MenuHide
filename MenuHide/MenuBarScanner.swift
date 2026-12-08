import AppKit
import ApplicationServices

/// Ein Menüleisten-Symbol, wie es die Bedienungshilfen melden.
struct MenuBarItem {
    let pid: pid_t
    let bundleID: String?
    let frame: CGRect
    let identifier: String?
}

/// Liest über die Bedienungshilfen-API, wo welches Symbol in der Menüleiste liegt.
/// Unter macOS 27 ist das der einzige Weg, auch für die eigenen Symbole.
enum MenuBarScanner {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Zeigt den Systemdialog für die Bedienungshilfen-Freigabe.
    static func requestTrust() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Nicht auf dem Main-Thread aufrufen: Die Abfrage der eigenen Symbole
    /// muss der Main-Thread beantworten können.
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

    // MARK: AX-Hilfsfunktionen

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
