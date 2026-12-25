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
/// The origin is the bottom right corner of the screen, so x is negative.
struct StackLayout {
    var cards: [Pose] = []
    var tray: Pose
    var count: Pose
    var grip: Pose
    var collapse: Pose
    /// Everything visible, without bleed.
    var bounds: CGRect

    init(sizes: [CGSize], expanded: Bool) {
        self = expanded ? Self.shelf(sizes) : Self.deck(sizes)
    }

    private init(tray: Pose, count: Pose, grip: Pose, collapse: Pose, bounds: CGRect) {
        self.tray = tray
        self.count = count
        self.grip = grip
        self.collapse = collapse
        self.bounds = bounds
    }

    /// The action buttons, centered above a shot.
    func actions(over card: Pose, expanded: Bool) -> CGRect {
        let gap = expanded ? Metrics.shelfActionsGap : Metrics.actionsGap
        return CGRect(
            x: card.center.x - ActionBar.size.width / 2, y: card.center.y + card.size.height / 2 + gap,
            width: ActionBar.size.width, height: ActionBar.size.height
        )
    }

    /// Where the pointer can travel between a shot and its buttons without losing them:
    /// the whole gap, plus a little slack around the buttons.
    func actionsBridge(over card: Pose, expanded: Bool) -> CGRect {
        let buttons = actions(over: card, expanded: expanded).insetBy(dx: -6, dy: -6)
        let top = card.center.y + card.size.height / 2
        let left = min(buttons.minX, card.center.x - card.size.width / 2)
        let right = max(buttons.maxX, card.center.x + card.size.width / 2)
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
            grip: control(x: left, y: top, alpha: 0),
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
    /// which is also where the deck sits.
    private static func shelf(_ sizes: [CGSize]) -> StackLayout {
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
            grip: control(x: tray.minX + pad, y: top, alpha: 1),
            collapse: control(x: right, y: top, alpha: 1),
            bounds: tray
        )
        layout.cards = shots.enumerated().map { index, size in
            let column = CGFloat(index % columns), row = index / columns
            let below = rows[..<row].reduce(0) { $0 + $1 + gap }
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
