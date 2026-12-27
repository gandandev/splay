import AppKit
import QuickLookUI

/// Shows shots in the system Quick Look panel, zooming from and back to their cards.
final class QuickLook: NSObject {
    var onClose: (() -> Void)?
    /// Screen frame of a shot's card, if it is on screen.
    var sourceFrame: ((URL) -> CGRect?)?

    var isOpen: Bool { QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible }

    private var items: [ShotItem] = []
    private var previousApp: NSRunningApplication?

    func show(_ items: [ShotItem], startingAt index: Int) {
        guard let panel = QLPreviewPanel.shared() else { return }
        self.items = items
        if !NSApp.isActive {
            previousApp = NSWorkspace.shared.frontmostApplication
            NSApp.activate()
        }
        panel.updateController()
        panel.makeKeyAndOrderFront(nil)
        panel.reloadData()
        panel.currentPreviewItemIndex = index
    }

    func begin() {
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = self
        panel.delegate = self
    }

    func end() {
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = nil
        panel.delegate = nil
        items = []
        // Hand focus back to whatever the user was doing.
        if let app = previousApp, !app.isTerminated, NSApp.isActive {
            NSApp.yieldActivation(to: app)
            app.activate()
        }
        previousApp = nil
        onClose?()
    }
}

extension QuickLook: @preconcurrency QLPreviewPanelDataSource, @preconcurrency QLPreviewPanelDelegate {
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { items.count }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        items.indices.contains(index) ? items[index].url as NSURL : nil
    }

    func previewPanel(_ panel: QLPreviewPanel!, sourceFrameOnScreenFor item: (any QLPreviewItem)!) -> NSRect {
        guard let url = item.previewItemURL else { return .zero }
        return sourceFrame?(url) ?? .zero
    }
}
