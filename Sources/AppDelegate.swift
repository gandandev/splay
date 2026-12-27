import AppKit
import QuickLookUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let stack = StackController()
    private var watchers: [DirectoryWatcher] = []
    private var watchedPaths: Set<String> = []
    private let updater = Updater()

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

        Task { await loadConfig() }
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
        // Opening the app again also picks up changes to the config.
        Task {
            await loadConfig()
            if !flag, stack.canRestore { stack.restoreLast() }
        }
        return false
    }

    private func loadConfig() async {
        let config = await Config.load()
        stack.preferredCorner = config.position
        showDockIcon(config.showDockIcon)
    }

    private func showDockIcon(_ isShown: Bool) {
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
