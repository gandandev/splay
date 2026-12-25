import AppKit

/// A damped spring solved in closed form, so it is stable at any frame rate and
/// keeps its velocity when the target changes mid-flight.
struct Spring {
    var value: CGFloat
    var target: CGFloat
    var velocity: CGFloat = 0
    var response: CGFloat = Spring.standardResponse
    var damping: CGFloat = 1
    let precision: CGFloat

    static let standardResponse: CGFloat = 0.36

    init(_ value: CGFloat, precision: CGFloat) {
        self.value = value
        self.target = value
        self.precision = precision
    }

    var isSettled: Bool { value == target && velocity == 0 }

    mutating func snap(to newValue: CGFloat) {
        value = newValue
        target = newValue
        velocity = 0
    }

    mutating func aim(at newTarget: CGFloat, response: CGFloat = Spring.standardResponse, damping: CGFloat = 1) {
        target = newTarget
        self.response = response
        self.damping = damping
    }

    mutating func step(_ dt: CGFloat) {
        guard !isSettled, dt > 0 else { return }
        let omega = 2 * CGFloat.pi / response
        let x = value - target

        if damping >= 1 {
            let c = velocity + omega * x
            let decay = exp(-omega * dt)
            value = target + (x + c * dt) * decay
            velocity = (c - omega * (x + c * dt)) * decay
        } else {
            let damped = omega * sqrt(1 - damping * damping)
            let b = (velocity + damping * omega * x) / damped
            let decay = exp(-damping * omega * dt)
            let (s, c) = (sin(damped * dt), cos(damped * dt))
            let offset = decay * (x * c + b * s)
            value = target + offset
            velocity = decay * damped * (b * c - x * s) - damping * omega * offset
        }

        if abs(value - target) < precision, abs(velocity) < precision * 20 {
            snap(to: target)
        }
    }
}

/// Where a view sits on the canvas. Everything the stack animates is one of these.
struct Pose: Equatable {
    var center: CGPoint
    var size: CGSize
    var scale: CGFloat = 1
    var tilt: CGFloat = 0
    var alpha: CGFloat = 1
    var lift: CGFloat = 0

    init(
        center: CGPoint, size: CGSize, scale: CGFloat = 1,
        tilt: CGFloat = 0, alpha: CGFloat = 1, lift: CGFloat = 0
    ) {
        self.center = center
        self.size = size
        self.scale = scale
        self.tilt = tilt
        self.alpha = alpha
        self.lift = lift
    }

    init(_ rect: CGRect, alpha: CGFloat = 1) {
        self.init(center: CGPoint(x: rect.midX, y: rect.midY), size: rect.size, alpha: alpha)
    }

    func with(_ change: (inout Pose) -> Void) -> Pose {
        var copy = self
        change(&copy)
        return copy
    }
}

/// Moves everything at once: the pop as the stack appears and the slide as it leaves.
struct Stage {
    var offset = CGPoint.zero
    var scale: CGFloat = 1
    /// Stays put while the stage scales.
    var anchor = CGPoint.zero
    var alpha: CGFloat = 1
}

/// Views that draw tilt and lift themselves. Plain views only use frame and alpha.
protocol PoseRendering: NSView {
    func render(tilt: CGFloat, lift: CGFloat)
}

/// A view driven by springs. Position, size and opacity each move independently.
final class Body {
    let view: NSView
    private var x, y, width, height, scale, tilt, alpha, lift: Spring
    private var press = Spring(1, precision: 0.0005)
    private var pressAnchor: CGPoint?

    init(_ view: NSView, at pose: Pose) {
        self.view = view
        x = Spring(pose.center.x, precision: 0.05)
        y = Spring(pose.center.y, precision: 0.05)
        width = Spring(pose.size.width, precision: 0.05)
        height = Spring(pose.size.height, precision: 0.05)
        scale = Spring(pose.scale, precision: 0.0005)
        tilt = Spring(pose.tilt, precision: 0.0005)
        alpha = Spring(pose.alpha, precision: 0.005)
        lift = Spring(pose.lift, precision: 0.005)
    }

    var pose: Pose {
        Pose(
            center: CGPoint(x: x.value, y: y.value),
            size: CGSize(width: width.value, height: height.value),
            scale: scale.value, tilt: tilt.value, alpha: alpha.value, lift: lift.value
        )
    }

    var isSettled: Bool {
        x.isSettled && y.isSettled && width.isSettled && height.isSettled && scale.isSettled
            && tilt.isSettled && alpha.isSettled && lift.isSettled && press.isSettled
    }

    func snap(to pose: Pose) {
        x.snap(to: pose.center.x)
        y.snap(to: pose.center.y)
        width.snap(to: pose.size.width)
        height.snap(to: pose.size.height)
        scale.snap(to: pose.scale)
        tilt.snap(to: pose.tilt)
        alpha.snap(to: pose.alpha)
        lift.snap(to: pose.lift)
    }

    /// With Reduce Motion on, geometry jumps and only opacity animates.
    func aim(
        at pose: Pose,
        response: CGFloat = Spring.standardResponse,
        damping: CGFloat = 1,
        fadeResponse: CGFloat = 0.24
    ) {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let current = alpha
            snap(to: pose)
            alpha = current
        } else {
            x.aim(at: pose.center.x, response: response, damping: damping)
            y.aim(at: pose.center.y, response: response, damping: damping)
            width.aim(at: pose.size.width, response: response)
            height.aim(at: pose.size.height, response: response)
            scale.aim(at: pose.scale, response: response, damping: damping)
            tilt.aim(at: pose.tilt, response: response, damping: damping)
            lift.aim(at: pose.lift, response: response)
        }
        fade(to: pose.alpha, response: fadeResponse)
    }

    func fade(to value: CGFloat, response: CGFloat = 0.24) {
        alpha.aim(at: value, response: response)
    }

    /// `anchor` lets several views shrink together as one object.
    func setPressed(_ pressed: Bool, anchor: CGPoint? = nil) {
        if pressed { pressAnchor = anchor }
        press.aim(at: pressed ? 0.97 : 1, response: pressed ? 0.16 : 0.3)
    }

    func step(_ dt: CGFloat) {
        x.step(dt)
        y.step(dt)
        width.step(dt)
        height.step(dt)
        scale.step(dt)
        tilt.step(dt)
        alpha.step(dt)
        lift.step(dt)
        press.step(dt)
    }

    func render(on stage: Stage) {
        var center = CGPoint(x: x.value, y: y.value)
        if let anchor = pressAnchor {
            center.x = anchor.x + (center.x - anchor.x) * press.value
            center.y = anchor.y + (center.y - anchor.y) * press.value
        }
        center.x = stage.anchor.x + (center.x - stage.anchor.x) * stage.scale + stage.offset.x
        center.y = stage.anchor.y + (center.y - stage.anchor.y) * stage.scale + stage.offset.y
        // Controls keep their size when the deck is pressed; only cards shrink.
        let factor = scale.value * stage.scale * (view is PoseRendering ? press.value : 1)
        let scaled = view as? ScaleRendering
        let frameScale: CGFloat = scaled == nil ? factor : 1
        let size = CGSize(width: max(0, width.value * frameScale), height: max(0, height.value * frameScale))
        var frame = CGRect(
            x: center.x - size.width / 2, y: center.y - size.height / 2,
            width: size.width, height: size.height
        )
        if isSettled { frame = view.superview?.backingAlignedRect(frame, options: .alignAllEdgesNearest) ?? frame }

        view.frame = frame
        scaled?.renderScale(factor)
        let opacity = min(1, max(0, alpha.value * stage.alpha))
        view.alphaValue = opacity
        view.isHidden = opacity < 0.01
        (view as? PoseRendering)?.render(tilt: tilt.value, lift: lift.value)
    }
}

/// Runs a closure once per display frame until told to stop.
final class FrameLoop: NSObject {
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private let onFrame: (CGFloat) -> Void

    init(onFrame: @escaping (CGFloat) -> Void) {
        self.onFrame = onFrame
    }

    func start(in view: NSView) {
        guard link == nil else { return }
        last = 0
        let link = view.displayLink(target: self, selector: #selector(frame(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    /// The link retains this object, so it must be invalidated to let go.
    func stop() {
        link?.invalidate()
        link = nil
    }

    @objc private func frame(_ link: CADisplayLink) {
        let dt = last == 0 ? link.duration : link.targetTimestamp - last
        last = link.targetTimestamp
        onFrame(min(CGFloat(dt), 1.0 / 20))
    }
}
