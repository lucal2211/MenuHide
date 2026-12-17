import AppKit

/// Access to Control Center's per-app menu bar list (System Settings → Menu Bar →
/// "Allow in the Menu Bar"). The file sits in a protected group container, so macOS only
/// lets MenuHide read it after the user picked it once in an open panel; the choice is kept
/// as a security-scoped bookmark.
enum AppListAccess {
    static let fileURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Group Containers/group.com.apple.controlcenter/Library/Preferences/group.com.apple.controlcenter.plist")

    private static let bookmarkKey = "AppListBookmark"

    static var hasBookmark: Bool { UserDefaults.standard.data(forKey: bookmarkKey) != nil }

    /// Shows the open panel at the right folder with the file preselected.
    @discardableResult
    static func requestAccess() -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.title = L("Grant Access to the Menu Bar App List")
        panel.message = L("Select “group.com.apple.controlcenter.plist” and click Grant Access. MenuHide gets access to this one file only.")
        panel.prompt = L("Grant Access")
        panel.directoryURL = fileURL.deletingLastPathComponent()
        panel.nameFieldStringValue = fileURL.lastPathComponent
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        guard panel.runModal() == .OK, let url = panel.url,
              url.lastPathComponent == fileURL.lastPathComponent else { return false }
        do {
            let bookmark = try url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
            UserDefaults.standard.set(bookmark, forKey: bookmarkKey)
            return true
        } catch {
            NSLog("MenuHide: bookmark failed: \(error)")
            return false
        }
    }

    /// Runs the block with access to the file. Returns nil without access.
    static func withAccess<T>(_ body: (URL) throws -> T) rethrows -> T? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope], relativeTo: nil,
                                 bookmarkDataIsStale: &stale) else { return nil }
        let started = url.startAccessingSecurityScopedResource()
        defer { if started { url.stopAccessingSecurityScopedResource() } }
        if stale, let fresh = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(fresh, forKey: bookmarkKey)
        }
        return try body(url)
    }
}
