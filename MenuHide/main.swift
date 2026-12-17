import AppKit
import ApplicationServices

let arguments = CommandLine.arguments
let app = NSApplication.shared

// `MenuHide --grant-app-list` asks for access to the menu bar app list (also offered in the menu).
// `MenuHide --dump-app-list <path>` copies that list to a readable file, for debugging.
if arguments.contains("--grant-app-list") {
    app.setActivationPolicy(.accessory)
    print(AppListAccess.requestAccess() ? "granted" : "not granted")
    exit(0)
}
if let index = arguments.firstIndex(of: "--dump-app-list"), index + 1 < arguments.count {
    let target = URL(fileURLWithPath: arguments[index + 1])
    let copied = AppListAccess.withAccess { url -> Bool in
        guard let data = try? Data(contentsOf: url) else { return false }
        return (try? data.write(to: target)) != nil
    }
    print(copied == true ? "copied" : "no access")
    exit(copied == true ? 0 : 1)
}

// Diagnostics for the native hiding method
if arguments.contains("--native-state") {
    do {
        for (bundle, allowed) in try NativeHider.state().sorted(by: { $0.key < $1.key }) {
            print(allowed ? "  shown " : "  HIDDEN", bundle)
        }
    } catch { print("error:", error.localizedDescription) }
    exit(0)
}
if let index = arguments.firstIndex(of: "--native-hide"), index + 1 < arguments.count {
    let ids = Set(arguments[index + 1].split(separator: ",").map(String.init).filter { !$0.isEmpty })
    do {
        let changed = try NativeHider.apply(hidden: ids)
        print("changed:", changed.sorted())
        if !changed.isEmpty && arguments.contains("--restart") { AppDelegate.restartMenuBarAgent() }
    } catch { print("error:", error.localizedDescription) }
    exit(0)
}
if let index = arguments.firstIndex(of: "--native-hide-cf"), index + 1 < arguments.count {
    let ids = Set(arguments[index + 1].split(separator: ",").map(String.init).filter { $0 != "-" })
    do { print("changed:", try NativeHider.applyThroughPreferences(hidden: ids).sorted()) } catch { print("error:", error.localizedDescription) }
    exit(0)
}
if arguments.contains("--ax-status") {
    print(AXIsProcessTrusted() ? "trusted" : "not trusted")
    exit(0)
}

let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
