import AppKit

/// The countdown, drawn as the outline of the front shot or of the open shelf.
/// Fills clockwise from the top center.
final class CountdownOutline: NSView {
    private static let lineWidth: CGFloat = 2.25
    /// A thin mat around a shot, in the shot's own tone. The line sits on it, so it
    /// shows up on any picture and any wallpaper. The shelf's glass does this job itself.
    private static let matWidth: CGFloat = 4.25
    /// Distance from the edge to the middle of the line: just outside a shot, just inside the shelf.
    private static let cardOutset: CGFloat = 1.5
    private static let trayOutset: CGFloat = -3.5
    private static let bleed: CGFloat = 8

    private let host = CALayer()
    private let mat = CAShapeLayer()
    private let track = CAShapeLayer()
    private let arc = CAShapeLayer()
    private var drawn: (size: CGSize, radius: CGFloat)?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        for shape in [mat, track, arc] {
            shape.fillColor = nil
            shape.lineWidth = Self.lineWidth
            shape.allowsEdgeAntialiasing = true
            host.addSublayer(shape)
        }
        mat.lineWidth = Self.matWidth
        arc.lineCap = .round
        arc.strokeEnd = 0
        layer?.addSublayer(host)
        resolveColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        resolveColors()
    }

    private func resolveColors() {
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let ink = NSColor(white: isDark ? 1 : 0, alpha: 1)
        mat.strokeColor = NSColor(white: isDark ? 0.12 : 1, alpha: 1).cgColor
        track.strokeColor = ink.withAlphaComponent(0.14).cgColor
        arc.strokeColor = ink.withAlphaComponent(0.85).cgColor
    }

    // MARK: - Geometry

    /// `spread` blends from the card (0) to the tray (1).
    func render(card: CGRect, tray: CGRect, spread: CGFloat, tilt: CGFloat, alpha: CGFloat) {
        func blend(_ from: CGFloat, _ to: CGFloat) -> CGFloat { from + (to - from) * spread }

        let outset = blend(Self.cardOutset, Self.trayOutset)
        let edge = CGRect(
            x: blend(card.minX, tray.minX), y: blend(card.minY, tray.minY),
            width: blend(card.width, tray.width), height: blend(card.height, tray.height)
        )
        frame = edge.insetBy(dx: -Self.bleed, dy: -Self.bleed)
        alphaValue = alpha

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        host.transform = CATransform3DIdentity
        host.frame = bounds
        host.transform = CATransform3DMakeRotation(tilt * (1 - spread), 0, 0, 1)
        mat.opacity = Float(min(1, max(0, 1 - spread)))

        let radius = blend(Metrics.cardRadius, Metrics.trayRadius) + outset
        if drawn?.size != edge.size || drawn?.radius != radius {
            drawn = (edge.size, radius)
            let inset = Self.bleed - outset
            let path = Self.path(in: bounds.insetBy(dx: inset, dy: inset), radius: radius)
            for shape in [mat, track, arc] {
                shape.frame = host.bounds
                shape.path = path
            }
        }
        CATransaction.commit()
    }

    /// A rounded rectangle with Apple's continuous corners, clockwise from the top center.
    private static func path(in rect: CGRect, radius: CGFloat) -> CGPath {
        let r = max(0, min(radius, min(rect.width, rect.height) / 2 / 1.52866498))
        let path = CGMutablePath()
        path.move(to: CGPoint(x: rect.midX, y: rect.maxY))

        // Each corner is the same three curves, given by the two directions along its edges.
        func corner(_ point: CGPoint, back: CGVector, ahead: CGVector) {
            func at(_ b: CGFloat, _ a: CGFloat) -> CGPoint {
                CGPoint(
                    x: point.x + (back.dx * b + ahead.dx * a) * r, y: point.y + (back.dy * b + ahead.dy * a) * r
                )
            }
            path.addLine(to: at(1.52866498, 0))
            path.addCurve(to: at(0.63149379, 0.07491139), control1: at(1.08849296, 0), control2: at(0.86840694, 0))
            path.addCurve(
                to: at(0.07491139, 0.63149379),
                control1: at(0.37282383, 0.16905956), control2: at(0.16905956, 0.37282383)
            )
            path.addCurve(to: at(0, 1.52866498), control1: at(0, 0.86840694), control2: at(0, 1.08849296))
        }
        let (left, right) = (CGVector(dx: -1, dy: 0), CGVector(dx: 1, dy: 0))
        let (up, down) = (CGVector(dx: 0, dy: 1), CGVector(dx: 0, dy: -1))
        corner(CGPoint(x: rect.maxX, y: rect.maxY), back: left, ahead: down)
        corner(CGPoint(x: rect.maxX, y: rect.minY), back: up, ahead: left)
        corner(CGPoint(x: rect.minX, y: rect.minY), back: right, ahead: up)
        corner(CGPoint(x: rect.minX, y: rect.maxY), back: down, ahead: right)
        path.closeSubpath()
        return path
    }

    // MARK: - Progress

    /// Fills smoothly from `progress` to 1 over `remaining` seconds with no rewind from previous state.
    func run(from progress: CGFloat, remaining: TimeInterval) {
        arc.removeAnimation(forKey: "fill")
        guard remaining > 0 else {
            setStrokeEnd(1)
            soften(false)
            return
        }
        let start = min(1, max(0, progress))
        setStrokeEnd(start)
        let animation = CABasicAnimation(keyPath: "strokeEnd")
        animation.fromValue = start
        animation.toValue = 1
        animation.duration = remaining
        animation.timingFunction = CAMediaTimingFunction(name: .linear)
        setStrokeEnd(1)
        arc.add(animation, forKey: "fill")
        soften(false)
    }

    func reset() {
        arc.removeAnimation(forKey: "fill")
        setStrokeEnd(0)
        soften(false)
    }

    func hold(at progress: CGFloat) {
        arc.removeAnimation(forKey: "fill")
        setStrokeEnd(progress)
        soften(true)
    }

    private func setStrokeEnd(_ value: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        arc.strokeEnd = value
        CATransaction.commit()
    }

    private func soften(_ paused: Bool) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.2)
        arc.opacity = paused ? 0.55 : 1
        CATransaction.commit()
    }
}
