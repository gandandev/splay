import AppKit

/// Moving the stack sideways by hand, with the mouse or with two fingers.
enum SlideUpdate {
    case moved(CGFloat)
    case ended(translation: CGFloat, velocity: CGFloat)

    /// The same movement counted in `direction`: 1 is right, -1 is left.
    func toward(_ direction: CGFloat) -> SlideUpdate {
        switch self {
        case .moved(let x): .moved(x * direction)
        case .ended(let x, let velocity): .ended(translation: x * direction, velocity: velocity * direction)
        }
    }
}

/// How the stack answers the hand. Shared by the mouse and the trackpad. Positive is out, off the near side of the screen.
enum SlidePhysics {
    /// Letting go counts as a dismissal once the stack would coast this far.
    static let threshold: CGFloat = 68
    private static let coast: CGFloat = 0.14
    private static let give: CGFloat = 44

    static func dismisses(from position: CGFloat, velocity: CGFloat) -> Bool {
        // Pulling back in as you let go always means staying.
        velocity > -50 && position + velocity * coast >= threshold
    }

    /// Follows the hand on the way out. On the way in it starts out just as directly,
    /// then gives less and less, so there is no edge to feel at zero.
    static func resisted(_ x: CGFloat) -> CGFloat {
        x < 0 ? give * x / (give - x) : x
    }

    /// The hand position that `resisted` would turn into `value`.
    static func unresisted(_ value: CGFloat) -> CGFloat {
        guard value < 0 else { return value }
        let value = max(value, -give * 0.95)
        return give * value / (give + value)
    }

    /// How fast the stack itself is moving when the hand moves at `velocity`.
    static func resistedVelocity(_ velocity: CGFloat, at x: CGFloat) -> CGFloat {
        guard x < 0 else { return velocity }
        let slope = give / (give - x)
        return velocity * slope * slope
    }
}

/// Speed over the last moments of a gesture. Pausing before letting go brings it to zero.
struct VelocityTracker {
    private var samples: [(time: TimeInterval, x: CGFloat)] = []

    mutating func add(_ x: CGFloat, at time: TimeInterval) {
        samples.append((time, x))
        samples.removeAll { time - $0.time > 0.08 }
    }

    var velocity: CGFloat {
        guard let first = samples.first, let last = samples.last, last.time > first.time else { return 0 }
        return (last.x - first.x) / (last.time - first.time)
    }
}

/// Turns a two-finger trackpad scroll into a sideways slide that follows the fingers.
struct SwipeTracker {
    private var travel = CGPoint.zero
    private var isTracking = false
    private var isSwiping = false
    private var speed = VelocityTracker()

    mutating func handle(_ event: NSEvent) -> SlideUpdate? {
        // Momentum arrives after the fingers lift. The spring takes over from there.
        guard event.momentumPhase.isEmpty else { return nil }

        if event.phase.contains(.began) {
            self = SwipeTracker()
            isTracking = true
        }
        guard isTracking else { return nil }

        let direction: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
        travel.x += event.scrollingDeltaX * direction
        travel.y += event.scrollingDeltaY * direction
        speed.add(travel.x, at: event.timestamp)

        // Nothing here scrolls vertically, so a sloppy diagonal still counts.
        if !isSwiping, abs(travel.x) > 3, abs(travel.x) > abs(travel.y) * 0.6 {
            isSwiping = true
        }

        if !event.phase.isDisjoint(with: [.ended, .cancelled]) {
            let wasSwiping = isSwiping
            isTracking = false
            isSwiping = false
            guard wasSwiping else { return nil }
            let cancelled = event.phase.contains(.cancelled)
            return .ended(translation: cancelled ? 0 : travel.x, velocity: cancelled ? 0 : speed.velocity)
        }
        return isSwiping ? .moved(travel.x) : nil
    }
}
