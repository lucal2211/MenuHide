import Foundation

/// Looks up a localized UI string. Keys are the English texts.
func L(_ key: String) -> String {
    NSLocalizedString(key, comment: "")
}

/// UI language. "System" follows the macOS language settings.
enum AppLanguage: String, CaseIterable {
    case system
    case english = "en"
    case german = "de"

    var title: String {
        switch self {
        case .system: return L("System")
        case .english: return "English"
        case .german: return "Deutsch"
        }
    }

    /// Stored in the app's own AppleLanguages default, which macOS reads at launch.
    static var current: AppLanguage {
        get {
            guard let first = UserDefaults.standard.stringArray(forKey: "MenuHideLanguage")?.first else { return .system }
            return AppLanguage(rawValue: first) ?? .system
        }
        set {
            let defaults = UserDefaults.standard
            if newValue == .system {
                defaults.removeObject(forKey: "MenuHideLanguage")
                defaults.removeObject(forKey: "AppleLanguages")
            } else {
                defaults.set([newValue.rawValue], forKey: "MenuHideLanguage")
                defaults.set([newValue.rawValue], forKey: "AppleLanguages")
            }
        }
    }
}

/// The menu bar section an app's icons live in.
enum Section: String, CaseIterable {
    case visible
    case hidden
    case alwaysHidden

    var title: String {
        switch self {
        case .visible: return L("Visible")
        case .hidden: return L("Hidden")
        case .alwaysHidden: return L("Always Hidden")
        }
    }
}

enum Settings {
    private static let defaults = UserDefaults.standard

    /// Bundle ID → section. Apps without an entry are visible.
    static var sections: [String: Section] {
        get {
            if let raw = defaults.dictionary(forKey: "sections") as? [String: String] {
                return raw.compactMapValues(Section.init(rawValue:))
            }
            // Migration from version 0.2 (checkbox list)
            let old = defaults.stringArray(forKey: "hiddenApps") ?? []
            return Dictionary(uniqueKeysWithValues: old.map { ($0, Section.hidden) })
        }
        set {
            let stored = newValue.filter { $0.value != .visible }.mapValues(\.rawValue)
            defaults.set(stored, forKey: "sections")
        }
    }

    static func section(for bundleID: String) -> Section {
        sections[bundleID] ?? .visible
    }

    static func bundles(in wanted: Set<Section>) -> Set<String> {
        Set(sections.filter { wanted.contains($0.value) }.keys)
    }

    /// Expand when the pointer rests on the right side of the menu bar
    static var expandOnHover: Bool {
        get { defaults.object(forKey: "expandOnHover") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "expandOnHover") }
    }

    /// How long (s) the pointer has to rest in the menu bar
    static var hoverDelay: TimeInterval {
        get { defaults.object(forKey: "hoverDelay") as? Double ?? 0.3 }
        set { defaults.set(newValue, forKey: "hoverDelay") }
    }

    /// Collapse again after x s without the pointer in the menu bar (0 = off)
    static var autoHideDelay: TimeInterval {
        get { defaults.object(forKey: "autoHideDelay") as? Double ?? 3 }
        set { defaults.set(newValue, forKey: "autoHideDelay") }
    }

    static var hotKey: HotKeyCombo {
        get { HotKeyCombo(rawValue: defaults.string(forKey: "hotKey") ?? "") ?? .controlOptionM }
        set { defaults.set(newValue.rawValue, forKey: "hotKey") }
    }

    static var checkForUpdates: Bool {
        get { defaults.object(forKey: "checkForUpdates") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "checkForUpdates") }
    }
}
