import AppKit

/// Lets a menu item run a closure. The item keeps it alive.
private final class MenuAction: NSObject {
    private let perform: () -> Void

    init(_ perform: @escaping () -> Void) {
        self.perform = perform
    }

    @objc func run() { perform() }
}

extension NSMenuItem {
    static func action(_ title: String, perform: @escaping () -> Void) -> NSMenuItem {
        let action = MenuAction(perform)
        let item = NSMenuItem(title: title, action: #selector(MenuAction.run), keyEquivalent: "")
        item.target = action
        item.representedObject = action
        return item
    }
}
