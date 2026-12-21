import AppKit

/// Saved section layouts, e.g. "Work" or "Presentation". One profile can be used automatically
/// while an external display or projector is connected.
enum Profiles {
    private static let defaults = UserDefaults.standard

    /// Profile name → (bundle ID → section raw value).
    static var all: [String: [String: String]] {
        get { defaults.dictionary(forKey: "profiles") as? [String: [String: String]] ?? [:] }
        set { defaults.set(newValue, forKey: "profiles") }
    }

    static var names: [String] {
        all.keys.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    /// The profile last switched to (nil after manual changes that weren't saved).
    static var active: String? {
        get { defaults.string(forKey: "activeProfile") }
        set { defaults.set(newValue, forKey: "activeProfile") }
    }

    /// Profile to use while more than one display is connected.
    static var displayProfile: String? {
        get { defaults.string(forKey: "displayProfile") }
        set { defaults.set(newValue, forKey: "displayProfile") }
    }

    /// Layout to go back to when the external display is disconnected.
    static var beforeDisplay: [String: String]? {
        get { defaults.dictionary(forKey: "beforeDisplayLayout") as? [String: String] }
        set { defaults.set(newValue, forKey: "beforeDisplayLayout") }
    }

    static func save(_ name: String) {
        var profiles = all
        profiles[name] = Settings.sections.mapValues(\.rawValue)
        all = profiles
        active = name
    }

    /// Replaces the current sections with the profile's.
    @discardableResult
    static func activate(_ name: String) -> Bool {
        guard let layout = all[name] else { return false }
        Settings.sections = layout.compactMapValues(Section.init(rawValue:))
        active = name
        return true
    }

    static func delete(_ name: String) {
        var profiles = all
        profiles.removeValue(forKey: name)
        all = profiles
        if active == name { active = nil }
        if displayProfile == name { displayProfile = nil }
    }

    /// Does the current layout still match the active profile?
    static var isActiveUnchanged: Bool {
        guard let active, let layout = all[active] else { return false }
        return layout == Settings.sections.mapValues(\.rawValue)
    }

    /// Called when displays change. Returns true if the sections changed.
    static func displaysChanged() -> Bool {
        guard let name = displayProfile, all[name] != nil else { return false }
        let external = NSScreen.screens.count > 1
        if external, beforeDisplay == nil {
            beforeDisplay = Settings.sections.mapValues(\.rawValue)
            return activate(name)
        }
        if !external, let previous = beforeDisplay {
            Settings.sections = previous.compactMapValues(Section.init(rawValue:))
            beforeDisplay = nil
            active = nil
            return true
        }
        return false
    }
}
