import AppKit
import QuickLookUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let stack = StackController()
    private var watchers: [DirectoryWatcher] = []
    private var watchedPaths: Set<String> = []
    private let updater = Updater()
    private var statusItem: NSStatusItem?
    /// Where the user was before they clicked Splay in the Dock.
    private var previousApp: NSRunningApplication?

    private static let dwellKey = "SplayDwellSeconds"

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

        stack.dwell = UserDefaults.standard.object(forKey: Self.dwellKey) as? Double ?? 15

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
        // A menu would hold up whoever asked, so it opens after the answer. Not in a Task: new shots would wait for it.
        RunLoop.main.perform { [weak self] in
            MainActor.assumeIsolated { self?.bringBackStack() }
        }
        return false
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? { settingsMenu() }

    /// Brings back the last stack. With nothing to bring back, opens the settings instead of doing nothing.
    private func bringBackStack() {
        guard stack.bringBack() else {
            settingsMenu().popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
            return
        }
        // The stack never needs focus, so it goes back to where the user was. Splay only gets it a moment after the click.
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
        Settings.menu { [weak self] in self?.applySettings() }
    }

    private func applySettings() {
        stack.move(to: Settings.corner)
        showInDock(Settings.showsInDock)
        showInMenuBar(Settings.showsInMenuBar)
    }

    private func showInDock(_ isShown: Bool) {
        let policy: NSApplication.ActivationPolicy = isShown ? .regular : .accessory
        guard NSApp.activationPolicy() != policy else { return }
        NSApp.setActivationPolicy(policy)
        // With a Dock icon the app also gets the menu bar, which needs at least a way to quit.
        NSApp.mainMenu = isShown ? Self.makeMainMenu() : nil
    }

    private static func makeMainMenu() -> NSMenu {
        let appMenu = NSMenu()
        appMenu.addItem(
            withTitle: "Quit Splay", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"
        )
        let appItem = NSMenuItem()
        appItem.submenu = appMenu
        let menu = NSMenu()
        menu.addItem(appItem)
        return menu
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
        item.button?.target = self
        item.button?.action = #selector(statusItemClicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem = item
    }

    /// A click brings the stack back, or sends it away again. A right-click opens the settings.
    @objc private func statusItemClicked() {
        let event = NSApp.currentEvent
        let wantsMenu = event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true
        if !wantsMenu, stack.toggle() { return }
        // Only an item that has a menu opens it in the right place, and one that keeps it never reports clicks.
        statusItem?.menu = settingsMenu()
        statusItem?.button?.performClick(nil)
        statusItem?.menu = nil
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
            if stack.isIdle, isUserAway || Date.now > deadline {
                knownFiles = [:]
                for watcher in watchers { knownFiles[watcher.directory.path] = await watcher.reportedFiles }
                // A shot may have come in meanwhile. From here to the exit nothing else can.
                if stack.isIdle { break }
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
