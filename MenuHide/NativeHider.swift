import Foundation

/// Hides apps the way System Settings → Menu Bar → "Allow in the Menu Bar" does: by switching
/// `isAllowed` off in Control Center's list of tracked apps.
///
/// The list is stored as `trackedApplications`, a binary property list holding a flat array of
/// alternating keys and values (a Swift dictionary as encoded by Foundation):
///
///     [ {bundle: {_0: "com.example.app"}},
///       {location: {bundle: {_0: …}}, menuItemLocations: […], isAllowed: true},
///       … ]
///
/// Apps that were already switched off by the user (not by MenuHide) are never switched on.
enum NativeHider {
    enum HiderError: LocalizedError {
        case noAccess, unreadable, unwritable
        var errorDescription: String? {
            switch self {
            case .noAccess: return L("MenuHide has no access to the menu bar app list.")
            case .unreadable: return L("The menu bar app list couldn't be read.")
            case .unwritable: return L("The menu bar app list couldn't be saved.")
            }
        }
    }

    private static let listKey = "trackedApplications"
    /// Apps MenuHide switched off, so it only ever switches those back on.
    private static let ownedKey = "NativeHiddenByMenuHide"

    static var hiddenByMenuHide: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: ownedKey) ?? [])
    }

    /// Bundle IDs in the list and whether each is allowed.
    static func state() throws -> [String: Bool] {
        guard let result = try AppListAccess.withAccess({ url -> [String: Bool] in
            let (_, entries) = try read(url)
            var state: [String: Bool] = [:]
            for (bundle, value) in pairs(entries) {
                state[bundle] = value["isAllowed"] as? Bool ?? true
            }
            return state
        }) else { throw HiderError.noAccess }
        return result
    }

    /// Switches exactly `hidden` off (among apps in the list) and switches back on what
    /// MenuHide switched off earlier but is no longer in `hidden`.
    /// Returns the bundle IDs that changed.
    @discardableResult
    static func apply(hidden: Set<String>) throws -> Set<String> {
        // Through cfprefsd first, so its cache and the file stay in step
        if let changed = try? applyThroughPreferences(hidden: hidden) { return changed }
        return try applyToFile(hidden: hidden)
    }

    @discardableResult
    static func applyToFile(hidden: Set<String>) throws -> Set<String> {
        var owned = hiddenByMenuHide
        guard let changed = try AppListAccess.withAccess({ url -> Set<String> in
            var (root, entries) = try read(url)
            var changed: Set<String> = []
            for index in stride(from: 0, to: entries.count - 1, by: 2) {
                guard let bundle = bundleID(of: entries[index]),
                      var value = entries[index + 1] as? [String: Any] else { continue }
                let allowed = value["isAllowed"] as? Bool ?? true
                if hidden.contains(bundle) {
                    if allowed {
                        value["isAllowed"] = false
                        owned.insert(bundle)
                        changed.insert(bundle)
                    }
                } else if !allowed && owned.contains(bundle) {
                    value["isAllowed"] = true
                    owned.remove(bundle)
                    changed.insert(bundle)
                }
                entries[index + 1] = value
            }
            guard !changed.isEmpty else { return [] }
            try write(url, root: &root, entries: entries)
            return changed
        }) else { throw HiderError.noAccess }
        UserDefaults.standard.set(Array(owned).sorted(), forKey: ownedKey)
        return changed
    }

    /// Switches every app MenuHide hid back on (on quit and when hiding is turned off).
    static func restoreAll() {
        _ = try? apply(hidden: [])
    }

    // MARK: Through cfprefsd

    /// Same as apply, but reads and writes through CFPreferences, so cfprefsd updates its
    /// cache and tells Control Center about the change.
    @discardableResult
    static func applyThroughPreferences(hidden: Set<String>) throws -> Set<String> {
        var owned = hiddenByMenuHide
        guard let changed = try AppListAccess.withAccess({ url -> Set<String> in
            let domain = url.deletingPathExtension().path as CFString
            CFPreferencesAppSynchronize(domain)
            guard let listData = CFPreferencesCopyAppValue(listKey as CFString, domain) as? Data,
                  var entries = try? PropertyListSerialization.propertyList(from: listData, format: nil) as? [Any]
            else { throw HiderError.unreadable }
            var changed: Set<String> = []
            for index in stride(from: 0, to: entries.count - 1, by: 2) {
                guard let bundle = bundleID(of: entries[index]),
                      var value = entries[index + 1] as? [String: Any] else { continue }
                let allowed = value["isAllowed"] as? Bool ?? true
                if hidden.contains(bundle), allowed {
                    value["isAllowed"] = false; owned.insert(bundle); changed.insert(bundle)
                } else if !hidden.contains(bundle), !allowed, owned.contains(bundle) {
                    value["isAllowed"] = true; owned.remove(bundle); changed.insert(bundle)
                }
                entries[index + 1] = value
            }
            guard !changed.isEmpty else { return [] }
            guard let data = try? PropertyListSerialization.data(fromPropertyList: entries, format: .binary, options: 0)
            else { throw HiderError.unwritable }
            CFPreferencesSetAppValue(listKey as CFString, data as CFData, domain)
            guard CFPreferencesAppSynchronize(domain) else { throw HiderError.unwritable }
            return changed
        }) else { throw HiderError.noAccess }
        UserDefaults.standard.set(Array(owned).sorted(), forKey: ownedKey)
        return changed
    }

    // MARK: File

    private static func read(_ url: URL) throws -> ([String: Any], [Any]) {
        guard let data = try? Data(contentsOf: url),
              let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { throw HiderError.unreadable }
        guard let listData = root[listKey] as? Data,
              let entries = try? PropertyListSerialization.propertyList(from: listData, format: nil) as? [Any]
        else { return (root, []) }
        return (root, entries)
    }

    private static func write(_ url: URL, root: inout [String: Any], entries: [Any]) throws {
        guard let listData = try? PropertyListSerialization.data(fromPropertyList: entries, format: .binary, options: 0)
        else { throw HiderError.unwritable }
        root[listKey] = listData
        guard let data = try? PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0)
        else { throw HiderError.unwritable }
        // Write in place: an atomic replace would need access to the folder, not just the file
        do {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.truncate(atOffset: 0)
            try handle.write(contentsOf: data)
        } catch {
            throw HiderError.unwritable
        }
    }

    private static func pairs(_ entries: [Any]) -> [(String, [String: Any])] {
        stride(from: 0, to: entries.count - 1, by: 2).compactMap { index in
            guard let bundle = bundleID(of: entries[index]), let value = entries[index + 1] as? [String: Any] else { return nil }
            return (bundle, value)
        }
    }

    private static func bundleID(of key: Any) -> String? {
        ((key as? [String: Any])?["bundle"] as? [String: Any])?["_0"] as? String
    }
}
