import AppKit

/// A bare symbol that behaves like a button: responds on press, commits on release.
final class IconButton: NSView {
    var onPress: (() -> Void)?
    var onHoverChange: ((Bool) -> Void)?
    var onConfirmChange: ((Bool) -> Void)?
    var onPressVisual: ((Bool) -> Void)?
    /// Set when a parent handles the pointer and this is only the picture.
    var forwardsPointer = false
    var isHovered = false {
        didSet {
            if isHovered != oldValue {
                refresh()
                onHoverChange?(isHovered)
            }
        }
    }

    /// A plain `withAlphaComponent` would freeze the color to one appearance.
    private static let restTint = NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return NSColor(white: isDark ? 1 : 0, alpha: 0.7)
    }

    private let symbol = NSImageView()
    private let symbolName: String
    private let hoverTint: NSColor
    private var isPressed = false
    private var confirmation: Task<Void, Never>?

    init(symbol name: String, label: String, pointSize: CGFloat = 12, hoverTint: NSColor = .labelColor) {
        symbolName = name
        self.hoverTint = hoverTint
        super.init(frame: .zero)
        wantsLayer = true
        symbol.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        symbol.symbolConfiguration = .init(pointSize: pointSize, weight: .medium)
        symbol.imageScaling = .scaleNone
        symbol.autoresizingMask = [.width, .height]
        addSubview(symbol)
        toolTip = label
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(label)
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func refresh() {
        guard confirmation == nil else { return }
        symbol.contentTintColor = isHovered ? hoverTint : Self.restTint
    }

    /// Swaps in a green checkmark for a moment.
    func confirm() {
        confirmation?.cancel()
        setSymbol("checkmark")
        symbol.contentTintColor = .systemGreen
        onConfirmChange?(true)
        confirmation = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.endConfirmation()
        }
    }

    func endConfirmation() {
        guard confirmation != nil else { return }
        confirmation?.cancel()
        confirmation = nil
        setSymbol(symbolName)
        refresh()
        onConfirmChange?(false)
    }

    private func setSymbol(_ name: String) {
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return }
        symbol.setSymbolImage(image, contentTransition: .replace)
    }

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        forwardsPointer || super.hitTest(point) == nil ? nil : self
    }

    override func mouseDown(with event: NSEvent) {
        setPressed(true)
    }

    override func mouseDragged(with event: NSEvent) {
        setPressed(contains(event))
    }

    override func mouseUp(with event: NSEvent) {
        setPressed(false)
        if contains(event) { onPress?() }
    }

    override func accessibilityPerformPress() -> Bool {
        onPress?()
        return true
    }

    private func contains(_ event: NSEvent) -> Bool {
        bounds.insetBy(dx: -4, dy: -4).contains(convert(event.locationInWindow, from: nil))
    }

    private func setPressed(_ pressed: Bool) {
        guard pressed != isPressed else { return }
        isPressed = pressed
        symbol.alphaValue = pressed ? 0.72 : 1
        if let onPressVisual {
            onPressVisual(pressed)
            return
        }

        // Scales around the middle, whatever anchor AppKit gave the layer.
        guard let layer else { return }
        let scale: CGFloat = pressed ? 0.96 : 1
        let shift = CGPoint(
            x: (0.5 - layer.anchorPoint.x) * bounds.width, y: (0.5 - layer.anchorPoint.y) * bounds.height
        )
        var transform = CATransform3DMakeTranslation(shift.x, shift.y, 0)
        transform = CATransform3DScale(transform, scale, scale, 1)
        transform = CATransform3DTranslate(transform, -shift.x, -shift.y, 0)

        let spring = CASpringAnimation(perceptualDuration: 0.16, bounce: 0)
        spring.keyPath = "transform"
        spring.fromValue = layer.presentation()?.transform ?? layer.transform
        layer.transform = transform
        layer.add(spring, forKey: "press")
    }
}

/// A view whose scale is rendered on the GPU so symbols inside never jitter on pixel boundaries.
protocol ScaleRendering: NSView {
    func renderScale(_ scale: CGFloat)
}

/// A capsule of glass behind one piece of content.
final class GlassChip: NSView, ScaleRendering {
    let content: NSView
    var ignoresPointer = false
    private let glass = NSGlassEffectView()
    private var currentScale: CGFloat = 1

    init(_ content: NSView) {
        self.content = content
        super.init(frame: .zero)
        wantsLayer = true
        glass.wantsLayer = true
        glass.contentView = content
        addSubview(glass)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glass.layer?.transform = CATransform3DIdentity
        glass.frame = bounds
        glass.cornerRadius = bounds.height / 2
        content.frame = CGRect(origin: .zero, size: bounds.size)
        applyScale()
        CATransaction.commit()
    }

    func renderScale(_ scale: CGFloat) {
        guard abs(scale - currentScale) > 0.0001 else { return }
        currentScale = scale
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        applyScale()
        CATransaction.commit()
    }

    private func applyScale() {
        guard let layer = glass.layer else { return }
        if abs(currentScale - 1) < 0.0005 {
            layer.transform = CATransform3DIdentity
            return
        }
        let shift = CGPoint(
            x: (0.5 - layer.anchorPoint.x) * bounds.width,
            y: (0.5 - layer.anchorPoint.y) * bounds.height
        )
        var transform = CATransform3DMakeTranslation(shift.x, shift.y, 0)
        transform = CATransform3DScale(transform, currentScale, currentScale, 1)
        transform = CATransform3DTranslate(transform, -shift.x, -shift.y, 0)
        layer.transform = transform
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        ignoresPointer ? nil : super.hitTest(point)
    }
}

final class CountLabel: NSView {
    private let label = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        label.alignment = .center
        addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var count = 0 { didSet { label.stringValue = "\(count)" } }

    override func layout() {
        super.layout()
        let height = label.intrinsicContentSize.height
        label.frame = CGRect(x: 0, y: (bounds.height - height) / 2, width: bounds.width, height: height)
    }
}

/// Copy, show in Finder and trash as individual Liquid Glass buttons above the shot.
final class ActionBar: NSView, ScaleRendering {
    private static let buttonSize: CGFloat = 32
    private static let spacing: CGFloat = 6
    static let size = CGSize(width: buttonSize * 3 + spacing * 2, height: buttonSize)

    private static var finderSymbolName: String {
        NSImage(systemSymbolName: "finder", accessibilityDescription: nil) != nil ? "finder" : "folder"
    }

    let copyButton = IconButton(symbol: "doc.on.doc", label: "Copy", pointSize: 13.5)
    let finderButton = IconButton(symbol: ActionBar.finderSymbolName, label: "Show in Finder", pointSize: 13.5)
    let trashButton = IconButton(symbol: "trash", label: "Move to Trash", pointSize: 13.5, hoverTint: .systemRed)

    private let container = NSGlassEffectContainerView()
    private let row = NSView()
    private var orbs: [NSGlassEffectView] = []
    private var currentScale: CGFloat = 1

    init() {
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        wantsLayer = true
        container.wantsLayer = true
        container.spacing = Self.spacing + 2
        container.contentView = row
        addSubview(container)

        let buttons = [copyButton, finderButton, trashButton]
        orbs = buttons.map { button in
            let glass = NSGlassEffectView()
            glass.wantsLayer = true
            glass.style = .regular
            glass.cornerRadius = Self.buttonSize / 2
            glass.contentView = button
            row.addSubview(glass)

            button.onPressVisual = { [weak glass] pressed in
                guard let layer = glass?.layer, let bounds = glass?.bounds else { return }
                let scale: CGFloat = pressed ? 0.88 : 1
                let shift = CGPoint(
                    x: (0.5 - layer.anchorPoint.x) * bounds.width,
                    y: (0.5 - layer.anchorPoint.y) * bounds.height
                )
                var transform = CATransform3DMakeTranslation(shift.x, shift.y, 0)
                transform = CATransform3DScale(transform, scale, scale, 1)
                transform = CATransform3DTranslate(transform, -shift.x, -shift.y, 0)
                let spring = CASpringAnimation(perceptualDuration: pressed ? 0.12 : 0.22, bounce: pressed ? 0 : 0.2)
                spring.keyPath = "transform"
                spring.fromValue = layer.presentation()?.transform ?? layer.transform
                layer.transform = transform
                layer.add(spring, forKey: "press")
            }
            return glass
        }

        copyButton.onConfirmChange = { [weak self] confirmed in
            self?.orbs.first?.tintColor = confirmed ? NSColor.systemGreen.withAlphaComponent(0.22) : nil
        }
        trashButton.onHoverChange = { [weak self] hovered in
            self?.orbs.last?.tintColor = hovered ? NSColor.systemRed.withAlphaComponent(0.22) : nil
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        container.layer?.transform = CATransform3DIdentity
        container.frame = bounds
        row.frame = CGRect(origin: .zero, size: bounds.size)
        for (index, orb) in orbs.enumerated() {
            let x = CGFloat(index) * (Self.buttonSize + Self.spacing)
            orb.frame = CGRect(x: x, y: 0, width: Self.buttonSize, height: Self.buttonSize)
            orb.cornerRadius = Self.buttonSize / 2
            orb.contentView?.frame = CGRect(origin: .zero, size: orb.bounds.size)
        }
        applyScale()
        CATransaction.commit()
    }

    func renderScale(_ scale: CGFloat) {
        guard abs(scale - currentScale) > 0.0001 else { return }
        currentScale = scale
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        applyScale()
        CATransaction.commit()
    }

    private func applyScale() {
        guard let layer = container.layer else { return }
        if abs(currentScale - 1) < 0.0005 {
            layer.transform = CATransform3DIdentity
            return
        }
        let shift = CGPoint(
            x: (0.5 - layer.anchorPoint.x) * bounds.width,
            y: (0.5 - layer.anchorPoint.y) * bounds.height
        )
        var transform = CATransform3DMakeTranslation(shift.x, shift.y, 0)
        transform = CATransform3DScale(transform, currentScale, currentScale, 1)
        transform = CATransform3DTranslate(transform, -shift.x, -shift.y, 0)
        layer.transform = transform
    }
}
