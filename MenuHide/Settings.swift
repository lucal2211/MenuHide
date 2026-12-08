import Foundation

/// Bereich, in dem das Symbol einer App liegt.
enum Section: String, CaseIterable {
    case visible
    case hidden
    case alwaysHidden

    var title: String {
        switch self {
        case .visible: return "Sichtbar"
        case .hidden: return "Versteckt"
        case .alwaysHidden: return "Immer versteckt"
        }
    }
}

enum Settings {
    private static let defaults = UserDefaults.standard

    /// Bundle-ID → Bereich. Apps ohne Eintrag sind sichtbar.
    static var sections: [String: Section] {
        get {
            if let raw = defaults.dictionary(forKey: "sections") as? [String: String] {
                return raw.compactMapValues(Section.init(rawValue:))
            }
            // Übernahme aus Version 0.2 (Häkchen-Liste)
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

    /// Einblenden, wenn der Zeiger rechts in der Menüleiste ruht
    static var expandOnHover: Bool {
        get { defaults.object(forKey: "expandOnHover") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "expandOnHover") }
    }

    /// So lange (s) muss der Zeiger in der Menüleiste ruhen
    static var hoverDelay: TimeInterval {
        get { defaults.object(forKey: "hoverDelay") as? Double ?? 0.3 }
        set { defaults.set(newValue, forKey: "hoverDelay") }
    }

    /// Wieder einklappen nach x s ohne Zeiger in der Menüleiste (0 = aus)
    static var autoHideDelay: TimeInterval {
        get { defaults.object(forKey: "autoHideDelay") as? Double ?? 3 }
        set { defaults.set(newValue, forKey: "autoHideDelay") }
    }
}
