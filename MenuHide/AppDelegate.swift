import AppKit
import ServiceManagement

/// Menu bar layout (the right edge of the screen is on the right):
///
///   [Always Hidden]  ⦙  [Hidden]  ‹  [Visible]  Clock
///                 divider      chevron
///
/// Hold ⌘ and drag icons between the sections.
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
    private var stickyArrange = false      // arrange mode started from the menu
    private var finishingArrange = false
    private var commandUpSince: Date?

    private var pollTimer: Timer?
    private var hoverStart: Date?
    private var lastActivity = Date()
    private var ignoreHoverUntilExit = false
    private var ownMenuOpen = false
    private var didShowFailure = false
    private var lastScan: [MenuBarItem] = []

    /// How icons are hidden. macOS 27.0–27.3 accept the Assessment Mode restriction ("full");
    /// 27.4 refuses it, so MenuHide switches apps off in the menu bar app list instead ("native").
    private enum Method { case detecting, full, native, needsAccess }
    private var method: Method = .detecting
    private var agentRestart: DispatchWorkItem?
    private let hotKey = HotKey()
    private let updater = Updater(repository: "lucal2211/MenuHide")

    // MARK: - Launch / Quit

    func applicationDidFinishLaunching(_ notification: Notification) {
        if moveToApplicationsIfNeeded() { return }

        // Create the chevron first, then the divider: new items appear to the left.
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
            showAlert(L("Hiding Not Available"),
                      L("The required macOS feature was not found. MenuHide requires macOS 27."))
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

        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)

        hotKey.onPress = { [weak self] in self?.toggleFromHotKey() }
        hotKey.register(Settings.hotKey)
        if Settings.checkForUpdates { updater.startAutomaticChecks() }

        pollTimer = Timer.scheduledTimer(timeInterval: 0.1, target: self,
                                         selector: #selector(tick), userInfo: nil, repeats: true)
        pollTimer?.tolerance = 0.05

        detectMethod()
    }

    /// Tries the full method once with every running app allowed (changes nothing on screen).
    private func detectMethod() {
        let running = NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
        let started = bridge.isAvailable && bridge.restrict(allowing: running) { [weak self] accepted in
            self?.methodDetected(accepted ? .full : (AppListAccess.hasBookmark ? .native : .needsAccess))
        }
        if !started {
            methodDetected(AppListAccess.hasBookmark ? .native : .needsAccess)
        } else {
            // Older macOS versions may not call back at all; no error means it works
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.methodDetected(.full) }
        }
    }

    private func methodDetected(_ detected: Method) {
        guard method == .detecting else { return }
        bridge.releaseRestriction()
        method = detected
        NSLog("MenuHide: hiding method %@", String(describing: detected))
        if detected == .needsAccess {
            askForAppListAccess()
        }
        mode = .expanded   // force a real change below
        setMode(.collapsed)
    }

    func applicationWillTerminate(_ notification: Notification) {
        bridge.releaseRestriction()
        // Native: switch the apps MenuHide hid back on, so quitting shows every icon again
        if method == .native, (try? NativeHider.apply(hidden: [])).map({ !$0.isEmpty }) == true {
            Self.restartMenuBarAgent()
        }
    }

    // MARK: - State

    private func setMode(_ newMode: Mode) {
        guard newMode != mode else { return }
        mode = newMode
        hoverStart = nil
        lastActivity = Date()
        apply()

        if newMode == .expanded {
            // After expanding, wait until macOS has laid out the icons,
            // then read the sections from their positions.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self, self.mode == .expanded else { return }
                self.refreshSections(includeAlwaysHidden: false)
            }
        }
    }

    /// Applies the restriction that matches the current mode.
    private func apply() {
        let wanted: Set<Section>
        switch mode {
        case .collapsed: wanted = [.hidden, .alwaysHidden]
        case .expanded: wanted = [.alwaysHidden]
        case .arranging: wanted = []
        }

        switch method {
        case .detecting, .needsAccess:
            updateAppearance()
            return
        case .native:
            applyNative(Settings.bundles(in: wanted))
            updateAppearance()
            return
        case .full:
            break
        }

        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let toHide = Settings.bundles(in: wanted).intersection(running)

        if toHide.isEmpty {
            // Without an active restriction, clicking the clock works too.
            bridge.releaseRestriction()
        } else {
            var allowed = running.subtracting(toHide)
            if let own = Bundle.main.bundleIdentifier { allowed.insert(own) }

            if !bridge.restrict(allowing: allowed.sorted(), completion: nil) {
                bridge.releaseRestriction()
                if !didShowFailure {
                    didShowFailure = true
                    showAlert(L("Hiding Failed"),
                              L("The macOS feature reported an error. See Console for details."))
                }
            }
        }
        updateAppearance()
    }

    /// Native method: switch apps off in the menu bar app list. MenuBarAgent only reads that
    /// list when it starts, so it is restarted after a change (the icons blink once).
    private func applyNative(_ toHide: Set<String>) {
        do {
            let changed = try NativeHider.apply(hidden: toHide)
            if !changed.isEmpty { scheduleAgentRestart() }
        } catch {
            NSLog("MenuHide: native hiding failed: %@", error.localizedDescription)
            if !didShowFailure {
                didShowFailure = true
                showAlert(L("Hiding Failed"), error.localizedDescription)
            }
        }
    }

    private func scheduleAgentRestart() {
        agentRestart?.cancel()
        let work = DispatchWorkItem { Self.restartMenuBarAgent() }
        agentRestart = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    static func restartMenuBarAgent() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        process.arguments = ["MenuBarAgent"]
        try? process.run()
        process.waitUntilExit()
    }

    private func askForAppListAccess() {
        let alert = NSAlert()
        alert.messageText = L("One More Step for macOS 27.4")
        alert.informativeText = L("macOS 27.4 no longer lets apps hide menu bar icons directly. MenuHide now switches apps off the way System Settings → Menu Bar does. For that it needs access to one file: in the next window, select “group.com.apple.controlcenter.plist” and click Grant Access.")
        alert.addButton(withTitle: L("Continue"))
        alert.addButton(withTitle: L("Later"))
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        if AppListAccess.requestAccess() {
            method = .native
            apply()
        }
    }

    @objc private func grantAppListAccess() {
        if AppListAccess.requestAccess() {
            method = .native
            apply()
        }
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
        case .collapsed, .expanded:
            // The divider only matters while arranging. Otherwise it stays in the bar
            // (keeps its position) but is 0 pt wide, so it never shows up on hover.
            divider.length = 0
            button.attributedTitle = NSAttributedString(string: "")
        case .arranging:
            divider.length = Self.dividerWidth
            button.attributedTitle = NSAttributedString(
                string: "⦙",
                attributes: [.foregroundColor: NSColor.controlAccentColor,
                             .font: NSFont.systemFont(ofSize: 14, weight: .bold)])
        }
    }

    @objc private func environmentChanged(_ notification: Notification) {
        // New apps have to be added to the allow list.
        if mode != .arranging { apply() }
    }

    @objc private func screensChanged() {
        if Profiles.displaysChanged(), mode != .arranging { apply() }
    }

    private func toggleFromHotKey() {
        switch mode {
        case .arranging: finishArranging()
        case .expanded:
            setMode(.collapsed)
            ignoreHoverUntilExit = true
        case .collapsed: setMode(.expanded)
        }
    }

    // MARK: - Arranging via drag & drop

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
        // All icons are visible now: re-read every section.
        refreshSections(includeAlwaysHidden: true) { [weak self] in
            guard let self else { return }
            self.finishingArrange = false
            self.stickyArrange = false
            self.ignoreHoverUntilExit = false
            self.setMode(.expanded)
        }
    }

    /// Reads the icon positions and assigns each app to a section.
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

        // Find our own items: by identifier, otherwise by position (divider is on the left).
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
            NSLog("MenuHide: own status items not found (%d)", own.count)
            return
        }

        let left = min(chevronX, dividerX)
        let right = max(chevronX, dividerX)

        // Per app, the leftmost icon counts.
        var positions: [String: CGFloat] = [:]
        for item in items where item.pid != ownPID && item.frame.width > 0 {
            guard let id = item.bundleID, !id.hasPrefix("com.apple.") else { continue }
            positions[id] = min(positions[id] ?? .greatestFiniteMagnitude, item.frame.midX)
        }

        var sections = Settings.sections
        for (id, x) in positions {
            // In normal mode, Always Hidden apps are invisible, so their position is unknown.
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

    // MARK: - Automation

    @objc private func tick() {
        guard !ownMenuOpen, !finishingArrange else { return }
        let now = Date()
        let pointerInBar = pointerInStatusArea()
        let commandDown = NSEvent.modifierFlags.contains(.command)

        // ⌘ held in the menu bar: show everything so icons can be dragged.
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
            if mode == .collapsed && Settings.expandOnHover && !ignoreHoverUntilExit && method != .native {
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

        // Don't collapse while a hidden app has a menu or popover open.
        if hiddenAppHasOpenMenu() {
            lastActivity = now
            return
        }

        // Native hiding blinks the menu bar, so give the user more time before collapsing
        let delay = method == .native ? max(Settings.autoHideDelay, 10) : Settings.autoHideDelay
        if now.timeIntervalSince(lastActivity) >= delay {
            setMode(.collapsed)
        }
    }

    /// Is the pointer in the right half of the menu bar (where the icons are)?
    private func pointerInStatusArea() -> Bool {
        let p = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: {
            p.x >= $0.frame.minX && p.x <= $0.frame.maxX && p.y >= $0.frame.minY && p.y <= $0.frame.maxY
        }) else { return false }

        let barHeight = max(screen.frame.maxY - screen.visibleFrame.maxY, NSStatusBar.system.thickness)
        return p.y >= screen.frame.maxY - barHeight && p.x >= screen.frame.midX
    }

    /// Does a hidden app currently have a menu or popover open?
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

    // MARK: - Clicks

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else { return }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showMenu(from: sender === divider.button ? divider : chevron)
            return
        }

        if sender === divider.button {
            // Clicking the divider toggles arrange mode
            if mode == .arranging { finishArranging() } else { startArranging(sticky: true) }
            return
        }

        switch mode {
        case .arranging:
            finishArranging()
        case .expanded:
            setMode(.collapsed)
            ignoreHoverUntilExit = true   // don't re-expand on hover right away
        case .collapsed:
            setMode(.expanded)
        }
    }

    // MARK: - Menu

    private func showMenu(from item: NSStatusItem) {
        let menu = NSMenu()
        menu.delegate = self

        if method == .needsAccess {
            let access = NSMenuItem(title: L("⚠︎ Grant Access to the Menu Bar App List…"),
                                    action: #selector(grantAppListAccess), keyEquivalent: "")
            access.target = self
            menu.addItem(access)
        }
        if !MenuBarScanner.isTrusted {
            let access = NSMenuItem(title: L("⚠︎ Grant Accessibility Access…"),
                                    action: #selector(openAccessibility), keyEquivalent: "")
            access.target = self
            menu.addItem(access)
            menu.addItem(.separator())
        }

        let arrange = NSMenuItem(title: mode == .arranging ? L("Finish Arranging") : L("Show All Icons to Arrange"),
                                 action: #selector(toggleArrangeFromMenu), keyEquivalent: "")
        arrange.target = self
        menu.addItem(arrange)

        let hint = NSMenuItem(title: L("Tip: Hold ⌘ and drag icons"), action: nil, keyEquivalent: "")
        hint.isEnabled = false
        menu.addItem(hint)

        let assign = NSMenuItem(title: L("Sections"), action: nil, keyEquivalent: "")
        assign.submenu = assignmentMenu()
        menu.addItem(assign)

        let profiles = NSMenuItem(title: profileTitle, action: nil, keyEquivalent: "")
        profiles.submenu = profilesMenu()
        menu.addItem(profiles)

        let covered = MenuBarScanner.behindNotch(lastScan, ownPID: ownPID)
        if !covered.isEmpty {
            let notch = NSMenuItem(title: String(format: L("Behind the Notch (%d)"), covered.count), action: nil, keyEquivalent: "")
            notch.submenu = notchMenu(covered)
            menu.addItem(notch)
        }

        menu.addItem(.separator())

        let hover = NSMenuItem(title: L("Expand on Hover"), action: #selector(toggleHover), keyEquivalent: "")
        hover.target = self
        hover.state = Settings.expandOnHover ? .on : .off
        menu.addItem(hover)

        let autoHide = NSMenuItem(title: L("Auto-Collapse"), action: nil, keyEquivalent: "")
        let autoHideMenu = NSMenu()
        for seconds in [0.0, 2, 3, 5, 10, 30] {
            let title = seconds == 0 ? L("Off") : String(format: L("After %d Seconds"), Int(seconds))
            let entry = NSMenuItem(title: title, action: #selector(setAutoHide(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = seconds
            entry.state = Settings.autoHideDelay == seconds ? .on : .off
            autoHideMenu.addItem(entry)
        }
        autoHide.submenu = autoHideMenu
        menu.addItem(autoHide)

        let shortcut = NSMenuItem(title: L("Keyboard Shortcut"), action: nil, keyEquivalent: "")
        let shortcutMenu = NSMenu()
        for combo in HotKeyCombo.allCases {
            let entry = NSMenuItem(title: combo.title, action: #selector(setHotKey(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = combo.rawValue
            entry.state = Settings.hotKey == combo ? .on : .off
            shortcutMenu.addItem(entry)
        }
        shortcut.submenu = shortcutMenu
        menu.addItem(shortcut)

        menu.addItem(.separator())

        let login = NSMenuItem(title: L("Launch at Login"), action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)

        let language = NSMenuItem(title: L("Language"), action: nil, keyEquivalent: "")
        let languageMenu = NSMenu()
        for option in AppLanguage.allCases {
            let entry = NSMenuItem(title: option.title, action: #selector(setLanguage(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = option.rawValue
            entry.state = option == AppLanguage.current ? .on : .off
            languageMenu.addItem(entry)
        }
        language.submenu = languageMenu
        menu.addItem(language)

        let methodTitle: String
        switch method {
        case .full: methodTitle = L("Hiding: Direct")
        case .native: methodTitle = L("Hiding: Menu Bar Settings (macOS 27.4)")
        case .needsAccess: methodTitle = L("Hiding: Needs Access")
        case .detecting: methodTitle = L("Hiding: Checking…")
        }
        let methodItem = NSMenuItem(title: methodTitle, action: nil, keyEquivalent: "")
        methodItem.isEnabled = false
        menu.addItem(methodItem)

        menu.addItem(updateMenuItem())

        let diagnose = NSMenuItem(title: L("Copy Diagnostics"), action: #selector(copyDiagnostics), keyEquivalent: "")
        diagnose.target = self
        menu.addItem(diagnose)

        menu.addItem(withTitle: L("Quit MenuHide"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }

    /// Submenu: every app with a choice of Visible / Hidden / Always Hidden.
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
            entries.append((String(format: L("%@ (not running)"), id), id, nil))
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

    // MARK: - Profiles

    private var profileTitle: String {
        guard let active = Profiles.active else { return L("Profiles") }
        return Profiles.isActiveUnchanged ? String(format: L("Profile: %@"), active)
                                          : String(format: L("Profile: %@ (changed)"), active)
    }

    private func profilesMenu() -> NSMenu {
        let menu = NSMenu()
        for name in Profiles.names {
            let entry = NSMenuItem(title: name, action: #selector(activateProfile(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = name
            entry.state = Profiles.active == name ? .on : .off
            menu.addItem(entry)
        }
        if !Profiles.names.isEmpty { menu.addItem(.separator()) }

        let save = NSMenuItem(title: L("Save Current Layout as Profile…"), action: #selector(saveProfile), keyEquivalent: "")
        save.target = self
        menu.addItem(save)
        if let active = Profiles.active, !Profiles.isActiveUnchanged {
            let update = NSMenuItem(title: String(format: L("Update “%@”"), active), action: #selector(updateProfile), keyEquivalent: "")
            update.target = self
            menu.addItem(update)
        }

        if !Profiles.names.isEmpty {
            let display = NSMenuItem(title: L("With an External Display"), action: nil, keyEquivalent: "")
            let displayMenu = NSMenu()
            for name in [""] + Profiles.names {
                let entry = NSMenuItem(title: name.isEmpty ? L("Don't Switch") : name,
                                       action: #selector(setDisplayProfile(_:)), keyEquivalent: "")
                entry.target = self
                entry.representedObject = name
                entry.state = (Profiles.displayProfile ?? "") == name ? .on : .off
                displayMenu.addItem(entry)
            }
            display.submenu = displayMenu
            menu.addItem(display)

            let delete = NSMenuItem(title: L("Delete"), action: nil, keyEquivalent: "")
            let deleteMenu = NSMenu()
            for name in Profiles.names {
                let entry = NSMenuItem(title: name, action: #selector(deleteProfile(_:)), keyEquivalent: "")
                entry.target = self
                entry.representedObject = name
                deleteMenu.addItem(entry)
            }
            delete.submenu = deleteMenu
            menu.addItem(delete)
        }
        return menu
    }

    @objc private func activateProfile(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String, Profiles.activate(name) else { return }
        if mode != .arranging { apply() }
    }

    @objc private func saveProfile() {
        let alert = NSAlert()
        alert.messageText = L("Save Profile")
        alert.informativeText = L("Saves which apps are Visible, Hidden and Always Hidden right now.")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.placeholderString = L("e.g. Work, Presentation")
        alert.accessoryView = field
        alert.addButton(withTitle: L("Save"))
        alert.addButton(withTitle: L("Cancel"))
        NSApp.activate()
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        Profiles.save(name)
    }

    @objc private func updateProfile() {
        if let active = Profiles.active { Profiles.save(active) }
    }

    @objc private func setDisplayProfile(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        Profiles.displayProfile = name.isEmpty ? nil : name
        Profiles.beforeDisplay = nil
        if Profiles.displaysChanged(), mode != .arranging { apply() }
    }

    @objc private func deleteProfile(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        Profiles.delete(name)
    }

    // MARK: - Notch

    /// Icons covered by the notch, each opens its menu when chosen.
    private func notchMenu(_ items: [MenuBarItem]) -> NSMenu {
        let menu = NSMenu()
        for item in items.sorted(by: { $0.frame.minX < $1.frame.minX }) {
            let app = NSRunningApplication(processIdentifier: item.pid)
            let entry = NSMenuItem(title: app?.localizedName ?? item.bundleID ?? "pid \(item.pid)",
                                   action: #selector(pressCoveredItem(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = [Int(item.pid), item.frame.origin.x, item.frame.origin.y, item.frame.width, item.frame.height]
            if let icon = app?.icon?.copy() as? NSImage {
                icon.size = NSSize(width: 16, height: 16)
                entry.image = icon
            }
            menu.addItem(entry)
        }
        menu.addItem(.separator())
        let tip = NSMenuItem(title: L("Tip: Move rarely used icons to Hidden to make room."), action: nil, keyEquivalent: "")
        tip.isEnabled = false
        menu.addItem(tip)
        return menu
    }

    @objc private func pressCoveredItem(_ sender: NSMenuItem) {
        guard let values = sender.representedObject as? [Any], values.count == 5,
              let pid = values[0] as? Int else { return }
        let numbers = values.dropFirst().compactMap { ($0 as? CGFloat) ?? ($0 as? Double).map { CGFloat($0) } }
        guard numbers.count == 4 else { return }
        let frame = CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
        // Let our own menu close first, then click the covered icon
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.25) {
            MenuBarScanner.press(pid: pid_t(pid), frame: frame)
        }
    }

    // MARK: - Updates

    private func updateMenuItem() -> NSMenuItem {
        if let release = updater.release, updater.phase == .available {
            let item = NSMenuItem(title: String(format: L("Update to %@…"), release.version),
                                  action: #selector(installUpdate), keyEquivalent: "")
            item.target = self
            return item
        }
        let title: String
        switch updater.phase {
        case .checking: title = L("Checking for Updates…")
        case .downloading, .installing: title = L("Installing Update…")
        case .upToDate: title = L("Check for Updates (Up to Date)")
        default: title = L("Check for Updates")
        }
        let item = NSMenuItem(title: title, action: #selector(checkForUpdates), keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func checkForUpdates() {
        updater.check()
        // Report the result once the check is done
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self else { return }
            switch self.updater.phase {
            case .available: self.installUpdate()
            case .upToDate:
                self.showAlert(L("MenuHide Is Up to Date"), String(format: L("Version %@ is the newest."), Updater.currentVersion))
            case .failed(let message): self.showAlert(L("Update Check Failed"), message)
            default: break
            }
        }
    }

    @objc private func installUpdate() {
        guard let release = updater.release else { return }
        let alert = NSAlert()
        alert.messageText = String(format: L("MenuHide %@ Is Available"), release.version)
        alert.informativeText = String(release.notes.prefix(600))
        alert.addButton(withTitle: L("Install and Relaunch"))
        alert.addButton(withTitle: L("Later"))
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        // Show every icon again before the app is replaced
        bridge.releaseRestriction()
        if method == .native, (try? NativeHider.apply(hidden: [])).map({ !$0.isEmpty }) == true {
            Self.restartMenuBarAgent()
        }
        updater.install()
    }

    @objc private func setHotKey(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let combo = HotKeyCombo(rawValue: raw) else { return }
        Settings.hotKey = combo
        hotKey.register(combo)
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

    @objc private func setLanguage(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let option = AppLanguage(rawValue: raw), option != AppLanguage.current else { return }
        AppLanguage.current = option

        let alert = NSAlert()
        alert.messageText = L("Restart MenuHide to change the language?")
        alert.addButton(withTitle: L("Restart Now"))
        alert.addButton(withTitle: L("Later"))
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn { relaunch() }
    }

    private func relaunch() {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        bridge.releaseRestriction()
        if method == .native { _ = try? NativeHider.apply(hidden: []) }
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }

    @objc private func copyDiagnostics() {
        var lines = ["MenuHide – mode: \(mode), method: \(method), accessibility: \(MenuBarScanner.isTrusted), app list access: \(AppListAccess.hasBookmark)",
                     "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)", "", "Last scan:"]
        for item in lastScan.sorted(by: { $0.frame.minX < $1.frame.minX }) {
            let name = item.pid == ownPID ? "★ MenuHide" : (item.bundleID ?? "pid \(item.pid)")
            lines.append(String(format: "x=%6.0f  b=%4.0f  %@  %@", item.frame.minX, item.frame.width,
                                name, item.identifier ?? ""))
        }
        lines.append("")
        lines.append("Sections:")
        for (id, section) in Settings.sections.sorted(by: { $0.key < $1.key }) {
            lines.append("\(section.title): \(id)")
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
    }

    // MARK: - Helpers

    private func askForAccessibility() {
        let alert = NSAlert()
        alert.messageText = L("Accessibility Access Required")
        alert.informativeText = L("To see where you dragged the icons, MenuHide needs access under Privacy & Security → Accessibility.")
        alert.addButton(withTitle: L("Open Settings"))
        alert.addButton(withTitle: L("Cancel"))
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn { openAccessibility() }
    }

    /// macOS 27 only recognizes the app inside an Applications folder.
    /// If it runs from somewhere else (e.g. from Xcode), offer to copy it there.
    private func moveToApplicationsIfNeeded() -> Bool {
        let path = Bundle.main.bundlePath
        let userApps = NSHomeDirectory() + "/Applications/"
        if path.hasPrefix("/Applications/") || path.hasPrefix(userApps) { return false }

        let alert = NSAlert()
        alert.messageText = L("Copy MenuHide to Applications?")
        alert.informativeText = L("macOS only recognizes MenuHide in the Applications folder. Running from here, it would hide its own icons too.")
        alert.addButton(withTitle: L("Copy and Relaunch"))
        alert.addButton(withTitle: L("Run From Here Anyway"))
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
