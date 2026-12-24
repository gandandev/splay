import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private let overlayController = StackOverlayController()
    private var watcher: DownloadsWatcher?
    private var recentURLs: [URL] = []

    private let dwellKey = "ShotStackDwellSeconds"
    private let dwellOptions: [(title: String, seconds: TimeInterval)] = [
        ("10 seconds", 10),
        ("15 seconds (Default)", 15),
        ("25 seconds", 25),
        ("45 seconds", 45),
        ("Stay until dismissed", 0)
    ]

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        let savedDwell = UserDefaults.standard.object(forKey: dwellKey) as? Double ?? 15.0
        overlayController.dwellDuration = savedDwell

        overlayController.onHistoryUpdated = { [weak self] items in
            guard let self else { return }
            for item in items.reversed() {
                self.recentURLs.removeAll { $0.path == item.url.path }
                self.recentURLs.insert(item.url, at: 0)
            }
            if self.recentURLs.count > 10 {
                self.recentURLs = Array(self.recentURLs.prefix(10))
            }
            self.rebuildMenu()
        }

        setupStatusItem()
        startWatchingDownloads()
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let btn = item.button {
            btn.image = NSImage(systemSymbolName: "photo.stack", accessibilityDescription: "ShotStack")
            btn.image?.isTemplate = true
            btn.toolTip = "ShotStack — Stacked Screenshot Shelf"
        }
        statusItem = item
        rebuildMenu()
    }

    private func startWatchingDownloads() {
        let downloadsURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
        let w = DownloadsWatcher(directoryURL: downloadsURL) { [weak self] url, isVideo in
            self?.overlayController.addShot(url: url, isVideo: isVideo)
        }
        w.start()
        watcher = w
    }

    private func rebuildMenu() {
        let menu = NSMenu()

        let header = NSMenuItem(title: "ShotStack", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        let restoreItem = NSMenuItem(title: "Show Last Stack", action: #selector(showLastStack), keyEquivalent: "")
        restoreItem.target = self
        restoreItem.isEnabled = !overlayController.lastDismissedItems.isEmpty
        menu.addItem(restoreItem)

        // Dwell time submenu
        let dwellParent = NSMenuItem(title: "Stay Duration", action: nil, keyEquivalent: "")
        let dwellMenu = NSMenu()
        for opt in dwellOptions {
            let mi = NSMenuItem(title: opt.title, action: #selector(selectDwell(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = opt.seconds
            mi.state = abs(overlayController.dwellDuration - opt.seconds) < 0.01 ? .on : .off
            dwellMenu.addItem(mi)
        }
        dwellParent.submenu = dwellMenu
        menu.addItem(dwellParent)

        menu.addItem(.separator())

        if !recentURLs.isEmpty {
            let recHeader = NSMenuItem(title: "Recent Shots", action: nil, keyEquivalent: "")
            recHeader.isEnabled = false
            menu.addItem(recHeader)

            for url in recentURLs.prefix(8) {
                let mi = NSMenuItem(title: url.lastPathComponent, action: #selector(reopenRecent(_:)), keyEquivalent: "")
                mi.target = self
                mi.representedObject = url
                menu.addItem(mi)
            }
            menu.addItem(.separator())
        }

        let openDownloads = NSMenuItem(title: "Open Downloads Folder", action: #selector(openDownloadsFolder), keyEquivalent: "")
        openDownloads.target = self
        menu.addItem(openDownloads)

        let quitItem = NSMenuItem(title: "Quit ShotStack", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem?.menu = menu
    }

    @objc private func selectDwell(_ sender: NSMenuItem) {
        guard let sec = sender.representedObject as? TimeInterval else { return }
        overlayController.dwellDuration = sec
        UserDefaults.standard.set(sec, forKey: dwellKey)
        rebuildMenu()
    }

    @objc private func showLastStack() {
        overlayController.restoreLastStack()
    }

    @objc private func reopenRecent(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        if FileManager.default.fileExists(atPath: url.path) {
            let ext = url.pathExtension.lowercased()
            overlayController.addShot(url: url, isVideo: ext == "mov" || ext == "mp4")
        }
    }

    @objc private func openDownloadsFolder() {
        let downloadsURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
        NSWorkspace.shared.open(downloadsURL)
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
