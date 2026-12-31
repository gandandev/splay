import AppKit

/// Owns the stack in the corner: what is in it, how it is laid out and when it leaves.
final class StackController {
    /// Newest first.
    private(set) var items: [ShotItem] = []
    private(set) var recentItems: [ShotItem] = []
    private var lastItems: [ShotItem] = []
    /// Shots whose thumbnails are still loading.
    private var incoming = 0

    /// Anything here keeps the countdown paused.
    private struct Holds: OptionSet {
        let rawValue: Int
        static let pointer = Holds(rawValue: 1)
        static let drag = Holds(rawValue: 2)
        static let menu = Holds(rawValue: 4)
        static let preview = Holds(rawValue: 8)
        static let slide = Holds(rawValue: 16)
    }

    private enum Phase {
        case hidden, shown
        /// Sliding off. A stack that timed out can still be caught with the pointer.
        case leaving(catchable: Bool)
    }

    private var holds: Holds = []
    private var phase = Phase.hidden
    private var isExpanded = false
    private var hoveredButton: IconButton?
    /// The pointer is on the grip, so the shelf leans in to show that it moves as one.
    private var isGathered = false
    /// The shot the action buttons belong to. In a pile that is always the front one.
    private var hoveredItem: ShotItem?
    /// Outlives the hover while the buttons fade out, so the pointer can still catch them.
    private var actionsItem: ShotItem?
    private var bridgeWatch: Task<Void, Never>?

    private let panel = StackPanel()
    private var canvas: CanvasView { panel.canvas }
    private var paper: PaperCrumpleView { panel.paper }
    private var screen: NSScreen?
    /// What the window was last sized for.
    private var coverage = CGRect.zero
    private var layout = StackLayout(sizes: [], expanded: false, corner: .bottomRight)

    private(set) var corner = Corner.bottomRight
    /// Dismissing goes to the near side of the screen: 1 is right, -1 is left. `slide` counts in this direction.
    private var outward: CGFloat { corner.isLeft ? -1 : 1 }
    /// The way in from the edge of the screen the stack sits at: up from the bottom, down from the top.
    private var inward: CGFloat { corner.isTop ? -1 : 1 }

    private let countdown = Countdown()
    let quickLook = QuickLook()
    var settingsMenu: (() -> NSMenu)?

    /// What the current drag carries, fixed when it starts. Empty when nothing is dragged.
    private var draggedItems: [ShotItem] = []

    private enum ExitStyle {
        case slide, fade, shrink, toss
    }

    // Every moving piece. `pop` and `fade` bring the stack in, `slide` takes it out,
    // and `spread` runs from the pile (0) to the shelf (1).
    private var cards: [ShotItem.ID: Body] = [:]
    private var departing: [Body] = []
    private var hideOutline = false
    private var pop = Spring(1, precision: 0.0005)
    private var fade = Spring(1, precision: 0.005)
    private var slide = Spring(0, precision: 0.05)
    private var spread = Spring(0, precision: 0.0005)
    private var swipe = SwipeTracker()
    /// What is moving the stack sideways right now. The mouse and the trackpad take turns.
    private enum Hand { case mouse, trackpad }
    private var hand: Hand?
    private var slideStart: CGFloat = 0
    private var strayScrolls: Any?
    private lazy var frames = FrameLoop { [weak self] in self?.advance($0) }

    private let tray = DragHandleView()
    private let outline = CountdownOutline()
    private let countLabel = CountLabel()
    private let grip = DragHandleView()
    private let pile = PileView()
    private let settingsButton = IconButton(symbol: "gearshape", label: "Settings")
    private let collapseButton = IconButton(symbol: "chevron.down", label: "Collapse")
    private let actions = ActionBar()
    private let trayBody, countBody, gripBody, settingsBody, collapseBody, actionsBody: Body

    private var chrome: [Body] { [trayBody, countBody, gripBody, settingsBody, collapseBody, actionsBody] }
    private var bodies: [Body] { chrome + departing + cards.values }

    var dwell: TimeInterval {
        get { countdown.duration }
        set {
            guard abs(countdown.duration - newValue) > 0.0001 else { return }
            countdown.pause()
            countdown.duration = newValue
            outline.isHidden = hideOutline || countdown.isEndless
            restartCountdown()
        }
    }

    var isShowing: Bool {
        if case .shown = phase { return true }
        return false
    }

    var canBringBack: Bool {
        switch phase {
        case .shown: true
        case .leaving: !hideOutline
        case .hidden: lastItems.contains(where: \.exists)
        }
    }

    init() {
        let trayGlass = NSGlassEffectView()
        trayGlass.cornerRadius = Metrics.trayRadius
        trayGlass.autoresizingMask = [.width, .height]
        tray.addSubview(trayGlass)
        pile.autoresizingMask = [.width, .height]
        grip.addSubview(pile)

        let countChip = GlassChip(countLabel)
        countChip.ignoresPointer = true

        trayBody = Body(tray, at: layout.tray)
        countBody = Body(countChip, at: layout.count)
        gripBody = Body(grip, at: layout.grip)
        settingsBody = Body(settingsButton, at: layout.settings)
        collapseBody = Body(collapseButton, at: layout.collapse)
        actionsBody = Body(actions, at: Pose(CGRect(origin: .zero, size: ActionBar.size), alpha: 0))
        chrome.forEach { canvas.addSubview($0.view) }
        canvas.addSubview(outline, positioned: .above, relativeTo: tray)

        connect()
    }

    private func connect() {
        canvas.onPointer = { [weak self] in self?.pointerMoved(to: $0, at: $1) }
        canvas.onScroll = { [weak self] in self?.scrolled($0) }
        countdown.onFinish = { [weak self] in self?.dismiss(catchable: true) }

        settingsButton.onPress = { [weak self] in self?.showSettings() }
        collapseButton.onPress = { [weak self] in self?.setExpanded(false) }
        actions.copyButton.onPress = { [weak self] in
            guard let self, let item = self.hoveredItem else { return }
            let target = self.scope(of: item)
            self.copy(target)
            self.actions.copyButton.confirm()
            self.remove(target, remembering: true, style: .shrink)
        }
        actions.finderButton.onPress = { [weak self] in
            guard let self, let item = self.hoveredItem else { return }
            let target = self.scope(of: item)
            self.reveal(target)
            self.remove(target, remembering: true, style: .shrink)
        }
        actions.trashButton.onPress = { [weak self] in
            guard let self, let item = self.hoveredItem else { return }
            self.trash(self.scope(of: item))
        }

        // The tray itself carries everything in it. The grip only makes that visible.
        for handle in [tray, grip] {
            handle.onSlide = { [weak self] in self?.follow($0, by: .mouse) }
            handle.dragEntries = { [weak self] in self?.dragEntries(for: self?.items ?? []) ?? [] }
            handle.onDragStart = { [weak self] in self?.dragStarted(self?.items ?? []) }
            handle.onDragEnd = { [weak self] in self?.dragEnded($0) }
            handle.contextMenu = { [weak self, unowned handle] event in
                self?.showMenu(for: self?.items ?? [], event: event, in: handle)
            }
        }
        grip.onPress = { [weak self] pressed in
            guard let self else { return }
            for card in self.cards.values { card.setPressed(pressed, anchor: self.layout.grip.center) }
            self.animate()
        }
        grip.onClick = { [weak self] in self?.setExpanded(false) }
        grip.setAccessibilityElement(true)
        grip.setAccessibilityRole(.image)
        grip.setAccessibilityLabel("Drag All")

        quickLook.onClose = { [weak self] in self?.release(.preview) }
        quickLook.sourceFrame = { [weak self] url in
            guard let self, let item = self.items.first(where: { $0.url == url }),
                  let view = self.cards[item.id]?.view, !view.isHidden else { return nil }
            return self.panel.convertToScreen(view.convert(view.bounds, to: nil))
        }
    }

    // MARK: - Contents

    func add(url: URL, isVideo: Bool) {
        incoming += 1
        Task {
            let item = await ShotItem.load(url: url, isVideo: isVideo)
            incoming -= 1
            if let item { insert(item) }
        }
    }

    func insert(_ item: ShotItem) {
        if case .leaving = phase { finishLeaving() }
        pruneMissing()

        for old in items where old.url == item.url { cards.removeValue(forKey: old.id)?.view.removeFromSuperview() }
        items.removeAll { $0.url == item.url }
        items.insert(item, at: 0)
        for old in items.dropFirst(Metrics.capacity) { depart(old) }
        items = Array(items.prefix(Metrics.capacity))

        recentItems.removeAll { $0.url == item.url }
        recentItems = Array(([item] + recentItems).prefix(8))

        let isFirst = items.count == 1
        let layout = makeLayout(expanded: isExpanded)
        makeCard(item, at: layout.cards[0].with {
            guard !isFirst else { return }
            // Pops in from its own outer edge, like the first one.
            $0.center.y -= inward * ($0.size.height * (1 - Entrance.scale) / 2 + Entrance.rise)
            $0.scale = Entrance.scale
            $0.alpha = 0
        })
        if isFirst {
            enter()
        } else {
            relayout(landingOn: item)
        }
        restartCountdown()
    }

    /// Shows the last stack again. False when there is none.
    func bringBack() -> Bool {
        switch phase {
        case .shown:
            return true
        case .leaving:
            // Shots that were copied or thrown away are already gone from the stack. The rest turn around.
            if !hideOutline { catchLeaving() }
            return true
        case .hidden:
            let shots = lastItems.filter(\.exists)
            guard !shots.isEmpty else { return false }
            open(shots)
            return true
        }
    }

    /// Brings the stack back, or sends it away when it is already there. False when there is none.
    func toggle() -> Bool {
        guard case .shown = phase else { return bringBack() }
        dismiss()
        return true
    }

    /// A stack that is out moves along right away.
    func move(to newCorner: Corner) {
        guard corner != newCorner else { return }
        var moving: [ShotItem] = []
        let wasExpanded = isExpanded
        let isPreviewed = holds.contains(.preview)
        if case .shown = phase { moving = items }
        if case .hidden = phase {} else { finishLeaving() }
        // Paper still in the air is measured from the old corner.
        paper.clear()

        corner = newCorner
        panel.corner = corner
        for handle in [tray, grip] { handle.outward = outward }
        collapseButton.setSymbol(corner.isTop ? "chevron.up" : "chevron.down")

        guard !moving.isEmpty else { return }
        open(moving, on: screen)
        if isPreviewed { hold(.preview) }
        setExpanded(wasExpanded)
    }

    private func open(_ shots: [ShotItem], on display: NSScreen? = nil) {
        items = shots
        let layout = makeLayout(expanded: false)
        for (item, pose) in zip(items, layout.cards).reversed() { makeCard(item, at: pose) }
        enter(on: display)
        restartCountdown()
    }

    /// Files can be moved or deleted elsewhere, including by a drag into Finder.
    private func pruneMissing() {
        let missing = items.filter { !$0.exists }
        guard !missing.isEmpty else { return }
        remove(missing)
    }

    private func remove(_ removed: [ShotItem], remembering: Bool = false, style: ExitStyle = .fade) {
        guard case .shown = phase else { return }
        let ids = Set(removed.map(\.id))
        if items.allSatisfy({ ids.contains($0.id) }) {
            dismiss(remembering: remembering, style: style)
            return
        }
        let removingHovered = hoveredItem.map { ids.contains($0.id) } ?? false
        if removingHovered {
            setHovered(nil)
            hover(nil)
            actions.copyButton.endConfirmation()
        }
        var tossIndex = 0
        for item in items where ids.contains(item.id) {
            if style == .toss {
                toss(item, index: tossIndex)
                tossIndex += 1
            } else {
                depart(item, shrinkToZero: style == .shrink)
            }
        }
        items.removeAll { ids.contains($0.id) }
        if items.count == 1 { isExpanded = false }
        relayout()
    }

    @discardableResult
    private func makeCard(_ item: ShotItem, at pose: Pose) -> Body {
        let card = ShotCardView(item: item)
        card.outward = outward
        card.onPress = { [weak self] in self?.cardPressed(item, $0) }
        card.onClick = { [weak self] in self?.cardClicked(item) }
        card.onSlide = { [weak self] in self?.follow($0, by: .mouse) }
        card.dragEntries = { [weak self] in
            guard let self else { return [] }
            return self.dragEntries(for: self.scope(of: item))
        }
        card.onDragStart = { [weak self] in
            guard let self else { return }
            self.dragStarted(self.scope(of: item))
        }
        card.onDragEnd = { [weak self] in self?.dragEnded($0) }
        card.contextMenu = { [weak self, unowned card] event in
            guard let self else { return }
            self.showMenu(for: self.scope(of: item), event: event, in: card)
        }
        canvas.addSubview(card, positioned: .below, relativeTo: outline)
        let body = Body(card, at: pose)
        cards[item.id] = body
        return body
    }

    /// Fades or shrinks a card out in place while the others close ranks.
    private func depart(_ item: ShotItem, shrinkToZero: Bool = false) {
        guard let body = cards.removeValue(forKey: item.id) else { return }
        if shrinkToZero {
            body.aim(
                at: body.pose.with {
                    $0.scale = 0
                    $0.alpha = 0
                },
                response: 0.2,
                damping: 1,
                fadeResponse: 0.22
            )
        } else {
            body.aim(at: body.pose.with {
                $0.scale = 0.92
                $0.alpha = 0
            })
        }
        departing.append(body)
    }

    /// Crumples a card and throws it into the Trash rising directly underneath it.
    private func toss(_ item: ShotItem, index: Int) {
        guard let body = cards.removeValue(forKey: item.id) else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            body.fade(to: 0, response: 0.16)
            departing.append(body)
            return
        }
        let pose = body.pose
        let started = paper.add(
            image: item.thumbnail,
            origin: pose.center,
            size: CGSize(width: pose.size.width * pose.scale, height: pose.size.height * pose.scale),
            tilt: pose.tilt,
            lift: pose.lift,
            index: index,
            bin: CGPoint(x: pose.center.x, y: binBase),
            floor: screenFloor
        )
        if started {
            placePanel(covering: coverage)
            body.view.removeFromSuperview()
        } else {
            body.fade(to: 0, response: 0.16)
            departing.append(body)
        }
    }

    /// How far below the canvas's origin the screen ends.
    private var screenFloor: CGFloat {
        guard let screen else { return 0 }
        return (corner.isTop ? screen.visibleFrame.maxY : screen.visibleFrame.minY) - screen.frame.minY
    }

    /// The Trash always waits at the bottom of the screen, above the Dock.
    private var binBase: CGFloat {
        corner.isTop ? Metrics.edge - (screen?.visibleFrame.height ?? 0) : layout.bounds.minY
    }

    /// A collapsed deck acts as one object; on the shelf each shot is its own.
    private func scope(of item: ShotItem) -> [ShotItem] {
        isExpanded ? [item] : items
    }

    // MARK: - Restarting

    /// Nothing is on screen or about to be, so a restart would go unnoticed.
    var isIdle: Bool {
        guard case .hidden = phase else { return false }
        return incoming == 0 && !paper.isActive && !quickLook.isOpen
    }

    var lastShots: [Handoff.Shot] { lastItems.map { .init(url: $0.url, isVideo: $0.isVideo) } }

    /// Brings back the stack that reopening Splay would have shown before a restart.
    func remember(_ shots: [Handoff.Shot]) {
        Task {
            var loaded: [ShotItem] = []
            for shot in shots {
                if let item = await ShotItem.load(url: shot.url, isVideo: shot.isVideo) { loaded.append(item) }
            }
            // A stack that has come and gone since is the newer one.
            if lastItems.isEmpty { lastItems = loaded }
        }
    }

    // MARK: - Showing and leaving

    private func makeLayout(expanded: Bool) -> StackLayout {
        StackLayout(sizes: items.map(\.pixelSize), expanded: expanded, corner: corner)
    }

    /// Opens on the display the pointer is on, unless told otherwise.
    private func enter(on display: NSScreen? = nil) {
        phase = .shown
        isExpanded = false
        hideOutline = false
        outline.isHidden = countdown.isEndless
        // Counts the very top row of the screen, where the pointer rests in the menu bar.
        let pointed = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }
        let destination = display ?? pointed ?? NSScreen.main
        // Paper still in the air from the last stack carries on, unless this one opens on another display.
        if destination != screen { paper.clear() }
        screen = destination
        layout = makeLayout(expanded: false)
        snapToLayout()
        panel.alphaValue = 1
        placePanel(covering: layout.bounds)

        slide.snap(to: 0)
        pop.snap(to: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 1 : 0)
        pop.aim(at: 1, response: Entrance.response, damping: Entrance.damping)
        fade.snap(to: 0)
        fade.aim(at: 1, response: 0.2)
        animate()
        panel.orderFrontRegardless()
    }

    private var exitDistance: CGFloat {
        (corner.isLeft ? layout.bounds.maxX : -layout.bounds.minX) + Metrics.bleed
    }

    private func dismiss(
        catchable: Bool = false, velocity: CGFloat = 0, remembering: Bool = true, style: ExitStyle = .slide
    ) {
        guard case .shown = phase else { return }
        if remembering { lastItems = items }
        phase = .leaving(catchable: catchable)
        countdown.pause()
        syncOutline()
        setHovered(nil)
        hover(nil)

        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        switch style {
        case .fade:
            fade.aim(at: 0, response: 0.18)
        case .shrink:
            hideOutline = true
            if reduced {
                fade.aim(at: 0, response: 0.16)
            } else {
                for body in bodies {
                    body.aim(
                        at: body.pose.with {
                            $0.scale = 0
                            $0.alpha = 0
                        },
                        response: 0.2,
                        damping: 1,
                        fadeResponse: 0.22
                    )
                }
            }
        case .toss:
            hideOutline = true
            for body in chrome { body.fade(to: 0, response: 0.12) }
            for (index, item) in items.enumerated() {
                if let body = cards[item.id], body.pose.alpha > 0.01 {
                    toss(item, index: index)
                } else {
                    cards.removeValue(forKey: item.id)?.view.removeFromSuperview()
                }
            }
            items.removeAll()
        case .slide:
            if reduced {
                fade.aim(at: 0, response: 0.18)
            } else {
                slide.velocity = velocity
                slide.aim(at: exitDistance, response: 0.38)
            }
        }
        animate()
    }

    private func catchLeaving() {
        phase = .shown
        slide.aim(at: 0)
        fade.aim(at: 1, response: 0.2)
        relayout()
        restartCountdown()
    }

    private func finishLeaving() {
        panel.orderOut(nil)
        (departing + cards.values).forEach { $0.view.removeFromSuperview() }
        departing.removeAll()
        cards.removeAll()
        items.removeAll()
        hideOutline = false
        isExpanded = false
        holds = []
        countdown.reset()
        outline.reset()
        slide.snap(to: 0)
        spread.snap(to: 0)
        draggedItems = []
        hand = nil
        bridgeWatch?.cancel()
        hoveredItem = nil
        actionsItem = nil
        actions.copyButton.endConfirmation()
        actionsBody.snap(to: actionsBody.pose.with { $0.alpha = 0 })
        paper.clearIfIdle()
        stopFollowingStrayScrolls()
        phase = .hidden
        frames.stop()
    }

    private func setExpanded(_ expanded: Bool) {
        guard expanded != isExpanded, !expanded || items.count > 1, case .shown = phase else { return }
        isExpanded = expanded
        // Everything is about to move. Hover starts over once it has settled.
        hover(nil)
        relayout()
    }

    // MARK: - Layout

    private func relayout(landingOn landed: ShotItem? = nil) {
        let previous = layout.bounds
        layout = makeLayout(expanded: isExpanded)
        for (item, pose) in zip(items, layout.cards) {
            cards[item.id]?.aim(at: resting(pose, for: item), damping: item === landed ? Entrance.damping : 1)
        }
        aimChrome()
        followHoveredItem()
        placePanel(covering: previous.union(layout.bounds))
        animate()
    }

    private func aimChrome() {
        for (body, pose) in chromePoses { body.aim(at: pose) }
        spread.aim(at: isExpanded ? 1 : 0)
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { spread.snap(to: spread.target) }
        updateChromeContent()
    }

    private func snapToLayout() {
        for (body, pose) in chromePoses { body.snap(to: pose) }
        spread.snap(to: isExpanded ? 1 : 0)
        updateChromeContent()
    }

    private var chromePoses: [(Body, Pose)] {
        [
            (trayBody, layout.tray), (countBody, layout.count), (gripBody, layout.grip),
            (settingsBody, layout.settings), (collapseBody, layout.collapse)
        ]
    }

    private func updateChromeContent() {
        countLabel.count = items.count
        pile.show(items)
        countBody.view.appearance = items.first?.topAppearance
        outline.appearance = isExpanded ? nil : items.first?.overallAppearance
        syncOutline()
    }

    private func resting(_ pose: Pose, for item: ShotItem) -> Pose {
        let pose = dimmed(pose, for: item)
        return isGathered && isExpanded ? pose.with { $0.gather(toward: layout.grip.center) } : pose
    }

    /// What was picked up leaves a ghost behind. A pile leaves only one, so nothing shows through.
    private func dimmed(_ pose: Pose, for item: ShotItem) -> Pose {
        guard draggedItems.contains(where: { $0 === item }) else { return pose }
        return pose.with { $0.alpha = isExpanded || item === items.first ? 0.4 : 0 }
    }

    /// The window only covers what is on screen, so it never blocks clicks elsewhere.
    /// While something is thrown away it also covers the bin, down to the real bottom of the screen, and the way there.
    private func placePanel(covering bounds: CGRect) {
        guard let screen else { return }
        coverage = bounds
        let area = screen.visibleFrame
        let actionsRoom = Metrics.actionsGap + ActionBar.size.height + Metrics.bleed
        let reach = paper.isActive ? paper.reach.insetBy(dx: -Metrics.bleed / 2, dy: 0) : .zero
        let width = min(
            corner.isLeft ? max(bounds.maxX + Metrics.bleed, reach.maxX) : -min(bounds.minX - Metrics.bleed, reach.minX),
            area.width
        )
        let x = corner.isLeft ? area.minX : area.maxX - width
        if corner.isTop {
            // Hangs from the menu bar, with room for the action buttons below the front shot.
            // Tossed paper may fly up behind the menu bar.
            let depth = paper.isActive ? paper.floor : min(actionsRoom - bounds.minY, area.height)
            let above = paper.isActive ? min(max(0, paper.reach.maxY), screen.frame.maxY - area.maxY) : 0
            panel.place(
                CGRect(x: x, y: area.maxY - depth, width: width, height: depth + above), floor: depth
            )
            return
        }
        // Always leaves room for the action buttons above the front shot.
        let top = max(
            bounds.maxY + actionsRoom,
            paper.isActive ? paper.reach.maxY : 0
        )
        let height = min(top, area.height)
        let floor = paper.floor
        panel.place(
            CGRect(x: x, y: area.minY - floor, width: width, height: height + floor), floor: floor
        )
    }

    func screensChanged() {
        guard case .shown = phase else { return }
        let id = screen?.deviceDescription[.init("NSScreenNumber")] as? NSNumber
        screen = NSScreen.screens.first {
            $0.deviceDescription[.init("NSScreenNumber")] as? NSNumber == id
        } ?? NSScreen.main
        placePanel(covering: layout.bounds)
    }

    // MARK: - Frames

    private func animate() {
        render()
        frames.start(in: canvas)
    }

    private func render() {
        let front = layout.cards.first ?? layout.tray
        let arc = exitArc
        let stage = Stage(
            offset: CGPoint(x: outward * slide.value, y: inward * (pop.value - 1) * Entrance.rise - arc.drop),
            scale: Entrance.scale + (1 - Entrance.scale) * pop.value,
            anchor: CGPoint(x: front.center.x, y: front.center.y - inward * front.size.height / 2),
            alpha: fade.value
        )
        for body in bodies { body.render(on: stage) }
        paper.render()
        let subject = isExpanded ? layout.tray : front
        canvas.turn(by: -outward * arc.turn, around: CGPoint(
            x: subject.center.x + stage.offset.x, y: subject.center.y + stage.offset.y
        ))

        if hideOutline {
            outline.alphaValue = 0
            outline.isHidden = true
            return
        }
        // Taken from what was just drawn, so the outline never trails the card or the tray.
        guard let item = items.first, let card = cards[item.id] else { return }
        outline.render(
            card: card.view.frame, tray: tray.frame, spread: spread.value, tilt: card.pose.tilt,
            alpha: card.view.alphaValue + (tray.alphaValue - card.view.alphaValue) * min(1, max(0, spread.value))
        )
    }

    /// Going out, the stack dips and leans like a card tossed off a table.
    /// It depends only on how far the stack has moved, so every way of leaving looks the same.
    private var exitArc: (drop: CGFloat, turn: CGFloat) {
        guard slide.value > 0, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return (0, 0) }
        let travel = min(1, slide.value / exitDistance)
        // A wide shelf leans less, so its far corners do not swing.
        let width = isExpanded ? layout.tray.size.width : layout.cards.first?.size.width ?? 0
        return (Exit.drop * travel * travel, min(Exit.lean, Exit.swing / max(1, width / 2)) * travel)
    }

    private func advance(_ dt: CGFloat) {
        pop.step(dt)
        fade.step(dt)
        slide.step(dt)
        spread.step(dt)
        bodies.forEach { $0.step(dt) }
        let wasTossing = paper.isActive
        paper.step(dt)
        if wasTossing, !paper.isActive { placePanel(covering: coverage) }
        render()

        departing.removeAll { body in
            guard body.isSettled else { return false }
            body.view.removeFromSuperview()
            return true
        }

        guard pop.isSettled, fade.isSettled, slide.isSettled, spread.isSettled,
              !paper.isAnimating, bodies.allSatisfy(\.isSettled) else { return }
        frames.stop()
        if case .leaving = phase {
            finishLeaving()
        } else {
            placePanel(covering: layout.bounds)
            canvas.refreshPointer()
        }
    }

    // MARK: - Pointer

    private func pointerMoved(to view: NSView?, at point: CGPoint) {
        bridgeWatch?.cancel()
        if case .leaving(catchable: true) = phase, view != nil { catchLeaving() }
        guard case .shown = phase else { return }

        let item = item(under: view, at: point)
        let wasInside = holds.contains(.pointer)
        if view == nil, item == nil { release(.pointer) } else { hold(.pointer) }
        if !wasInside, view != nil { pruneMissing() }

        guard holds.isDisjoint(with: [.drag, .slide]) else { return }
        setHovered(view as? IconButton, onGrip: view === grip)
        hover(item)
        if view === grip { NSCursor.openHand.set() } else { NSCursor.arrow.set() }

        // The gap is clear, so the window may hear nothing while the pointer crosses it.
        if view == nil, item != nil {
            bridgeWatch = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(60))
                guard !Task.isCancelled else { return }
                self?.canvas.refreshPointer()
            }
        }
    }

    /// The shot the pointer is on, counting its action buttons and the gap below them.
    private func item(under view: NSView?, at point: CGPoint) -> ShotItem? {
        if let view, view.isDescendant(of: actionsBody.view) {
            return items.first { $0 === actionsItem }
        }
        if let card = view as? ShotCardView {
            return isExpanded ? items.first { $0 === card.item } : items.first
        }
        if view == nil || view?.isDescendant(of: tray) == true, let hoveredItem,
           let pose = cardPose(of: hoveredItem), layout.actionsBridge(over: pose, expanded: isExpanded).contains(point) {
            return hoveredItem
        }
        return nil
    }

    private func cardPose(of item: ShotItem) -> Pose? {
        items.firstIndex { $0 === item }.map { layout.cards[$0] }
    }

    private func hover(_ item: ShotItem?) {
        guard hoveredItem !== item else { return }
        hoveredItem = item
        if let item, let pose = cardPose(of: item) {
            let resting = Pose(layout.actions(over: pose, expanded: isExpanded))
            // Catching the buttons while they fade brings them back without a second pop.
            if actionsItem !== item || actionsBody.pose.alpha < 0.01 {
                actions.copyButton.endConfirmation()
                // Out of the shot, whichever side of it they are on.
                let away: CGFloat = layout.actionsAreBelow(expanded: isExpanded) ? -1 : 1
                actionsBody.snap(to: resting.with {
                    $0.center.y -= away * ($0.size.height * (1 - ActionsPop.scale) / 2 + ActionsPop.rise)
                    $0.scale = ActionsPop.scale
                    $0.alpha = 0
                })
            }
            actionsItem = item
            actionsBody.aim(
                at: resting,
                response: ActionsPop.response,
                damping: ActionsPop.damping,
                fadeResponse: ActionsPop.fadeIn
            )
        } else {
            actionsBody.fade(to: 0, response: 0.16)
        }
        if case .shown = phase { animate() }
    }

    /// Keeps the buttons over the right shot when the stack changes under the pointer.
    private func followHoveredItem() {
        guard let item = hoveredItem else { return }
        guard let current = isExpanded ? items.first(where: { $0 === item }) : items.first,
              let pose = cardPose(of: current) else {
            hover(nil)
            return
        }
        hoveredItem = current
        actionsItem = current
        actionsBody.aim(at: Pose(layout.actions(over: pose, expanded: isExpanded)))
    }

    private func setHovered(_ button: IconButton?, onGrip: Bool = false) {
        setGathered(onGrip)
        guard hoveredButton !== button else { return }
        hoveredButton?.isHovered = false
        hoveredButton = button
        button?.isHovered = true

        if button === actions.trashButton,
           case .shown = phase,
           !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
           let item = hoveredItem ?? actionsItem,
           let pose = cardPose(of: item)
        {
            paper.peek(bin: CGPoint(x: pose.center.x, y: binBase), floor: screenFloor)
            placePanel(covering: coverage)
            animate()
        } else {
            paper.unpeek()
            if paper.isAnimating { animate() }
        }
    }

    private func setGathered(_ gathered: Bool) {
        guard gathered != isGathered else { return }
        isGathered = gathered
        pile.setOpen(gathered)
        guard case .shown = phase, isExpanded else { return }
        for (item, pose) in zip(items, layout.cards) {
            cards[item.id]?.aim(at: resting(pose, for: item), response: Gather.response, damping: Gather.damping)
        }
        animate()
    }

    private func cardPressed(_ item: ShotItem, _ pressed: Bool) {
        if isExpanded {
            cards[item.id]?.setPressed(pressed)
        } else {
            let anchor = layout.cards[0].center
            ([countBody] + cards.values).forEach { $0.setPressed(pressed, anchor: anchor) }
        }
        animate()
    }

    private func cardClicked(_ item: ShotItem) {
        if !isExpanded, items.count > 1 {
            setExpanded(true)
            return
        }
        pruneMissing()
        guard let index = items.firstIndex(where: { $0 === item }) else { return }
        hold(.preview)
        quickLook.show(items, startingAt: index)
    }

    // MARK: - Slide

    private func scrolled(_ event: NSEvent) {
        guard case .shown = phase, let update = swipe.handle(event) else { return }
        follow(update.toward(outward), by: .trackpad)
    }

    private func follow(_ update: SlideUpdate, by newHand: Hand) {
        guard hand == nil || hand == newHand else { return }

        switch update {
        case .moved(let x):
            guard case .shown = phase else { return }
            if hand == nil {
                hand = newHand
                hold(.slide)
                setHovered(nil)
                hover(nil)
                // Picks the stack up from wherever it is, even mid-flight.
                slideStart = SlidePhysics.unresisted(slide.value)
                if newHand == .trackpad { followStrayScrolls() }
            }
            slide.snap(to: SlidePhysics.resisted(slideStart + x))
            animate()

        case .ended(let x, let velocity):
            guard hand != nil else { return }
            letGo(at: slideStart + x, velocity: velocity)
        }
    }

    private func letGo(at position: CGFloat, velocity: CGFloat) {
        hand = nil
        stopFollowingStrayScrolls()
        swipe = SwipeTracker()
        release(.slide)
        guard case .shown = phase else { return }

        if SlidePhysics.dismisses(from: position, velocity: velocity) {
            dismiss(velocity: max(0, velocity))
        } else {
            slide.aim(at: 0)
            slide.velocity = SlidePhysics.resistedVelocity(velocity, at: position)
            animate()
        }
    }

    /// Once the stack slides away, the pointer may be over another app's window.
    /// The rest of the swipe still belongs here.
    private func followStrayScrolls() {
        guard strayScrolls == nil else { return }
        strayScrolls = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self else { return }
            if event.phase.contains(.began) {
                // A new gesture elsewhere means the end of this one got lost.
                self.letGo(at: 0, velocity: 0)
            } else {
                self.scrolled(event)
            }
        }
    }

    private func stopFollowingStrayScrolls() {
        strayScrolls.map(NSEvent.removeMonitor)
        strayScrolls = nil
    }

    // MARK: - Drag

    private func dragEntries(for items: [ShotItem]) -> [DragEntry] {
        items.filter(\.exists).compactMap { item in
            guard let body = cards[item.id] else { return nil }
            let size = body.pose.size
            let view = body.view
            return DragEntry(
                url: item.url,
                image: item.image(size: size, cornerRadius: Metrics.cardRadius),
                frame: view.convert(view.bounds, to: nil)
            )
        }
    }

    private func dragStarted(_ dragged: [ShotItem]) {
        guard case .shown = phase else { return }
        draggedItems = dragged
        hold(.drag)
        setHovered(nil)
        hover(nil)
        relayout()
    }

    private func dragEnded(_ operation: NSDragOperation) {
        let dropped = draggedItems
        draggedItems = []
        release(.drag)
        guard case .shown = phase else { return }
        if !operation.isEmpty, !dropped.isEmpty {
            remove(dropped, remembering: true, style: .fade)
            return
        }
        relayout()
        // Finder moves the file a moment after the drop.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.6))
            self?.pruneMissing()
        }
    }

    // MARK: - Actions

    private func copy(_ items: [ShotItem]) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects(items.filter(\.exists).map { item in
            let entry = NSPasteboardItem()
            entry.setString(item.url.absoluteString, forType: .fileURL)
            // A single image also pastes as a picture, not only as a file.
            if items.count == 1, !item.isVideo, let png = item.pngData() { entry.setData(png, forType: .png) }
            return entry
        })
    }

    private func reveal(_ items: [ShotItem]) {
        NSWorkspace.shared.activateFileViewerSelecting(items.filter(\.exists).map(\.url))
    }

    private func trash(_ items: [ShotItem]) {
        var trashed: [ShotItem] = []
        for item in items {
            do {
                try FileManager.default.trashItem(at: item.url, resultingItemURL: nil)
                trashed.append(item)
            } catch where item.exists {
                NSSound.beep()
            } catch {
                trashed.append(item)
            }
        }
        guard !trashed.isEmpty else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            TrashBin.Sound.playCrumple(index: 0)
        }
        remove(trashed, style: .toss)
    }

    private func showMenu(for items: [ShotItem], event: NSEvent, in view: NSView) {
        guard !items.isEmpty else { return }
        TrashBin.Sound.warmUp()
        let isMany = items.count > 1
        let menu = NSMenu()
        menu.addItem(NSMenuItem.action(isMany ? "Copy All" : "Copy") { [weak self] in
            self?.copy(items)
            self?.remove(items, remembering: true, style: .shrink)
        })
        if !isMany {
            menu.addItem(NSMenuItem.action("Open") { NSWorkspace.shared.open(items[0].url) })
        }
        menu.addItem(NSMenuItem.action("Show in Finder") { [weak self] in
            self?.reveal(items)
            self?.remove(items, remembering: true, style: .shrink)
        })
        menu.addItem(.separator())
        menu.addItem(NSMenuItem.action(isMany ? "Move All to Trash" : "Move to Trash") { [weak self] in
            self?.trash(items)
        })
        if let settings = settingsMenu?() {
            menu.addItem(.separator())
            let item = NSMenuItem(title: settings.title, action: nil, keyEquivalent: "")
            item.submenu = settings
            menu.addItem(item)
        }
        hold(.menu)
        NSMenu.popUpContextMenu(menu, with: event, for: view)
        release(.menu)
    }

    private func showSettings() {
        guard let menu = settingsMenu?() else { return }
        hold(.menu)
        menu.popUp(positioning: nil, at: CGPoint(x: 0, y: -6), in: settingsButton)
        release(.menu)
    }

    // MARK: - Countdown

    private func hold(_ reason: Holds) {
        holds.insert(reason)
        countdown.pause()
        syncOutline()
    }

    private func release(_ reason: Holds) {
        guard holds.contains(reason) else { return }
        holds.remove(reason)
        guard holds.isEmpty, case .shown = phase else { return }
        countdown.resume()
        syncOutline()
    }

    private func restartCountdown() {
        countdown.reset()
        outline.reset()
        if case .shown = phase, holds.isEmpty { countdown.resume() }
        syncOutline()
    }

    private func syncOutline() {
        if countdown.isRunning {
            outline.run(from: countdown.progress, remaining: countdown.remaining)
        } else {
            outline.hold(at: countdown.progress)
        }
    }
}

/// How shots appear: a lively pop that rises from the bottom edge with a slight overshoot.
private enum Entrance {
    static let scale: CGFloat = 0.86
    static let rise: CGFloat = 32
    static let response: CGFloat = 0.34
    static let damping: CGFloat = 0.62
}

/// How hover action buttons pop in above a shot: snappier with a playful boing.
private enum ActionsPop {
    static let scale: CGFloat = 0.72
    static let rise: CGFloat = 10
    static let response: CGFloat = 0.24
    static let damping: CGFloat = 0.50
    static let fadeIn: CGFloat = 0.13
}

/// How the shelf leans toward its grip: enough to read as one object, too little to lose your place.
private enum Gather {
    static let scale: CGFloat = 0.95
    static let pull: CGFloat = 0.07
    static let reach: CGFloat = 12
    static let response: CGFloat = 0.3
    static let damping: CGFloat = 0.72
}

private extension Pose {
    mutating func gather(toward point: CGPoint) {
        let (dx, dy) = (point.x - center.x, point.y - center.y)
        let distance = max(1, hypot(dx, dy))
        let step = min(Gather.reach, distance * Gather.pull)
        center.x += dx / distance * step
        center.y += dy / distance * step
        scale *= Gather.scale
    }
}

/// How the stack leaves: a slight arc to the near side of the screen.
private enum Exit {
    static let drop: CGFloat = 14
    /// About 4.5 degrees.
    static let lean: CGFloat = 0.08
    /// The most the near and far edges move up or down because of the lean.
    static let swing: CGFloat = 14
}
