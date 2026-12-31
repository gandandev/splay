import AppKit

/// Where the stack sits on the screen.
enum Corner: String, CaseIterable {
    case topLeft = "top-left"
    case topRight = "top-right"
    case bottomLeft = "bottom-left"
    case bottomRight = "bottom-right"

    var isTop: Bool { self == .topLeft || self == .topRight }
    var isLeft: Bool { self == .topLeft || self == .bottomLeft }

    var title: String {
        switch self {
        case .topLeft: "Top Left"
        case .topRight: "Top Right"
        case .bottomLeft: "Bottom Left"
        case .bottomRight: "Bottom Right"
        }
    }
}

/// How long a stack stays on screen before leaving. Zero keeps it until dismissed.
enum Dwell {
    static let defaultSeconds: TimeInterval = 15
    static let minCustomSeconds: TimeInterval = 1
    static let maxCustomSeconds: TimeInterval = 3600
    static let sliderRange: ClosedRange<TimeInterval> = 3...60

    static let presets: [(seconds: TimeInterval, title: String)] = [
        (5, "5 Seconds"),
        (10, "10 Seconds"),
        (15, "15 Seconds"),
        (30, "30 Seconds"),
        (60, "1 Minute"),
        (0, "Until Dismissed")
    ]

    static func matches(_ a: TimeInterval, _ b: TimeInterval) -> Bool {
        abs(a - b) < 0.001
    }

    static func matchesPreset(_ seconds: TimeInterval) -> Bool {
        presets.contains { matches($0.seconds, seconds) }
    }

    static func clamp(_ seconds: TimeInterval) -> TimeInterval {
        guard seconds.isFinite else { return defaultSeconds }
        if seconds <= 0 { return 0 }
        return min(maxCustomSeconds, max(minCustomSeconds, seconds))
    }

    static func label(for seconds: TimeInterval) -> String {
        if seconds <= 0 { return "Until Dismissed" }
        if let preset = presets.first(where: { matches($0.seconds, seconds) }) { return preset.title }
        let rounded = (seconds * 10).rounded() / 10
        if abs(rounded - rounded.rounded()) < 0.001 {
            let whole = Int(rounded.rounded())
            if whole >= 60, whole % 60 == 0 {
                let minutes = whole / 60
                return minutes == 1 ? "1 Minute" : "\(minutes) Minutes"
            }
            return whole == 1 ? "1 Second" : "\(whole) Seconds"
        }
        return "\(rounded) Seconds"
    }

    static func inputText(for seconds: TimeInterval) -> String {
        let rounded = (seconds * 10).rounded() / 10
        if abs(rounded - rounded.rounded()) < 0.001 { return "\(Int(rounded.rounded()))" }
        return "\(rounded)"
    }
}

/// What the user can change. Kept in the app's own defaults, so it needs no permission and survives updates.
enum Settings {
    private static let cornerKey = "SplayCorner"
    private static let dwellKey = "SplayDwellSeconds"
    private static let lastDwellKey = "SplayLastDwellSeconds"
    private static let dockKey = "SplayShowInDock"
    private static let menuBarKey = "SplayShowInMenuBar"

    static var corner: Corner {
        get { UserDefaults.standard.string(forKey: cornerKey).flatMap(Corner.init) ?? .bottomRight }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: cornerKey) }
    }

    static var dwell: TimeInterval {
        get {
            guard let raw = UserDefaults.standard.object(forKey: dwellKey) as? Double, raw.isFinite else {
                return Dwell.defaultSeconds
            }
            return max(0, raw)
        }
        set {
            let value = Dwell.clamp(newValue)
            UserDefaults.standard.set(value, forKey: dwellKey)
            if value > 0 { UserDefaults.standard.set(value, forKey: lastDwellKey) }
        }
    }

    /// Last non-zero duration, restored when turning off "Until Dismissed".
    static var lastTimedDwell: TimeInterval {
        guard let raw = UserDefaults.standard.object(forKey: lastDwellKey) as? Double,
              raw.isFinite, raw > 0 else {
            return Dwell.defaultSeconds
        }
        return Dwell.clamp(raw)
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
    static func menu(onChange: @escaping () -> Void, onCustomDwell: @escaping () -> Void) -> NSMenu {
        let menu = NSMenu(title: "Settings")
        populate(menu, onChange: onChange, onCustomDwell: onCustomDwell)
        return menu
    }

    static func populate(_ menu: NSMenu, onChange: @escaping () -> Void, onCustomDwell: @escaping () -> Void) {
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
        menu.addItem(.sectionHeader(title: "Stay on Screen"))
        let currentDwell = self.dwell
        for preset in Dwell.presets {
            let item = NSMenuItem.action(preset.title) {
                self.dwell = preset.seconds
                onChange()
            }
            item.state = Dwell.matches(currentDwell, preset.seconds) ? .on : .off
            menu.addItem(item)
        }
        let isCustom = !Dwell.matchesPreset(currentDwell)
        let customTitle = isCustom ? "Custom (\(Dwell.label(for: currentDwell)))…" : "Custom…"
        let custom = NSMenuItem.action(customTitle) {
            onCustomDwell()
        }
        custom.state = isCustom ? .on : .off
        menu.addItem(custom)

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
    }
}
