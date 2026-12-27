import AppKit

/// Floats over everything without ever taking focus. Clear pixels let clicks through.
final class StackPanel: NSPanel {
    let canvas = CanvasView()
    let paper = PaperCrumpleView()

    init() {
        super.init(
            contentRect: CGRect(x: 0, y: 0, width: 300, height: 220),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        isFloatingPanel = true
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        allowsToolTipsWhenApplicationIsInactive = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let root = NSView(frame: CGRect(origin: .zero, size: frame.size))
        root.wantsLayer = true
        contentView = root
        canvas.frame = CGRect(
            x: root.bounds.width - CanvasView.extent, y: 0,
            width: CanvasView.extent, height: CanvasView.extent
        )
        canvas.setBoundsOrigin(CGPoint(x: -CanvasView.extent, y: 0))
        canvas.autoresizingMask = [.minXMargin, .maxYMargin]
        root.addSubview(canvas)

        paper.frame = root.bounds
        paper.autoresizingMask = [.width, .height]
        root.addSubview(paper)
    }

    /// The canvas extends away from its corner of the screen, across and up or down.
    /// It stays pinned to that corner, so resizing the window never moves the content.
    var corner = Corner.bottomRight {
        didSet {
            guard corner != oldValue else { return }
            canvas.setBoundsOrigin(CGPoint(
                x: corner.isLeft ? 0 : -CanvasView.extent, y: corner.isTop ? -CanvasView.extent : 0
            ))
            canvas.autoresizingMask = [
                corner.isLeft ? .maxXMargin : .minXMargin, corner.isTop ? .minYMargin : .maxYMargin
            ]
            paper.isLeft = corner.isLeft
        }
    }

    /// `floor` is how far the window reaches below the canvas's origin. The canvas moves up by as much,
    /// so nothing on it changes place on screen.
    func place(_ frame: CGRect, floor: CGFloat) {
        if self.frame != frame { setFrame(frame, display: false) }
        let origin = CGPoint(
            x: corner.isLeft ? 0 : frame.width - CanvasView.extent, y: corner.isTop ? floor - CanvasView.extent : floor
        )
        if canvas.frame.origin != origin { canvas.setFrameOrigin(origin) }
    }

    /// Scrolls skip hit testing. Otherwise a swipe would stall once the stack slides out from under the pointer.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .scrollWheel {
            canvas.onScroll?(event)
        } else {
            super.sendEvent(event)
        }
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Holds the stack. Its origin is the corner of the usable screen the stack lives in, clear of the Dock and menu bar.
final class CanvasView: NSView {
    static let extent: CGFloat = 1200

    /// The view under the pointer, or nil when the pointer is outside everything, and where the pointer is.
    var onPointer: ((NSView?, CGPoint) -> Void)?
    var onScroll: ((NSEvent) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self
        ))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }

    /// Turns everything on the canvas as one object. Positive is counterclockwise.
    func turn(by angle: CGFloat, around pivot: CGPoint) {
        guard let layer else { return }
        // Layers turn around their anchor, so move the pivot there and back.
        let shift = CGPoint(
            x: pivot.x - (bounds.minX + layer.anchorPoint.x * bounds.width),
            y: pivot.y - (bounds.minY + layer.anchorPoint.y * bounds.height)
        )
        var transform = CATransform3DIdentity
        if angle != 0 {
            transform = CATransform3DMakeTranslation(shift.x, shift.y, 0)
            transform = CATransform3DRotate(transform, angle, 0, 0, 1)
            transform = CATransform3DTranslate(transform, -shift.x, -shift.y, 0)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = transform
        CATransaction.commit()
    }

    override func mouseEntered(with event: NSEvent) { refreshPointer() }
    override func mouseMoved(with event: NSEvent) { refreshPointer() }
    override func mouseExited(with event: NSEvent) { onPointer?(nil, pointerLocation) }

    /// Also called when views move under a still pointer.
    func refreshPointer() {
        guard let window, window.isVisible, let parent = superview else { return }
        let point = pointerLocation
        let isInside = window.frame.contains(NSEvent.mouseLocation)
        onPointer?(isInside ? hitTest(parent.convert(point, from: self)) : nil, point)
    }

    private var pointerLocation: CGPoint {
        guard let window else { return .zero }
        return convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
    }
}
