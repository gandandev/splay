import AppKit
import QuartzCore

private final class FloatingStackPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class StackContainerView: NSView {
    var onHoverChanged: ((Bool) -> Void)?
    private var trackingAreaRef: NSTrackingArea?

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
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onHoverChanged?(false)
    }
}

/// Draggable pill in the expanded header so the user can drag ALL stacked screenshots in one motion.
private final class DragAllPillView: NSView, NSDraggingSource {
    var urlsProvider: (() -> [URL])?
    var thumbProvider: (() -> NSImage?)?
    var onDragStateChanged: ((Bool) -> Void)?

    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private var mouseDownPoint: NSPoint?
    private var didStartDrag = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 11
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.14).cgColor
        layer?.borderWidth = 0.75
        layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor

        iconView.image = NSImage(systemSymbolName: "square.stack.3d.up.fill", accessibilityDescription: "Drag all")
        iconView.contentTintColor = .white
        iconView.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        titleLabel.textColor = .white
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView(views: [iconView, titleLabel])
        stack.orientation = .horizontal
        stack.spacing = 5
        stack.edgeInsets = NSEdgeInsets(top: 3, left: 8, bottom: 3, right: 9)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 13),
            iconView.heightAnchor.constraint(equalToConstant: 13),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        toolTip = "Drag to drop all stacked screenshots at once"
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setCount(_ count: Int) {
        titleLabel.stringValue = "Drag all (\(count))"
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = convert(event.locationInWindow, from: nil)
        didStartDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !didStartDrag, let start = mouseDownPoint else { return }
        let cur = convert(event.locationInWindow, from: nil)
        if hypot(cur.x - start.x, cur.y - start.y) < 3 { return }

        let urls = urlsProvider?() ?? []
        guard !urls.isEmpty else { return }
        didStartDrag = true

        let fallbackThumb = thumbProvider?() ?? NSImage(size: NSSize(width: 120, height: 80))
        let dragItems: [NSDraggingItem] = urls.enumerated().map { idx, url in
            let d = NSDraggingItem(pasteboardWriter: url as NSURL)
            let off = CGFloat(min(idx, 3)) * 5
            d.setDraggingFrame(NSRect(x: off, y: off, width: 140, height: 96), contents: fallbackThumb)
            return d
        }
        onDragStateChanged?(true)
        let session = beginDraggingSession(with: dragItems, event: event, source: self)
        session.draggingFormation = .pile
    }

    override func mouseUp(with event: NSEvent) {
        mouseDownPoint = nil
        didStartDrag = false
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        return context == .outsideApplication ? [.copy, .move, .link] : [.copy]
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        onDragStateChanged?(false)
    }
}

private final class FlippedClipView: NSClipView {
    override var isFlipped: Bool { true }
}

final class StackOverlayController {
    var dwellDuration: TimeInterval = 15.0 { // 0 = manual (never auto-dismiss)
        didSet {
            if !items.isEmpty {
                resetTimer()
                updateRing()
            }
        }
    }

    var onHistoryUpdated: (([ShotItem]) -> Void)?

    private(set) var items: [ShotItem] = []
    private(set) var lastDismissedItems: [ShotItem] = []

    private var isExpanded = false
    private var isHovered = false
    private var isDragging = false

    private var elapsed: TimeInterval = 0
    private var lastTickDate: Date?
    private var timer: Timer?

    private let panel: FloatingStackPanel
    private let rootView: StackContainerView
    private let progressRing = ProgressRingView(frame: NSRect(x: 0, y: 0, width: 30, height: 30))

    // Layout constants
    private let cardWidth: CGFloat = 196
    private let cardHeight: CGFloat = 132
    private let edgeMargin: CGFloat = 18
    private let maxVisibleStack = 12

    init() {
        let initialFrame = NSRect(x: 0, y: 0, width: 228, height: 174)
        panel = FloatingStackPanel(
            contentRect: initialFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]

        rootView = StackContainerView(frame: NSRect(origin: .zero, size: initialFrame.size))
        rootView.wantsLayer = true
        rootView.autoresizingMask = [.width, .height]
        panel.contentView = rootView

        rootView.onHoverChanged = { [weak self] hovered in
            self?.handleHoverChange(hovered)
        }

        progressRing.onDismissClick = { [weak self] in
            self?.dismissStack(animated: true)
        }
    }

    func addShot(url: URL, isVideo: Bool) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let thumb = ShotItem.loadThumbnail(for: url, isVideo: isVideo)
                ?? NSWorkspace.shared.icon(forFile: url.path)
            let item = ShotItem(url: url, isVideo: isVideo, thumbnail: thumb)

            DispatchQueue.main.async {
                let wasEmpty = self.items.isEmpty
                // Remove duplicate path if re-triggered
                self.items.removeAll { $0.url.path == url.path }
                self.items.insert(item, at: 0)
                if self.items.count > self.maxVisibleStack {
                    self.items = Array(self.items.prefix(self.maxVisibleStack))
                }

                self.elapsed = 0
                self.lastTickDate = Date()
                self.onHistoryUpdated?(self.items)
                self.rebuildLayout(animateEntrance: wasEmpty)
                self.startTimerIfNeeded()
                self.updateRing()
            }
        }
    }

    func restoreLastStack() {
        let existing = lastDismissedItems.filter { FileManager.default.fileExists(atPath: $0.url.path) }
        guard !existing.isEmpty else { return }
        items = existing
        isExpanded = existing.count > 1
        elapsed = 0
        lastTickDate = Date()
        rebuildLayout(animateEntrance: true)
        startTimerIfNeeded()
        updateRing()
    }

    func dismissStack(animated: Bool) {
        stopTimer()
        if !items.isEmpty {
            lastDismissedItems = items
        }
        items.removeAll()
        isExpanded = false
        isHovered = false
        isDragging = false

        if animated && panel.isVisible {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.22
                ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
                panel.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                guard let self else { return }
                if self.items.isEmpty {
                    self.panel.orderOut(nil)
                    self.panel.alphaValue = 1
                }
            })
        } else {
            panel.orderOut(nil)
            panel.alphaValue = 1
        }
    }

    private func handleHoverChange(_ hovered: Bool) {
        isHovered = hovered
        if !hovered {
            lastTickDate = Date()
        }
        updateRing()
    }

    private func handleDragStateChanged(_ dragging: Bool) {
        isDragging = dragging
        if !dragging {
            lastTickDate = Date()
        }
        updateRing()
    }

    private func resetTimer() {
        elapsed = 0
        lastTickDate = Date()
        startTimerIfNeeded()
    }

    private func startTimerIfNeeded() {
        stopTimer()
        guard !items.isEmpty, dwellDuration > 0 else { return }
        lastTickDate = Date()
        let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        let now = Date()
        defer { lastTickDate = now }

        guard !items.isEmpty else {
            stopTimer()
            return
        }
        guard dwellDuration > 0 else { return }
        if isHovered || isDragging {
            updateRing()
            return
        }

        if let prev = lastTickDate {
            elapsed += max(0, now.timeIntervalSince(prev))
        }
        updateRing()

        if elapsed >= dwellDuration {
            dismissStack(animated: true)
        }
    }

    private func updateRing() {
        if dwellDuration <= 0 {
            progressRing.update(progress: 0, remainingSeconds: 0, isPaused: false, isManual: true)
            return
        }
        let prog = CGFloat(min(1.0, max(0.0, elapsed / dwellDuration)))
        let rem = max(0, Int(ceil(dwellDuration - elapsed)))
        progressRing.update(progress: prog, remainingSeconds: rem, isPaused: isHovered || isDragging, isManual: false)
    }

    // MARK: - Actions

    private func copyItem(_ item: ShotItem) {
        let pb = NSPasteboard.general
        pb.clearContents()
        if !item.isVideo, let img = NSImage(contentsOf: item.url) {
            pb.writeObjects([img, item.url as NSURL])
        } else {
            pb.writeObjects([item.url as NSURL])
        }
    }

    @objc private func copyAllItems() {
        guard !items.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(items.map { $0.url as NSURL })
    }

    private func openItem(_ item: ShotItem) {
        NSWorkspace.shared.open(item.url)
    }

    private func trashItem(_ item: ShotItem) {
        try? FileManager.default.trashItem(at: item.url, resultingItemURL: nil)
        items.removeAll { $0.id == item.id }
        if items.isEmpty {
            dismissStack(animated: true)
        } else {
            if items.count == 1 {
                isExpanded = false
            }
            rebuildLayout(animateEntrance: false)
            updateRing()
        }
    }

    @objc private func trashAllItems() {
        for item in items {
            try? FileManager.default.trashItem(at: item.url, resultingItemURL: nil)
        }
        lastDismissedItems.removeAll()
        items.removeAll()
        dismissStack(animated: true)
    }

    @objc private func toggleExpanded() {
        guard items.count > 1 else { return }
        isExpanded.toggle()
        rebuildLayout(animateEntrance: false)
    }

    // MARK: - Layout

    private func activeScreen() -> NSScreen {
        let mouse = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) {
            return screen
        }
        return NSScreen.main ?? NSScreen.screens[0]
    }

    private func targetPanelFrame(size: NSSize) -> NSRect {
        let vis = activeScreen().visibleFrame
        let x = vis.maxX - size.width - edgeMargin
        let y = vis.minY + edgeMargin
        return NSRect(x: round(x), y: round(y), width: round(size.width), height: round(size.height))
    }

    private func rebuildLayout(animateEntrance: Bool) {
        guard !items.isEmpty else {
            dismissStack(animated: true)
            return
        }

        // Remove old subviews except we re-add progressRing fresh in the right spot
        rootView.subviews.forEach { $0.removeFromSuperview() }

        let targetSize: NSSize
        if isExpanded && items.count > 1 {
            targetSize = buildExpandedUI()
        } else {
            isExpanded = false
            targetSize = buildCollapsedUI()
        }

        let frame = targetPanelFrame(size: targetSize)
        if animateEntrance || !panel.isVisible {
            var startFrame = frame
            startFrame.origin.x += 26
            panel.setFrame(startFrame, display: true)
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.24
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(frame, display: true)
                panel.animator().alphaValue = 1
            }
        } else {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.20
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().setFrame(frame, display: true)
            }
            panel.orderFrontRegardless()
        }
    }

    private func buildCollapsedUI() -> NSSize {
        let peekCount = min(items.count - 1, 2)
        let peekStepY: CGFloat = 9
        let topPadding: CGFloat = 14 + CGFloat(peekCount) * peekStepY
        let sidePadding: CGFloat = 14
        let bottomPadding: CGFloat = 14

        let totalW = cardWidth + sidePadding * 2
        let totalH = cardHeight + topPadding + bottomPadding

        // Draw back-most stacked cards first so newer cards layer cleanly on top ("쌓이게")
        for depth in stride(from: peekCount, through: 1, by: -1) {
            let backItem = items[depth]
            let shrinkW = CGFloat(depth) * 14
            let w = cardWidth - shrinkW
            let h = cardHeight - CGFloat(depth) * 6
            let x = sidePadding + shrinkW / 2
            let y = bottomPadding + CGFloat(depth) * peekStepY + CGFloat(depth) * 6

            let backView = NSView(frame: NSRect(x: x, y: y, width: w, height: h))
            backView.wantsLayer = true
            backView.layer?.cornerRadius = 11
            backView.layer?.masksToBounds = false
            backView.layer?.shadowColor = NSColor.black.cgColor
            backView.layer?.shadowOpacity = 0.35
            backView.layer?.shadowRadius = 8
            backView.layer?.shadowOffset = CGSize(width: 0, height: -2)

            let inner = NSView(frame: backView.bounds)
            inner.wantsLayer = true
            inner.layer?.cornerRadius = 11
            inner.layer?.masksToBounds = true
            inner.layer?.backgroundColor = NSColor(calibratedWhite: 0.14, alpha: 1).cgColor
            inner.layer?.borderWidth = 1.0
            inner.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
            inner.layer?.contentsGravity = .resizeAspectFill
            inner.layer?.contents = backItem.thumbnail
            inner.alphaValue = depth == 1 ? 0.88 : 0.70
            backView.addSubview(inner)
            rootView.addSubview(backView)
        }

        // Front-most card shadow wrapper + interactive card
        let frontFrame = NSRect(x: sidePadding, y: bottomPadding, width: cardWidth, height: cardHeight)
        let shadowHost = NSView(frame: frontFrame)
        shadowHost.wantsLayer = true
        shadowHost.layer?.shadowColor = NSColor.black.cgColor
        shadowHost.layer?.shadowOpacity = 0.50
        shadowHost.layer?.shadowRadius = 14
        shadowHost.layer?.shadowOffset = CGSize(width: 0, height: -4)
        rootView.addSubview(shadowHost)

        let topItem = items[0]
        let card = ShotCardView(item: topItem, frame: NSRect(origin: .zero, size: frontFrame.size))
        // Dragging the collapsed stack drags ALL stacked files at once!
        card.dragURLsProvider = { [weak self] in
            let urls = self?.items.map(\.url) ?? [topItem.url]
            return urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        }
        card.onCopy = { [weak self] item in self?.copyItem(item) }
        card.onOpen = { [weak self] item in self?.openItem(item) }
        card.onTrash = { [weak self] item in self?.trashItem(item) }
        card.onDragStateChanged = { [weak self] dragging in self?.handleDragStateChanged(dragging) }
        card.onClick = { [weak self] in
            guard let self else { return }
            if self.items.count > 1 {
                self.toggleExpanded()
            }
        }
        shadowHost.addSubview(card)

        // Stack count badge in top-left of front card when 2+ shots are stacked
        if items.count > 1 {
            let badge = NSButton(title: " \(items.count) shots ▴ ", target: self, action: #selector(toggleExpanded))
            badge.isBordered = false
            badge.wantsLayer = true
            badge.font = NSFont.systemFont(ofSize: 10.5, weight: .bold)
            badge.contentTintColor = .white
            badge.attributedTitle = NSAttributedString(
                string: " \(items.count) shots ▴ ",
                attributes: [
                    .font: NSFont.systemFont(ofSize: 10.5, weight: .bold),
                    .foregroundColor: NSColor.white
                ]
            )
            badge.sizeToFit()
            let bw = max(badge.frame.width + 6, 56)
            let bh: CGFloat = 22
            badge.frame = NSRect(
                x: frontFrame.minX + 8,
                y: frontFrame.maxY - bh - 8,
                width: bw,
                height: bh
            )
            badge.layer?.cornerRadius = bh / 2
            badge.layer?.backgroundColor = NSColor(calibratedWhite: 0.08, alpha: 0.82).cgColor
            badge.layer?.borderWidth = 0.75
            badge.layer?.borderColor = NSColor.white.withAlphaComponent(0.24).cgColor
            badge.toolTip = "Click to expand stack (or drag card to drag all \(items.count) files)"
            rootView.addSubview(badge)
        }

        // Circular loading / countdown ring in top-right of front card
        progressRing.frame = NSRect(
            x: frontFrame.maxX - 30 - 7,
            y: frontFrame.maxY - 30 - 7,
            width: 30,
            height: 30
        )
        rootView.addSubview(progressRing)

        return NSSize(width: totalW, height: totalH)
    }

    private func buildExpandedUI() -> NSSize {
        let cols = items.count >= 4 ? 2 : 1
        let tileW: CGFloat = cols == 2 ? 168 : 204
        let tileH: CGFloat = cols == 2 ? 112 : 132
        let spacing: CGFloat = 10
        let pad: CGFloat = 12
        let headerH: CGFloat = 42

        let rows = Int(ceil(Double(items.count) / Double(cols)))
        let gridW = CGFloat(cols) * tileW + CGFloat(cols - 1) * spacing
        let gridH = CGFloat(rows) * tileH + CGFloat(max(0, rows - 1)) * spacing

        let maxScrollH = min(activeScreen().visibleFrame.height - 140, 440)
        let scrollH = min(gridH + 4, maxScrollH)

        let totalW = gridW + pad * 2
        let totalH = headerH + scrollH + pad * 2

        let bg = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: totalW, height: totalH))
        bg.material = .hudWindow
        bg.blendingMode = .behindWindow
        bg.state = .active
        bg.wantsLayer = true
        bg.layer?.cornerRadius = 16
        bg.layer?.masksToBounds = true
        bg.layer?.borderWidth = 1.0
        bg.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        rootView.addSubview(bg)

        // Header bar (top of panel, non-flipped y = totalH - headerH)
        let headerY = totalH - headerH
        let headerView = NSView(frame: NSRect(x: 0, y: headerY, width: totalW, height: headerH))
        bg.addSubview(headerView)

        let dragAllPill = DragAllPillView(frame: .zero)
        dragAllPill.setCount(items.count)
        let pillWidth = max(108, ceil(dragAllPill.fittingSize.width) + 6)
        dragAllPill.frame = NSRect(x: pad, y: (headerH - 24) / 2, width: pillWidth, height: 24)
        dragAllPill.urlsProvider = { [weak self] in
            self?.items.map(\.url).filter { FileManager.default.fileExists(atPath: $0.path) } ?? []
        }
        dragAllPill.thumbProvider = { [weak self] in self?.items.first?.thumbnail }
        dragAllPill.onDragStateChanged = { [weak self] dragging in self?.handleDragStateChanged(dragging) }
        headerView.addSubview(dragAllPill)

        // Ring on far right of header
        progressRing.frame = NSRect(x: totalW - pad - 28, y: (headerH - 28) / 2, width: 28, height: 28)
        headerView.addSubview(progressRing)

        // Collapse button
        let collapseBtn = makeHeaderIconButton(
            symbol: "chevron.down.circle.fill",
            tooltip: "Collapse stack",
            action: #selector(toggleExpanded)
        )
        collapseBtn.frame = NSRect(x: progressRing.frame.minX - 28, y: (headerH - 22) / 2, width: 22, height: 22)
        headerView.addSubview(collapseBtn)

        // Trash all button
        let trashAllBtn = makeHeaderIconButton(
            symbol: "trash",
            tooltip: "Move all to Trash",
            action: #selector(trashAllItems),
            tint: NSColor(calibratedRed: 1.0, green: 0.48, blue: 0.48, alpha: 0.95)
        )
        trashAllBtn.frame = NSRect(x: collapseBtn.frame.minX - 26, y: (headerH - 22) / 2, width: 22, height: 22)
        headerView.addSubview(trashAllBtn)

        // Subtle divider line
        let divider = NSView(frame: NSRect(x: pad, y: headerY, width: totalW - pad * 2, height: 1))
        divider.wantsLayer = true
        divider.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.10).cgColor
        bg.addSubview(divider)

        // Scrollable card grid
        let scrollView = NSScrollView(frame: NSRect(x: pad, y: pad, width: gridW, height: scrollH))
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = gridH > scrollH
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder

        let clipView = FlippedClipView(frame: scrollView.bounds)
        clipView.drawsBackground = false
        scrollView.contentView = clipView

        let docView = NSView(frame: NSRect(x: 0, y: 0, width: gridW, height: max(gridH, scrollH)))
        for (index, item) in items.enumerated() {
            let col = index % cols
            let row = index / cols
            let x = CGFloat(col) * (tileW + spacing)
            let y = CGFloat(row) * (tileH + spacing)

            let card = ShotCardView(item: item, frame: NSRect(x: x, y: y, width: tileW, height: tileH))
            card.dragURLsProvider = { [item.url] }
            card.onCopy = { [weak self] i in self?.copyItem(i) }
            card.onOpen = { [weak self] i in self?.openItem(i) }
            card.onTrash = { [weak self] i in self?.trashItem(i) }
            card.onDragStateChanged = { [weak self] dragging in self?.handleDragStateChanged(dragging) }
            docView.addSubview(card)
        }

        scrollView.documentView = docView
        bg.addSubview(scrollView)

        return NSSize(width: totalW, height: totalH)
    }

    private func makeHeaderIconButton(symbol: String, tooltip: String, action: Selector, tint: NSColor = .white) -> NSButton {
        let btn = NSButton()
        btn.isBordered = false
        btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)
        btn.contentTintColor = tint
        btn.imageScaling = .scaleProportionallyDown
        btn.toolTip = tooltip
        btn.target = self
        btn.action = action
        return btn
    }
}
