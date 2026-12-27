import AppKit

struct DragEntry {
    let url: URL
    let image: NSImage
    /// In window coordinates.
    let frame: CGRect
}

/// Press, click, drag and right-click for anything that carries files.
/// Dragging to the near side of the screen slides the stack away. Dragging anywhere else takes the files along.
class DragHandleView: NSView, NSDraggingSource {
    var onPress: ((Bool) -> Void)?
    var onClick: (() -> Void)?
    var onSlide: ((SlideUpdate) -> Void)?
    var onDragStart: (() -> Void)?
    var onDragEnd: ((NSDragOperation) -> Void)?
    var dragEntries: (() -> [DragEntry])?
    var contextMenu: ((NSEvent) -> Void)?

    /// The way to the near side of the screen: 1 is right, -1 is left. Slides are reported in this direction.
    var outward: CGFloat = 1

    /// In screen coordinates, because the window can change size during a press.
    private var pressOrigin: CGPoint?
    private var slideOrigin: CGFloat?
    private var pushPastEdge: CGFloat = 0
    private var slideSpeed = VelocityTracker()

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        // Control-click opens the menu, as everywhere else.
        if event.modifierFlags.contains(.control) {
            contextMenu?(event)
            return
        }
        pressOrigin = screenPoint(of: event)
        onPress?(true)
    }

    override func mouseDragged(with event: NSEvent) {
        if let slideOrigin {
            // The stack lives by the screen edge, where the pointer stops but the hand keeps going.
            if event.deltaX * outward > 0, isAtOuterEdge(event) { pushPastEdge += event.deltaX }
            let x = (screenPoint(of: event).x - slideOrigin + pushPastEdge) * outward
            slideSpeed.add(x, at: event.timestamp)
            onSlide?(.moved(x))
            return
        }
        guard let origin = pressOrigin else { return }
        let point = screenPoint(of: event)
        let travel = CGVector(dx: point.x - origin.x, dy: point.y - origin.y)
        guard hypot(travel.dx, travel.dy) >= 7.5 else { return }
        pressOrigin = nil
        onPress?(false)

        if travel.dx * outward > abs(travel.dy) * 1.15 {
            // Counts from here, so the stack does not jump to catch up.
            slideOrigin = screenPoint(of: event).x
            pushPastEdge = 0
            slideSpeed = VelocityTracker()
            slideSpeed.add(0, at: event.timestamp)
            onSlide?(.moved(0))
        } else {
            carryFiles(with: event, travel: travel)
        }
    }

    private func carryFiles(with event: NSEvent, travel: CGVector) {
        let entries = dragEntries?() ?? []
        guard !entries.isEmpty else { return }
        let items = entries.map { entry in
            let item = NSDraggingItem(pasteboardWriter: entry.url as NSURL)
            // Already where the pointer has taken it, so it stays under the same spot.
            let frame = entry.frame.offsetBy(dx: travel.dx, dy: travel.dy)
            item.setDraggingFrame(convert(frame, from: nil), contents: entry.image)
            return item
        }
        let session = beginDraggingSession(with: items, event: event, source: self)
        session.draggingFormation = items.count > 1 ? .pile : .none
        session.animatesToStartingPositionsOnCancelOrFail = true
        // Comes last: it can resize the window, and the event above uses window coordinates.
        onDragStart?()
    }

    override func mouseUp(with event: NSEvent) {
        if let slideOrigin {
            self.slideOrigin = nil
            let x = (screenPoint(of: event).x - slideOrigin + pushPastEdge) * outward
            slideSpeed.add(x, at: event.timestamp)
            onSlide?(.ended(translation: x, velocity: slideSpeed.velocity))
            return
        }
        guard pressOrigin != nil else { return }
        pressOrigin = nil
        onPress?(false)
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick?() }
    }

    /// True only where the pointer can go no further, not where another display begins.
    private func isAtOuterEdge(_ event: NSEvent) -> Bool {
        let point = screenPoint(of: event)
        let beyond = CGPoint(x: point.x + 2 * outward, y: point.y)
        return !NSScreen.screens.contains { NSMouseInRect(beyond, $0.frame, false) }
    }

    private func screenPoint(of event: NSEvent) -> CGPoint {
        window?.convertPoint(toScreen: event.locationInWindow) ?? event.locationInWindow
    }

    override func rightMouseDown(with event: NSEvent) {
        contextMenu?(event)
    }

    func draggingSession(
        _ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .move, .link] : .copy
    }

    func draggingSession(
        _ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation
    ) {
        onDragEnd?(operation)
    }
}

/// One screenshot. The picture is the whole card.
final class ShotCardView: DragHandleView, PoseRendering {
    let item: ShotItem

    private let plate = CALayer()
    private let shade = CALayer()
    private let picture = CALayer()
    private let playBadge = NSImageView()

    init(item: ShotItem) {
        self.item = item
        super.init(frame: .zero)
        wantsLayer = true

        shade.shadowColor = .black
        shade.shadowRadius = 8
        shade.shadowOffset = CGSize(width: 0, height: -2)

        picture.contents = item.thumbnail
        picture.contentsGravity = .resizeAspectFill
        picture.minificationFilter = .trilinear
        picture.cornerRadius = Metrics.cardRadius
        picture.cornerCurve = .continuous
        picture.masksToBounds = true
        picture.borderWidth = 0.5
        picture.allowsEdgeAntialiasing = true

        plate.addSublayer(shade)
        plate.addSublayer(picture)
        layer?.addSublayer(plate)

        if item.isVideo {
            playBadge.image = NSImage(systemSymbolName: "play.circle.fill", accessibilityDescription: nil)
            playBadge.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 28, weight: .regular)
                .applying(.init(paletteColors: [.white, .black.withAlphaComponent(0.45)]))
            addSubview(playBadge)
        }
        resolveColors()

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(item.name)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The badge is part of the picture, not a target of its own.
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func accessibilityPerformPress() -> Bool {
        onClick?()
        return true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        resolveColors()
    }

    private func resolveColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            picture.borderColor = NSColor.separatorColor.cgColor
        }
    }

    func render(tilt: CGFloat, lift: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        plate.transform = CATransform3DIdentity
        plate.frame = bounds
        picture.frame = plate.bounds
        shade.frame = plate.bounds
        shade.shadowPath = NSBezierPath(
            roundedRect: plate.bounds, xRadius: Metrics.cardRadius, yRadius: Metrics.cardRadius
        ).cgPath
        shade.shadowOpacity = Float(0.2 * min(1, max(0, lift)))
        plate.transform = CATransform3DMakeRotation(tilt, 0, 0, 1)
        CATransaction.commit()

        let badge = playBadge.intrinsicContentSize
        playBadge.frame = CGRect(
            x: bounds.midX - badge.width / 2, y: bounds.midY - badge.height / 2,
            width: badge.width, height: badge.height
        )
    }
}
