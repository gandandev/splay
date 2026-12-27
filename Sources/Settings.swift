import AppKit

/// Where the stack sits on the screen.
enum Corner: String, CaseIterable {
    case topLeft = "top-left"
    case topRight = "top-right"
    case bottomLeft = "bottom-left"
    case bottomRight = "bottom-right"

    var isTop: Bool { self == .topLeft || self == .topRight }
    var isLeft: Bool { self == .topLeft || self == .bottomLeft }

    fileprivate var title: String {
        switch self {
        case .topLeft: "Top Left"
        case .topRight: "Top Right"
        case .bottomLeft: "Bottom Left"
        case .bottomRight: "Bottom Right"
        }
    }
}

/// What the user can change. Kept in the app's own defaults, so it needs no permission and survives updates.
enum Settings {
    private static let cornerKey = "SplayCorner"
    private static let dockKey = "SplayShowInDock"
    private static let menuBarKey = "SplayShowInMenuBar"

    static var corner: Corner {
        get { UserDefaults.standard.string(forKey: cornerKey).flatMap(Corner.init) ?? .bottomRight }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: cornerKey) }
    }

    static var showsInDock: Bool {
        get { UserDefaults.standard.bool(forKey: dockKey) }
        set { UserDefaults.standard.set(newValue, forKey: dockKey) }
    }

    static var showsInMenuBar: Bool {
        get { UserDefaults.standard.bool(forKey: menuBarKey) }
        set { UserDefaults.standard.set(newValue, forKey: menuBarKey) }
    }

    /// The same few items wherever settings open. `onChange` applies them.
    static func menu(onChange: @escaping () -> Void) -> NSMenu {
        let menu = NSMenu(title: "Settings")
        menu.addItem(.sectionHeader(title: "Position"))
        for corner in Corner.allCases {
            let item = NSMenuItem.action(corner.title) {
                self.corner = corner
                onChange()
            }
            item.state = corner == self.corner ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let dock = NSMenuItem.action("Show in Dock") {
            showsInDock.toggle()
            onChange()
        }
        dock.state = showsInDock ? .on : .off
        menu.addItem(dock)
        let menuBar = NSMenuItem.action("Show in Menu Bar") {
            showsInMenuBar.toggle()
            onChange()
        }
        menuBar.state = showsInMenuBar ? .on : .off
        menu.addItem(menuBar)
        return menu
    }
}
