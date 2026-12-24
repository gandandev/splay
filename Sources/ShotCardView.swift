import AppKit

/// A single screenshot card that supports smooth drag-out (single or multi-file),
/// hover action buttons (Copy, Open, Trash), click/double-click, and right-click context menu.
final class ShotCardView: NSView, NSDraggingSource {
    let item: ShotItem
    var dragURLsProvider: (() -> [URL])?
    var onCopy: ((ShotItem) -> Void)?
    var onOpen: ((ShotItem) -> Void)?
    var onTrash: ((ShotItem) -> Void)?
    var onClick: (() -> Void)?
    var onDragStateChanged: ((Bool) -> Void)?

    private let thumbLayerView = NSView()
    private let videoBadge = NSImageView()
    private let actionBar = NSVisualEffectView()
    private let copyButton = NSButton()
    private let openButton = NSButton()
    private let trashButton = NSButton()
    private var trackingAreaRef: NSTrackingArea?
    private var mouseDownPoint: NSPoint?
    private var didStartDrag = false

    init(item: ShotItem, frame: NSRect = .zero) {
        self.item = item
        super.init(frame: frame)
        wantsLayer = true
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        layer?.cornerRadius = 11
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor(calibratedWhite: 0.11, alpha: 0.96).cgColor
        layer?.borderWidth = 1.0
        layer?.borderColor = NSColor.white.withAlphaComponent(0.20).cgColor

        thumbLayerView.wantsLayer = true
        thumbLayerView.layer?.contentsGravity = .resizeAspectFill
        thumbLayerView.layer?.masksToBounds = true
        thumbLayerView.layer?.contents = item.thumbnail
        thumbLayerView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(thumbLayerView)

        NSLayoutConstraint.activate([
            thumbLayerView.leadingAnchor.constraint(equalTo: leadingAnchor),
            thumbLayerView.trailingAnchor.constraint(equalTo: trailingAnchor),
            thumbLayerView.topAnchor.constraint(equalTo: topAnchor),
            thumbLayerView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        if item.isVideo {
            if let sym = NSImage(systemSymbolName: "play.circle.fill", accessibilityDescription: "Video") {
                videoBadge.image = sym
                videoBadge.contentTintColor = .white
                videoBadge.translatesAutoresizingMaskIntoConstraints = false
                addSubview(videoBadge)
                NSLayoutConstraint.activate([
                    videoBadge.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
                    videoBadge.topAnchor.constraint(equalTo: topAnchor, constant: 8),
                    videoBadge.widthAnchor.constraint(equalToConstant: 20),
                    videoBadge.heightAnchor.constraint(equalToConstant: 20)
                ])
            }
        }

        // Hover action bar at bottom of card
        actionBar.material = .hudWindow
        actionBar.blendingMode = .withinWindow
        actionBar.state = .active
        actionBar.wantsLayer = true
        actionBar.layer?.cornerRadius = 8
        actionBar.layer?.masksToBounds = true
        actionBar.alphaValue = 0
        actionBar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(actionBar)

        configureIconButton(copyButton, symbol: "doc.on.doc", tooltip: "Copy image", action: #selector(handleCopy))
        configureIconButton(openButton, symbol: "arrow.up.right.square", tooltip: "Open in Preview", action: #selector(handleOpen))
        configureIconButton(trashButton, symbol: "trash", tooltip: "Move to Trash", action: #selector(handleTrash), tint: NSColor(calibratedRed: 1.0, green: 0.48, blue: 0.48, alpha: 1.0))

        let stack = NSStackView(views: [copyButton, openButton, trashButton])
        stack.orientation = .horizontal
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 3, left: 6, bottom: 3, right: 6)
        stack.translatesAutoresizingMaskIntoConstraints = false
        actionBar.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: actionBar.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: actionBar.trailingAnchor),
            stack.topAnchor.constraint(equalTo: actionBar.topAnchor),
            stack.bottomAnchor.constraint(equalTo: actionBar.bottomAnchor),

            actionBar.centerXAnchor.constraint(equalTo: centerXAnchor),
            actionBar.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -7),
            actionBar.heightAnchor.constraint(equalToConstant: 24)
        ])
    }

    private func configureIconButton(_ btn: NSButton, symbol: String, tooltip: String, action: Selector, tint: NSColor = .white) {
        btn.isBordered = false
        btn.bezelStyle = .regularSquare
        btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)
        btn.contentTintColor = tint
        btn.imageScaling = .scaleProportionallyDown
        btn.toolTip = tooltip
        btn.target = self
        btn.action = action
        btn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            btn.widthAnchor.constraint(equalToConstant: 20),
            btn.heightAnchor.constraint(equalToConstant: 18)
        ])
    }

    func flashCopied() {
        copyButton.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: "Copied")
        copyButton.contentTintColor = NSColor.systemGreen
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
            self?.copyButton.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "Copy image")
            self?.copyButton.contentTintColor = .white
        }
    }

    @objc private func handleCopy() {
        onCopy?(item)
        flashCopied()
    }

    @objc private func handleOpen() {
        onOpen?(item)
    }

    @objc private func handleTrash() {
        onTrash?(item)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            actionBar.animator().alphaValue = 1.0
        }
    }

    override func mouseExited(with event: NSEvent) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            actionBar.animator().alphaValue = 0.0
        }
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = convert(event.locationInWindow, from: nil)
        didStartDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !didStartDrag, let start = mouseDownPoint else { return }
        let cur = convert(event.locationInWindow, from: nil)
        if hypot(cur.x - start.x, cur.y - start.y) < 4 { return }

        let urls = (dragURLsProvider?() ?? [item.url]).filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !urls.isEmpty else { return }
        didStartDrag = true

        let dragItems: [NSDraggingItem] = urls.enumerated().map { idx, url in
            let draggingItem = NSDraggingItem(pasteboardWriter: url as NSURL)
            let offset = CGFloat(min(idx, 3)) * 5.0
            let previewFrame = NSRect(
                x: offset,
                y: offset,
                width: min(bounds.width, 150),
                height: min(bounds.height, 104)
            )
            let thumb = (idx == 0) ? item.thumbnail : (ShotItem.loadThumbnail(for: url, isVideo: false) ?? item.thumbnail)
            draggingItem.setDraggingFrame(previewFrame, contents: thumb)
            return draggingItem
        }

        onDragStateChanged?(true)
        let session = beginDraggingSession(with: dragItems, event: event, source: self)
        session.draggingFormation = .pile
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            mouseDownPoint = nil
            didStartDrag = false
        }
        guard !didStartDrag else { return }
        if event.clickCount == 2 {
            onOpen?(item)
        } else if event.clickCount == 1 {
            onClick?()
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        let copyItem = NSMenuItem(title: "Copy Image", action: #selector(handleCopy), keyEquivalent: "")
        copyItem.target = self
        menu.addItem(copyItem)

        let openItem = NSMenuItem(title: "Open in Preview", action: #selector(handleOpen), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        let revealItem = NSMenuItem(title: "Reveal in Finder", action: #selector(handleReveal), keyEquivalent: "")
        revealItem.target = self
        menu.addItem(revealItem)

        menu.addItem(.separator())

        let trashItem = NSMenuItem(title: "Move to Trash", action: #selector(handleTrash), keyEquivalent: "")
        trashItem.target = self
        menu.addItem(trashItem)
        return menu
    }

    @objc private func handleReveal() {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    // MARK: - NSDraggingSource

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        switch context {
        case .outsideApplication:
            return [.copy, .move, .link]
        case .withinApplication:
            return [.copy]
        @unknown default:
            return [.copy]
        }
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        onDragStateChanged?(false)
    }
}
