import AppKit

enum Metrics {
    /// Every shot is scaled to fit this box, so its own shape survives.
    static let shot = CGSize(width: 192, height: 128)
    static let shortestSide: CGFloat = 72
    static let cardRadius: CGFloat = 12
    static let edge: CGFloat = 20
    static let gap: CGFloat = 12
    static let trayPadding: CGFloat = 12
    static let trayRadius = cardRadius + trayPadding
    static let control: CGFloat = 24
    /// Wider than a button, for the pile inside.
    static let gripWidth: CGFloat = 32
    static let inset: CGFloat = 8
    /// Room around the content for shadows, the drop-in and the rubber band.
    static let bleed: CGFloat = 48
    static let capacity = 12
    /// Between a shot and its action buttons. The front shot also has the outline around it.
    static let actionsGap: CGFloat = 10
    /// On the shelf this lines the top row's buttons up with the grip and the collapse arrow.
    static let shelfActionsGap: CGFloat = 6
}

/// Pure geometry: where everything goes for a given set of shots. Index 0 is the newest.
/// The origin is the corner of the screen the stack lives in, so x is negative on the right and y at the top.
struct StackLayout {
    var cards: [Pose] = []
    var tray: Pose
    var count: Pose
    var grip: Pose
    var settings: Pose
    var collapse: Pose
    /// Everything visible, without bleed.
    var bounds: CGRect
    private var corner = Corner.bottomRight

    init(sizes: [CGSize], expanded: Bool, corner: Corner) {
        self = expanded ? Self.shelf(sizes, corner: corner) : Self.deck(sizes)
        self.corner = corner
        if corner.isLeft {
            // The newest shot stays next to the corner. The top row keeps its order.
            for index in cards.indices { cards[index].center.x = 2 * bounds.midX - cards[index].center.x }
        }
        shift(
            x: corner.isLeft ? Metrics.edge - bounds.minX : 0,
            y: corner.isTop ? -Metrics.edge - bounds.maxY : 0
        )
    }

    private mutating func shift(x: CGFloat, y: CGFloat) {
        func moved(_ pose: Pose) -> Pose {
            pose.with { $0.center = CGPoint(x: $0.center.x + x, y: $0.center.y + y) }
        }
        cards = cards.map(moved)
        tray = moved(tray)
        count = moved(count)
        grip = moved(grip)
        settings = moved(settings)
        collapse = moved(collapse)
        bounds = bounds.offsetBy(dx: x, dy: y)
    }

    /// Under the menu bar there is no room above a pile, so its buttons go below it.
    /// The shelf has its top row for them.
    func actionsAreBelow(expanded: Bool) -> Bool {
        corner.isTop && !expanded
    }

    private init(tray: Pose, count: Pose, grip: Pose, settings: Pose, collapse: Pose, bounds: CGRect) {
        self.tray = tray
        self.count = count
        self.grip = grip
        self.settings = settings
        self.collapse = collapse
        self.bounds = bounds
    }

    /// The action buttons, centered above a shot, or below it.
    func actions(over card: Pose, expanded: Bool) -> CGRect {
        let gap = expanded ? Metrics.shelfActionsGap : Metrics.actionsGap
        let half = card.size.height / 2
        var frame = CGRect(
            x: card.center.x - ActionBar.size.width / 2,
            y: actionsAreBelow(expanded: expanded)
                ? card.center.y - half - gap - ActionBar.size.height : card.center.y + half + gap,
            width: ActionBar.size.width, height: ActionBar.size.height
        )
        // In the shelf's top row they make room for the settings button.
        let control = Metrics.control / 2
        if expanded, frame.maxY > settings.center.y - control, frame.minX < settings.center.x {
            frame.origin.x = min(frame.minX, settings.center.x - control - 2 - frame.width)
        }
        return frame
    }

    /// Where the pointer can travel between a shot and its buttons without losing them:
    /// the whole gap, plus a little slack around the buttons.
    func actionsBridge(over card: Pose, expanded: Bool) -> CGRect {
        let buttons = actions(over: card, expanded: expanded).insetBy(dx: -6, dy: -6)
        let left = min(buttons.minX, card.center.x - card.size.width / 2)
        let right = max(buttons.maxX, card.center.x + card.size.width / 2)
        if actionsAreBelow(expanded: expanded) {
            let bottom = card.center.y - card.size.height / 2
            return CGRect(x: left, y: buttons.minY, width: right - left, height: bottom - buttons.minY + 4)
        }
        let top = card.center.y + card.size.height / 2
        return CGRect(x: left, y: top - 4, width: right - left, height: buttons.maxY - top + 4)
    }

    static func fit(_ size: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return Metrics.shot }
        let scale = min(Metrics.shot.width / size.width, Metrics.shot.height / size.height)
        return CGSize(
            width: max(Metrics.shortestSide, (size.width * scale).rounded()),
            height: max(Metrics.shortestSide, (size.height * scale).rounded())
        )
    }

    private static func control(x: CGFloat, y: CGFloat, alpha: CGFloat) -> Pose {
        Pose(CGRect(x: x, y: y, width: Metrics.control, height: Metrics.control), alpha: alpha)
    }

    private static func grip(x: CGFloat, y: CGFloat, alpha: CGFloat) -> Pose {
        Pose(CGRect(x: x, y: y, width: Metrics.gripWidth, height: Metrics.control), alpha: alpha)
    }

    private static func deck(_ sizes: [CGSize]) -> StackLayout {
        let size = fit(sizes.first ?? Metrics.shot)
        let front = CGRect(
            x: -Metrics.edge - size.width, y: Metrics.edge, width: size.width, height: size.height
        )
        let top = front.maxY - Metrics.inset - Metrics.control
        let left = front.minX + Metrics.inset
        let right = front.maxX - Metrics.inset - Metrics.control

        var layout = StackLayout(
            tray: Pose(front, alpha: 0),
            count: control(x: left, y: top, alpha: sizes.count > 1 ? 1 : 0),
            grip: grip(x: left, y: top, alpha: 0),
            settings: control(x: right, y: top, alpha: 0),
            collapse: control(x: right, y: top, alpha: 0),
            bounds: front
        )
        // Shots under the front one take its size, so the pile reads as one object.
        // The angle follows the size, so corners always stick out by the same few points.
        let reach = max(size.width, size.height) / 2
        layout.cards = sizes.indices.map { depth in
            Pose(front).with {
                switch depth {
                case 0:
                    $0.lift = 1
                case 1:
                    $0.tilt = 8 / reach
                    $0.lift = 0.5
                default:
                    $0.tilt = -7 / reach
                    $0.lift = depth == 2 ? 0.5 : 0
                    $0.alpha = depth == 2 ? 1 : 0
                }
            }
        }
        return layout
    }

    /// Reads like a photo library: oldest at the top left, newest at the bottom right,
    /// which is also where the deck sits. At the top of the screen the rows go the other way,
    /// so the newest is at the top right.
    private static func shelf(_ sizes: [CGSize], corner: Corner) -> StackLayout {
        let columns = sizes.count <= 3 ? 1 : sizes.count <= 8 ? 2 : 3
        let (gap, pad) = (Metrics.gap, Metrics.trayPadding)
        let shots = sizes.map(fit)
        // Each row is as tall as its tallest shot.
        let rows = stride(from: 0, to: shots.count, by: columns).map { start in
            shots[start..<min(start + columns, shots.count)].map(\.height).max() ?? 0
        }
        let grid = CGSize(
            width: CGFloat(columns) * (Metrics.shot.width + gap) - gap,
            height: rows.reduce(-gap) { $0 + $1 + gap }
        )
        let tray = CGRect(
            x: -Metrics.edge - grid.width - pad * 2, y: Metrics.edge,
            width: grid.width + pad * 2, height: grid.height + pad * 2 + Metrics.control + Metrics.inset
        )
        let top = tray.maxY - pad - Metrics.control
        let right = tray.maxX - pad - Metrics.control

        var layout = StackLayout(
            tray: Pose(tray),
            count: control(x: tray.minX + pad, y: top, alpha: 0),
            grip: grip(x: tray.minX + pad, y: top, alpha: 1),
            settings: control(x: right - Metrics.control, y: top, alpha: 1),
            collapse: control(x: right, y: top, alpha: 1),
            bounds: tray
        )
        layout.cards = shots.enumerated().map { index, size in
            let column = CGFloat(index % columns), row = index / columns
            let beneath = corner.isTop ? rows[(row + 1)...] : rows[..<row]
            let below = beneath.reduce(0) { $0 + $1 + gap }
            return Pose(
                center: CGPoint(
                    x: tray.maxX - pad - Metrics.shot.width / 2 - column * (Metrics.shot.width + gap),
                    y: tray.minY + pad + below + rows[row] / 2
                ),
                size: size
            )
        }
        return layout
    }
}
