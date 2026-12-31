import AppKit
import QuickLookUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let stack = StackController()
    private var watchers: [DirectoryWatcher] = []
    private var watchedPaths: Set<String> = []
    private let updater = Updater()
    private var statusItem: NSStatusItem?
    private lazy var settingsWindow = SettingsWindowController { [weak self] in self?.applySettings() }
    /// Where the user was before they clicked Splay in the Dock.
    private var previousApp: NSRunningApplication?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let bundleID = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .contains(where: {
                // Right after an update the old process can still be listed for a moment.
                $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && kill($0.processIdentifier, 0) == 0
            })
        {
            NSApp.terminate(nil)
            return
        }

        NSApp.mainMenu = makeMainMenu()
        stack.settingsMenu = { [weak self] in self?.settingsMenu() ?? NSMenu() }
        applySettings()
        previousApp = NSWorkspace.shared.frontmostApplication
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(appActivated), name: NSWorkspace.didActivateApplicationNotification, object: nil
        )
        let handoff = Handoff.take()
        if let handoff { stack.remember(handoff.lastStack) }
        startWatchingDirectories(knownFiles: handoff?.knownFiles ?? [:])
        updater.start { [weak self] in await self?.install($0) }
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(screenCapturePrefsChanged),
            name: Notification.Name("com.apple.screencapture.prefschanged"), object: nil
        )
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Opening a window or menu during reopen can stall the caller, so run right after returning.
        RunLoop.main.perform { [weak self] in
            MainActor.assumeIsolated { self?.handleReopen() }
        }
        return false
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        populateAppMenu(menu, includeQuit: false)
        return menu
    }

    /// Clicking the Dock icon opens Settings. In silent mode, reopening brings back the last stack (or Settings if none).
    private func handleReopen() {
        if Settings.showsInDock {
            openSettings()
            return
        }
        if !stack.bringBack() {
            openSettings()
            return
        }
        // Bringing back the stack does not need focus, so it goes back to where the user was.
        let app = previousApp
        Task {
            for _ in 0..<15 where !NSApp.isActive { try? await Task.sleep(for: .milliseconds(20)) }
            guard NSApp.isActive, let app, !app.isTerminated else { return }
            NSApp.yieldActivation(to: app)
            app.activate()
        }
    }

    @objc private func appActivated(_ notification: Notification) {
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        if app != .current { previousApp = app }
    }

    // MARK: - Settings

    private func settingsMenu() -> NSMenu {
        Settings.menu(
            onChange: { [weak self] in self?.applySettings() },
            onCustomDwell: { [weak self] in self?.scheduleOpenSettings(focusDwell: true) }
        )
    }

    private func populateAppMenu(_ menu: NSMenu, includeQuit: Bool) {
        menu.removeAllItems()
        let toggleTitle = stack.isShowing ? "Hide Stack" : "Show Last Stack"
        let toggleItem = NSMenuItem.action(toggleTitle) { [weak self] in
            _ = self?.stack.toggle()
        }
        toggleItem.isEnabled = stack.isShowing || stack.canBringBack
        menu.addItem(toggleItem)
        menu.addItem(.separator())

        Settings.populate(
            menu,
            onChange: { [weak self] in self?.applySettings() },
            onCustomDwell: { [weak self] in self?.scheduleOpenSettings(focusDwell: true) }
        )

        menu.addItem(.separator())
        let openItem = NSMenuItem.action("Settings…") { [weak self] in
            self?.scheduleOpenSettings()
        }
        menu.addItem(openItem)

        if includeQuit {
            menu.addItem(
                withTitle: "Quit Splay", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"
            )
        }
    }

    private func scheduleOpenSettings(focusDwell: Bool = false) {
        RunLoop.main.perform { [weak self] in
            MainActor.assumeIsolated { self?.openSettings(focusDwell: focusDwell) }
        }
    }

    private func openSettings(focusDwell: Bool = false) {
        settingsWindow.show(focusDwell: focusDwell)
    }

    @objc private func openSettingsFromMenu() {
        openSettings()
    }

    private func applySettings() {
        stack.move(to: Settings.corner)
        stack.dwell = Settings.dwell
        showInDock(Settings.showsInDock)
        showInMenuBar(Settings.showsInMenuBar)
        settingsWindow.sync()
    }

    private func showInDock(_ isShown: Bool) {
        let policy: NSApplication.ActivationPolicy = isShown ? .regular : .accessory
        guard NSApp.activationPolicy() != policy else { return }
        NSApp.setActivationPolicy(policy)
        // Switching activation policy can push the open Settings window behind other apps.
        settingsWindow.bringToFrontIfVisible()
    }

    private func makeMainMenu() -> NSMenu {
        let mainMenu = NSMenu()

        let appMenu = NSMenu()
        let settingsItem = NSMenuItem(
            title: "Settings…", action: #selector(openSettingsFromMenu), keyEquivalent: ","
        )
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "Quit Splay", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"
        )
        let appItem = NSMenuItem()
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let editItem = NSMenuItem()
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let windowItem = NSMenuItem()
        windowItem.submenu = windowMenu
        mainMenu.addItem(windowItem)

        return mainMenu
    }

    private func showInMenuBar(_ isShown: Bool) {
        guard isShown != (statusItem != nil) else { return }
        guard isShown else {
            statusItem.map(NSStatusBar.system.removeStatusItem)
            statusItem = nil
            return
        }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "photo.stack", accessibilityDescription: "Splay")
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === statusItem?.menu else { return }
        populateAppMenu(menu, includeQuit: true)
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        stack.screensChanged()
    }

    // MARK: - Folders

    private func configuredScreenshotDirectories() -> [URL] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let defaults = UserDefaults(suiteName: "com.apple.screencapture")
        let locationKeys = ["location-screenshot", "location-screenrecording", "location"]
        let targetKeys = ["target-screenshot", "target-screenrecording", "target"]

        var urls: [URL] = []
        var seen = Set<String>()

        func appendIfValid(_ url: URL) {
            let standardized = url.standardizedFileURL
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: standardized.path, isDirectory: &isDir), isDir.boolValue else {
                return
            }
            if seen.insert(standardized.path).inserted {
                urls.append(standardized)
            }
        }

        for key in targetKeys {
            switch defaults?.string(forKey: key)?.lowercased() {
            case "desktop":
                appendIfValid(home.appendingPathComponent("Desktop", isDirectory: true))
            case "documents":
                appendIfValid(home.appendingPathComponent("Documents", isDirectory: true))
            default:
                break
            }
        }

        for key in locationKeys {
            if let raw = defaults?.string(forKey: key), !raw.isEmpty {
                let expanded = (raw as NSString).expandingTildeInPath
                appendIfValid(URL(fileURLWithPath: expanded, isDirectory: true))
            }
        }

        // macOS defaults to ~/Desktop when no custom screencapture location is configured.
        if urls.isEmpty {
            appendIfValid(home.appendingPathComponent("Desktop", isDirectory: true))
        }
        if urls.isEmpty {
            appendIfValid(home.appendingPathComponent("Downloads", isDirectory: true))
        }
        return urls
    }

    private func startWatchingDirectories(knownFiles: [String: Set<String>] = [:]) {
        let directories = configuredScreenshotDirectories()
        let paths = Set(directories.map(\.path))
        guard paths != watchedPaths else { return }
        watchedPaths = paths

        let old = watchers
        watchers = directories.map { directory in
            DirectoryWatcher(directory: directory) { [weak self] url, isVideo in
                self?.stack.add(url: url, isVideo: isVideo)
            }
        }
        let new = watchers
        Task {
            for watcher in old { await watcher.stop() }
            for watcher in new { await watcher.start(knownFiles: knownFiles[watcher.directory.path]) }
        }
    }

    @objc private func screenCapturePrefsChanged() {
        startWatchingDirectories()
    }

    // MARK: - Updates

    /// Waits until nobody is at the Mac and nothing is on screen or on its way there, then restarts as the new version.
    private func install(_ update: Updater.Update) async {
        // Some apps fake input to keep the Mac awake. After a day, an empty screen is enough.
        let deadline = Date.now.addingTimeInterval(24 * 3600)
        var knownFiles: [String: Set<String>] = [:]
        while true {
            if stack.isIdle, !settingsWindow.isVisible, isUserAway || Date.now > deadline {
                knownFiles = [:]
                for watcher in watchers { knownFiles[watcher.directory.path] = await watcher.reportedFiles }
                // A shot may have come in meanwhile. From here to the exit nothing else can.
                if stack.isIdle, !settingsWindow.isVisible { break }
            }
            try? await Task.sleep(for: .seconds(10), tolerance: .seconds(5))
        }
        guard Updater.swapIn(update) else { return }
        Handoff(knownFiles: knownFiles, lastStack: stack.lastShots).save()
        // The LaunchAgent restarts Splay only after an unsuccessful exit.
        exit(EX_TEMPFAIL)
    }

    private var isUserAway: Bool {
        guard let anyInput = CGEventType(rawValue: ~0) else { return false }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput) > 60
    }

    // MARK: - Quick Look

    // Quick Look finds its controller through the responder chain, which ends here.
    // It always calls on the main thread, but the declarations do not say so.
    nonisolated override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }

    nonisolated override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated { stack.quickLook.begin() }
    }

    nonisolated override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated { stack.quickLook.end() }
    }
}
