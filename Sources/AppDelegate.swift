import AppKit
import QuickLookUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let stack = StackController()
    private var watchers: [DirectoryWatcher] = []
    private var watchedPaths: Set<String> = []

    private static let dwellKey = "SplayDwellSeconds"

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let bundleID = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .contains(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier })
        {
            NSApp.terminate(nil)
            return
        }

        stack.dwell = UserDefaults.standard.object(forKey: Self.dwellKey) as? Double ?? 15

        Task { await loadConfig() }
        startWatchingDirectories()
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

    private func startWatchingDirectories() {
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
            for watcher in new { await watcher.start() }
        }
    }

    @objc private func screenCapturePrefsChanged() {
        startWatchingDirectories()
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
