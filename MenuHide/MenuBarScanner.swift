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

    /// Clicks a menu bar icon through Accessibility, which also works when it sits behind the notch.
    /// Do not call on the main thread.
    @discardableResult
    static func press(pid: pid_t, frame target: CGRect) -> Bool {
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.5)
        guard let bar = element(appElement, "AXExtrasMenuBar") else { return false }
        let children = elements(bar, "AXChildren")
        let match = children.min { a, b in
            distance(frame(of: a), target) < distance(frame(of: b), target)
        }
        guard let match else { return false }
        return AXUIElementPerformAction(match, kAXPressAction as CFString) == .success
    }

    private static func distance(_ frame: CGRect?, _ target: CGRect) -> CGFloat {
        guard let frame else { return .greatestFiniteMagnitude }
        return abs(frame.midX - target.midX) + abs(frame.midY - target.midY)
    }

    /// The horizontal range hidden by the camera housing, in global coordinates (nil without a notch).
    static func notchRange() -> ClosedRange<CGFloat>? {
        for screen in NSScreen.screens where screen.safeAreaInsets.top > 0 {
            guard let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea else { continue }
            let lower = screen.frame.minX + left.maxX
            let upper = screen.frame.minX + right.minX
            if upper > lower { return lower...upper }
        }
        return nil
    }

    /// Icons of other apps that are covered by the notch.
    static func behindNotch(_ items: [MenuBarItem], ownPID: pid_t) -> [MenuBarItem] {
        guard let range = notchRange() else { return [] }
        return items.filter { $0.pid != ownPID && $0.frame.width > 0 && range.contains($0.frame.midX) }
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
