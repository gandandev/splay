import AppKit

/// The front few shots in miniature. Picking it up takes the whole shelf along.
final class PileView: NSView {
    private static let box = CGSize(width: 26, height: 18)
    private static let shortestSide: CGFloat = 12
    /// Front to back, in degrees. The pile opens up a little under the pointer.
    private static let restTilt: [CGFloat] = [0, 13, -11]
    private static let openTilt: [CGFloat] = [0, 21, -19]
    private static let openScale: CGFloat = 1.12

    private let sheets: [(plate: CALayer, picture: CALayer)] = restTilt.map { _ in (CALayer(), CALayer()) }
    private var isOpen = false

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        for (plate, picture) in sheets.reversed() {
            plate.shadowColor = .black
            plate.shadowOpacity = 0.3
            plate.shadowRadius = 1.5
            plate.shadowOffset = CGSize(width: 0, height: -0.5)
            picture.contentsGravity = .resizeAspectFill
            picture.minificationFilter = .trilinear
            picture.cornerRadius = 3
            picture.cornerCurve = .continuous
            picture.masksToBounds = true
            picture.borderWidth = 0.5
            picture.allowsEdgeAntialiasing = true
            plate.addSublayer(picture)
            layer?.addSublayer(plate)
        }
        resolveColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Newest first. Sheets under the front one take its size, like the pile in the corner.
    func show(_ items: [ShotItem]) {
        guard let front = items.first else { return }
        let pixels = front.pixelSize
        let scale = min(Self.box.width / pixels.width, Self.box.height / pixels.height)
        let bounds = CGRect(
            x: 0, y: 0,
            width: max(Self.shortestSide, pixels.width * scale), height: max(Self.shortestSide, pixels.height * scale)
        )
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, sheet) in sheets.enumerated() {
            sheet.plate.isHidden = index >= items.count
            sheet.plate.bounds = bounds
            sheet.plate.shadowPath = CGPath(roundedRect: bounds, cornerWidth: 3, cornerHeight: 3, transform: nil)
            sheet.plate.transform = transform(of: index)
            sheet.picture.frame = bounds
            sheet.picture.contents = index < items.count ? items[index].thumbnail : nil
        }
        CATransaction.commit()
    }

    func setOpen(_ open: Bool) {
        guard open != isOpen else { return }
        isOpen = open
        for (index, sheet) in sheets.enumerated() {
            let from = sheet.plate.presentation()?.transform ?? sheet.plate.transform
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            sheet.plate.transform = transform(of: index)
            CATransaction.commit()
            guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { continue }
            let spring = CASpringAnimation(perceptualDuration: 0.28, bounce: open ? 0.25 : 0)
            spring.keyPath = "transform"
            spring.fromValue = from
            sheet.plate.add(spring, forKey: "open")
        }
    }

    private func transform(of index: Int) -> CATransform3D {
        let tilt = (isOpen ? Self.openTilt : Self.restTilt)[index] * .pi / 180
        let scale = isOpen ? Self.openScale : 1
        return CATransform3DScale(CATransform3DMakeRotation(tilt, 0, 0, 1), scale, scale, 1)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for sheet in sheets { sheet.plate.position = CGPoint(x: bounds.midX, y: bounds.midY) }
        CATransaction.commit()
    }

    /// The handle around it takes the pointer.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        resolveColors()
    }

    private func resolveColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            for sheet in sheets { sheet.picture.borderColor = NSColor.separatorColor.cgColor }
        }
    }
}
