import AppKit
import ServiceManagement

/// Aufbau der Menüleiste (rechts ist der Bildschirmrand):
///
///   [Immer versteckt]  ⦙  [Versteckt]  ‹  [Sichtbar]  Uhr
///                    Trenner         Pfeil
///
/// Mit gedrückter ⌘-Taste zieht man Symbole zwischen die Bereiche.
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {

    private enum Mode { case collapsed, expanded, arranging }

    private static let chevronID = "de.luca.menuhide.chevron"
    private static let dividerID = "de.luca.menuhide.divider"
    private static let dividerWidth: CGFloat = 14

    private var chevron: NSStatusItem!
    private var divider: NSStatusItem!
    private let bridge = MenuBarBridge()
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    private var mode: Mode = .expanded
    private var stickyArrange = false      // Anordnen über das Menü gestartet
    private var finishingArrange = false
    private var commandUpSince: Date?

    private var pollTimer: Timer?
    private var hoverStart: Date?
    private var lastActivity = Date()
    private var ignoreHoverUntilExit = false
    private var ownMenuOpen = false
    private var didShowFailure = false
    private var lastScan: [MenuBarItem] = []

    // MARK: - Start / Ende

    func applicationDidFinishLaunching(_ notification: Notification) {
        if moveToApplicationsIfNeeded() { return }

        // Zuerst den Pfeil anlegen, dann den Trenner: neue Symbole landen links.
        chevron = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        chevron.autosaveName = "MenuHideChevron"
        divider = NSStatusBar.system.statusItem(withLength: Self.dividerWidth)
        divider.autosaveName = "MenuHideDivider"

        for (item, id) in [(chevron!, Self.chevronID), (divider!, Self.dividerID)] {
            guard let button = item.button else { continue }
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.setAccessibilityIdentifier(id)
        }
        updateAppearance()

        guard bridge.isAvailable else {
            showAlert("Ausblenden nicht verfügbar",
                      "Die benötigte macOS-Funktion wurde nicht gefunden. MenuHide läuft nur unter macOS 27.")
            return
        }

        if !MenuBarScanner.isTrusted {
            MenuBarScanner.requestTrust()
        }

        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification,
                     NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didWakeNotification] {
            center.addObserver(self, selector: #selector(environmentChanged), name: name, object: nil)
        }

        pollTimer = Timer.scheduledTimer(timeInterval: 0.1, target: self,
                                         selector: #selector(tick), userInfo: nil, repeats: true)
        pollTimer?.tolerance = 0.05

        setMode(.collapsed)
    }

    func applicationWillTerminate(_ notification: Notification) {
        bridge.releaseRestriction()
    }

    // MARK: - Zustand

    private func setMode(_ newMode: Mode) {
        guard newMode != mode else { return }
        mode = newMode
        hoverStart = nil
        lastActivity = Date()
        apply()

        if newMode == .expanded {
            // Nach dem Aufklappen kurz warten, bis macOS die Symbole gesetzt hat,
            // dann die Bereiche aus den Positionen ablesen.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self, self.mode == .expanded else { return }
                self.refreshSections(includeAlwaysHidden: false)
            }
        }
    }

    /// Setzt die Einschränkung passend zum Modus.
    private func apply() {
        let wanted: Set<Section>
        switch mode {
        case .collapsed: wanted = [.hidden, .alwaysHidden]
        case .expanded: wanted = [.alwaysHidden]
        case .arranging: wanted = []
        }

        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let toHide = Settings.bundles(in: wanted).intersection(running)

        if toHide.isEmpty {
            // Ohne aktive Einschränkung funktioniert auch der Klick auf die Uhr.
            bridge.releaseRestriction()
        } else {
            var allowed = running.subtracting(toHide)
            if let own = Bundle.main.bundleIdentifier { allowed.insert(own) }

            if !bridge.restrict(allowing: allowed.sorted()) {
                bridge.releaseRestriction()
                if !didShowFailure {
                    didShowFailure = true
                    showAlert("Ausblenden fehlgeschlagen",
                              "Die macOS-Funktion hat einen Fehler gemeldet. Details stehen in der Konsole.")
                }
            }
        }
        updateAppearance()
    }

    private func updateAppearance() {
        let symbol: String
        switch mode {
        case .collapsed: symbol = "chevron.left"
        case .expanded: symbol = "chevron.right"
        case .arranging: symbol = "arrow.left.and.right"
        }
        chevron?.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "MenuHide")

        guard let divider, let button = divider.button else { return }
        switch mode {
        case .collapsed:
            // Bleibt in der Leiste (Position merken), ist aber 0 pt breit.
            divider.length = 0
            button.attributedTitle = NSAttributedString(string: "")
        case .expanded, .arranging:
            divider.length = Self.dividerWidth
            let color: NSColor = mode == .arranging ? .controlAccentColor : .tertiaryLabelColor
            button.attributedTitle = NSAttributedString(
                string: "⦙",
                attributes: [.foregroundColor: color, .font: NSFont.systemFont(ofSize: 14, weight: .bold)])
        }
    }

    @objc private func environmentChanged(_ notification: Notification) {
        // Neue Apps müssen in die Liste der erlaubten Apps.
        if mode != .arranging { apply() }
    }

    // MARK: - Anordnen per Drag & Drop

    private func startArranging(sticky: Bool) {
        guard MenuBarScanner.isTrusted else {
            askForAccessibility()
            return
        }
        stickyArrange = sticky
        commandUpSince = nil
        setMode(.arranging)
    }

    private func finishArranging() {
        guard mode == .arranging, !finishingArrange else { return }
        finishingArrange = true
        // Jetzt sind alle Symbole sichtbar: alle Bereiche neu ablesen.
        refreshSections(includeAlwaysHidden: true) { [weak self] in
            guard let self else { return }
            self.finishingArrange = false
            self.stickyArrange = false
            self.ignoreHoverUntilExit = false
            self.setMode(.expanded)
        }
    }

    /// Liest die Positionen und ordnet jede App einem Bereich zu.
    private func refreshSections(includeAlwaysHidden: Bool, completion: (() -> Void)? = nil) {
        guard MenuBarScanner.isTrusted else { completion?(); return }

        let apps: [(pid: pid_t, bundleID: String?)] = NSWorkspace.shared.runningApplications
            .map { (pid: $0.processIdentifier, bundleID: $0.bundleIdentifier) }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let items = MenuBarScanner.scan(apps: apps)
            DispatchQueue.main.async {
                guard let self else { return }
                self.lastScan = items
                self.classify(items, includeAlwaysHidden: includeAlwaysHidden)
                completion?()
            }
        }
    }

    private func classify(_ items: [MenuBarItem], includeAlwaysHidden: Bool) {
        let own = items.filter { $0.pid == ownPID }

        // Eigene Symbole finden: über die Kennung, sonst nach Lage (Trenner liegt links).
        let chevronX: CGFloat
        let dividerX: CGFloat
        if let c = own.first(where: { $0.identifier == Self.chevronID }),
           let d = own.first(where: { $0.identifier == Self.dividerID }) {
            chevronX = c.frame.midX
            dividerX = d.frame.midX
        } else if own.count >= 2 {
            let sorted = own.sorted { $0.frame.minX < $1.frame.minX }
            dividerX = sorted.first!.frame.midX
            chevronX = sorted.last!.frame.midX
        } else {
            NSLog("MenuHide: eigene Symbole nicht gefunden (%d)", own.count)
            return
        }

        let left = min(chevronX, dividerX)
        let right = max(chevronX, dividerX)

        // Pro App zählt das am weitesten links liegende Symbol.
        var positions: [String: CGFloat] = [:]
        for item in items where item.pid != ownPID && item.frame.width > 0 {
            guard let id = item.bundleID, !id.hasPrefix("com.apple.") else { continue }
            positions[id] = min(positions[id] ?? .greatestFiniteMagnitude, item.frame.midX)
        }

        var sections = Settings.sections
        for (id, x) in positions {
            // Im normalen Modus sind „Immer versteckt“-Apps unsichtbar, ihre Position ist unbekannt.
            if !includeAlwaysHidden && sections[id] == .alwaysHidden { continue }
            if x < left {
                sections[id] = .alwaysHidden
            } else if x < right {
                sections[id] = .hidden
            } else {
                sections[id] = .visible
            }
        }
        Settings.sections = sections
    }

    // MARK: - Automatik

    @objc private func tick() {
        guard !ownMenuOpen, !finishingArrange else { return }
        let now = Date()
        let pointerInBar = pointerInStatusArea()
        let commandDown = NSEvent.modifierFlags.contains(.command)

        // ⌘ in der Menüleiste gedrückt: alles zeigen, damit man ziehen kann.
        if commandDown && pointerInBar && mode != .arranging && MenuBarScanner.isTrusted {
            startArranging(sticky: false)
            return
        }

        if mode == .arranging {
            lastActivity = now
            guard !stickyArrange else { return }
            if commandDown {
                commandUpSince = nil
            } else if let since = commandUpSince {
                if now.timeIntervalSince(since) >= 0.6 { finishArranging() }
            } else {
                commandUpSince = now
            }
            return
        }

        if pointerInBar {
            lastActivity = now
            if mode == .collapsed && Settings.expandOnHover && !ignoreHoverUntilExit {
                if let start = hoverStart {
                    if now.timeIntervalSince(start) >= Settings.hoverDelay { setMode(.expanded) }
                } else {
                    hoverStart = now
                }
            }
        } else {
            hoverStart = nil
            ignoreHoverUntilExit = false
        }

        guard mode == .expanded, Settings.autoHideDelay > 0, !pointerInBar else { return }

        // Solange ein Menü oder Popover einer versteckten App offen ist, nicht einklappen.
        if hiddenAppHasOpenMenu() {
            lastActivity = now
            return
        }

        if now.timeIntervalSince(lastActivity) >= Settings.autoHideDelay {
            setMode(.collapsed)
        }
    }

    /// Zeiger in der rechten Hälfte der Menüleiste (dort, wo die Symbole sind)?
    private func pointerInStatusArea() -> Bool {
        let p = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: {
            p.x >= $0.frame.minX && p.x <= $0.frame.maxX && p.y >= $0.frame.minY && p.y <= $0.frame.maxY
        }) else { return false }

        let barHeight = max(screen.frame.maxY - screen.visibleFrame.maxY, NSStatusBar.system.thickness)
        return p.y >= screen.frame.maxY - barHeight && p.x >= screen.frame.midX
    }

    /// Hat eine versteckte App gerade ein Menü/Popover offen?
    private func hiddenAppHasOpenMenu() -> Bool {
        let hidden = Settings.bundles(in: [.hidden])
        let pids = Set(NSWorkspace.shared.runningApplications
            .filter { hidden.contains($0.bundleIdentifier ?? "") }
            .map(\.processIdentifier))
        guard !pids.isEmpty,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                       kCGNullWindowID) as? [[String: Any]]
        else { return false }

        let statusLevel = Int(CGWindowLevelForKey(.statusWindow))
        return windows.contains { window in
            guard let pid = window[kCGWindowOwnerPID as String] as? Int32, pids.contains(pid) else { return false }
            let layer = window[kCGWindowLayer as String] as? Int ?? 0
            return layer > 0 && layer != statusLevel
        }
    }

    // MARK: - Klicks

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else { return }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showMenu(from: sender === divider.button ? divider : chevron)
            return
        }

        if sender === divider.button {
            // Trenner anklicken: Anordnen-Modus an/aus
            if mode == .arranging { finishArranging() } else { startArranging(sticky: true) }
            return
        }

        switch mode {
        case .arranging:
            finishArranging()
        case .expanded:
            setMode(.collapsed)
            ignoreHoverUntilExit = true   // nicht sofort per Hover wieder aufklappen
        case .collapsed:
            setMode(.expanded)
        }
    }

    // MARK: - Menü

    private func showMenu(from item: NSStatusItem) {
        let menu = NSMenu()
        menu.delegate = self

        if !MenuBarScanner.isTrusted {
            let access = NSMenuItem(title: "⚠︎ Bedienungshilfen freigeben …",
                                    action: #selector(openAccessibility), keyEquivalent: "")
            access.target = self
            menu.addItem(access)
            menu.addItem(.separator())
        }

        let arrange = NSMenuItem(title: mode == .arranging ? "Anordnen beenden" : "Alle Symbole zum Anordnen zeigen",
                                 action: #selector(toggleArrangeFromMenu), keyEquivalent: "")
        arrange.target = self
        menu.addItem(arrange)

        let hint = NSMenuItem(title: "Tipp: ⌘ halten und Symbole ziehen", action: nil, keyEquivalent: "")
        hint.isEnabled = false
        menu.addItem(hint)

        let assign = NSMenuItem(title: "Zuordnung", action: nil, keyEquivalent: "")
        assign.submenu = assignmentMenu()
        menu.addItem(assign)

        menu.addItem(.separator())

        let hover = NSMenuItem(title: "Beim Darüberfahren einblenden", action: #selector(toggleHover), keyEquivalent: "")
        hover.target = self
        hover.state = Settings.expandOnHover ? .on : .off
        menu.addItem(hover)

        let autoHide = NSMenuItem(title: "Automatisch verstecken", action: nil, keyEquivalent: "")
        let autoHideMenu = NSMenu()
        for seconds in [0.0, 2, 3, 5, 10, 30] {
            let title = seconds == 0 ? "Aus" : "Nach \(Int(seconds)) Sekunden"
            let entry = NSMenuItem(title: title, action: #selector(setAutoHide(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = seconds
            entry.state = Settings.autoHideDelay == seconds ? .on : .off
            autoHideMenu.addItem(entry)
        }
        autoHide.submenu = autoHideMenu
        menu.addItem(autoHide)

        menu.addItem(.separator())

        let login = NSMenuItem(title: "Beim Anmelden starten", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)

        let diagnose = NSMenuItem(title: "Diagnose kopieren", action: #selector(copyDiagnostics), keyEquivalent: "")
        diagnose.target = self
        menu.addItem(diagnose)

        menu.addItem(withTitle: "MenuHide beenden", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }

    /// Untermenü: jede App mit Auswahl Sichtbar / Versteckt / Immer versteckt.
    private func assignmentMenu() -> NSMenu {
        let menu = NSMenu()
        let sections = Settings.sections
        let own = Bundle.main.bundleIdentifier
        var listed = Set<String>()
        var entries: [(title: String, id: String, icon: NSImage?)] = []

        for app in NSWorkspace.shared.runningApplications {
            guard let id = app.bundleIdentifier, !listed.contains(id), id != own,
                  !id.hasPrefix("com.apple."), app.activationPolicy != .prohibited else { continue }
            listed.insert(id)
            entries.append((app.localizedName ?? id, id, app.icon))
        }
        for id in Set(sections.keys).subtracting(listed) {
            entries.append(("\(id) (nicht aktiv)", id, nil))
        }
        entries.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }

        for entry in entries {
            let current = sections[entry.id] ?? .visible
            let appItem = NSMenuItem(title: entry.title, action: nil, keyEquivalent: "")
            if let icon = entry.icon?.copy() as? NSImage {
                icon.size = NSSize(width: 16, height: 16)
                appItem.image = icon
            }
            if current != .visible { appItem.state = .on }

            let sub = NSMenu()
            for section in Section.allCases {
                let choice = NSMenuItem(title: section.title, action: #selector(assignSection(_:)), keyEquivalent: "")
                choice.target = self
                choice.representedObject = [entry.id, section.rawValue]
                choice.state = section == current ? .on : .off
                sub.addItem(choice)
            }
            appItem.submenu = sub
            menu.addItem(appItem)
        }
        return menu
    }

    func menuWillOpen(_ menu: NSMenu) { ownMenuOpen = true }

    func menuDidClose(_ menu: NSMenu) {
        ownMenuOpen = false
        lastActivity = Date()
    }

    @objc private func assignSection(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [String], pair.count == 2,
              let section = Section(rawValue: pair[1]) else { return }
        var sections = Settings.sections
        sections[pair[0]] = section
        Settings.sections = sections
        if mode != .arranging { apply() }
    }

    @objc private func toggleArrangeFromMenu() {
        if mode == .arranging { finishArranging() } else { startArranging(sticky: true) }
    }

    @objc private func openAccessibility() {
        MenuBarScanner.requestTrust()
        MenuBarScanner.openAccessibilitySettings()
    }

    @objc private func toggleHover() {
        Settings.expandOnHover.toggle()
    }

    @objc private func setAutoHide(_ sender: NSMenuItem) {
        guard let seconds = sender.representedObject as? Double else { return }
        Settings.autoHideDelay = seconds
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    @objc private func copyDiagnostics() {
        var lines = ["MenuHide – Modus: \(mode), Bedienungshilfen: \(MenuBarScanner.isTrusted)", "", "Letzter Scan:"]
        for item in lastScan.sorted(by: { $0.frame.minX < $1.frame.minX }) {
            let name = item.pid == ownPID ? "★ MenuHide" : (item.bundleID ?? "pid \(item.pid)")
            lines.append(String(format: "x=%6.0f  b=%4.0f  %@  %@", item.frame.minX, item.frame.width,
                                name, item.identifier ?? ""))
        }
        lines.append("")
        lines.append("Zuordnung:")
        for (id, section) in Settings.sections.sorted(by: { $0.key < $1.key }) {
            lines.append("\(section.title): \(id)")
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
    }

    // MARK: - Hilfsfunktionen

    private func askForAccessibility() {
        let alert = NSAlert()
        alert.messageText = "Bedienungshilfen-Zugriff nötig"
        alert.informativeText = "Damit MenuHide sieht, wo du die Symbole hingezogen hast, braucht es Zugriff unter Datenschutz & Sicherheit → Bedienungshilfen."
        alert.addButton(withTitle: "Einstellungen öffnen")
        alert.addButton(withTitle: "Abbrechen")
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn { openAccessibility() }
    }

    /// macOS 27 erkennt die App nur in einem „Programme“-Ordner.
    /// Liegt sie woanders (z. B. beim Start aus Xcode), anbieten, sie zu kopieren.
    private func moveToApplicationsIfNeeded() -> Bool {
        let path = Bundle.main.bundlePath
        let userApps = NSHomeDirectory() + "/Applications/"
        if path.hasPrefix("/Applications/") || path.hasPrefix(userApps) { return false }

        let alert = NSAlert()
        alert.messageText = "MenuHide nach „Programme“ kopieren?"
        alert.informativeText = "macOS erkennt MenuHide nur im Ordner „Programme“. Von hier aus würde es seine eigenen Symbole mit verstecken."
        alert.addButton(withTitle: "Kopieren und neu starten")
        alert.addButton(withTitle: "Trotzdem hier starten")
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return false }

        let target = URL(fileURLWithPath: "/Applications/MenuHide.app")
        do {
            if let id = Bundle.main.bundleIdentifier {
                for other in NSRunningApplication.runningApplications(withBundleIdentifier: id)
                where other.processIdentifier != ownPID {
                    other.terminate()
                }
            }
            if FileManager.default.fileExists(atPath: target.path) {
                try FileManager.default.removeItem(at: target)
            }
            try FileManager.default.copyItem(at: Bundle.main.bundleURL, to: target)

            let config = NSWorkspace.OpenConfiguration()
            config.createsNewApplicationInstance = true
            NSWorkspace.shared.openApplication(at: target, configuration: config) { _, _ in
                DispatchQueue.main.async { NSApp.terminate(nil) }
            }
            return true
        } catch {
            NSAlert(error: error).runModal()
            return false
        }
    }

    private func showAlert(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        NSApp.activate()
        alert.runModal()
    }
}
