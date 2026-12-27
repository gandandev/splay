import AppKit
import Metal
import QuartzCore
import simd

/// Draws trashed shots as paper: crushed in a hand, then tossed into the screen and into the Trash.
final class PaperCrumpleView: NSView {
    private let metalLayer = CAMetalLayer()
    private let renderer = PaperRenderer()
    private var scene = TossScene()

    var isActive: Bool { scene.isActive }
    var isAnimating: Bool { scene.isAnimating }
    /// Everything the toss may touch, on the canvas.
    var reach: CGRect { scene.reach }
    /// How far below the canvas's origin the window has to go, so the bin can come up from the edge of the screen.
    var floor: CGFloat { scene.floor }

    /// Whether the canvas starts at the left edge of the view instead of the right.
    var isLeft = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        layer = metalLayer
        wantsLayer = true
        metalLayer.device = renderer?.device
        metalLayer.pixelFormat = PaperRenderer.colorFormat
        metalLayer.colorspace = PaperRenderer.colorSpace
        metalLayer.isOpaque = false
        // Drawings land together with window and layer changes. Without this, the paper would
        // jump for a frame whenever the window changes size.
        metalLayer.presentsWithTransaction = true
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// `origin` is the middle of the shot, measured from the canvas's origin.
    /// A bin that is already out is used again. Otherwise one comes up to `bin`, from `floor` below the canvas's origin.
    @discardableResult
    func add(
        image: CGImage, origin: CGPoint, size: CGSize, tilt: CGFloat, lift: CGFloat, index: Int, bin: CGPoint,
        floor: CGFloat
    ) -> Bool {
        guard let texture = renderer?.makeTexture(from: image) else { return false }
        scene.toss(
            texture, origin: origin, size: size, tilt: tilt, lift: lift, index: index, bin: bin, floor: floor,
            seed: .random(in: .min ... .max)
        )
        isHidden = false
        return true
    }

    func peek(bin: CGPoint, floor: CGFloat) {
        guard renderer != nil else { return }
        scene.peek(bin: bin, floor: floor)
        if isActive { isHidden = false }
    }

    func unpeek() {
        scene.unpeek()
    }

    func clear() {
        scene = TossScene()
        isHidden = true
    }

    func clearIfIdle() {
        guard scene.papers.isEmpty else { return }
        clear()
    }

    func step(_ dt: CGFloat) {
        guard isActive else { return }
        scene.step(dt)
        if !isActive { isHidden = true }
    }

    func render() {
        guard isActive, let renderer else { return }
        let scale = window?.backingScaleFactor ?? 2
        let pixels = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        guard pixels.width >= 1, pixels.height >= 1 else { return }
        metalLayer.contentsScale = scale
        if metalLayer.drawableSize != pixels { metalLayer.drawableSize = pixels }

        guard let drawable = metalLayer.nextDrawable(),
              let commands = renderer.draw(scene, into: drawable.texture, size: bounds.size, isLeft: isLeft)
        else { return }
        commands.commit()
        commands.waitUntilScheduled()
        drawable.present()
    }
}

/// The bin and everything on its way into it.
struct TossScene {
    private(set) var papers: [Paper] = []
    private(set) var bin: TrashBin?

    var isActive: Bool { bin != nil }
    var isAnimating: Bool {
        guard let bin else { return false }
        if !papers.isEmpty || !bin.isPeeking { return true }
        return !bin.isSettled
    }
    var floor: CGFloat { bin?.floor ?? 0 }

    var reach: CGRect {
        guard let bin else { return .null }
        return papers.reduce(bin.bounds) { $0.union($1.reach) }
    }

    mutating func peek(bin place: CGPoint, floor: CGFloat) {
        guard papers.isEmpty else { return }
        TrashBin.Sound.warmUp()
        let target: TrashBin
        if let existing = bin, existing.floor == floor,
           existing.isPeeking || abs(existing.base.x - place.x) <= 1
        {
            existing.base = place
            target = existing
        } else {
            target = TrashBin(base: place, floor: floor)
            bin = target
        }
        target.peek()
    }

    mutating func unpeek() {
        guard papers.isEmpty else { return }
        bin?.hidePeek()
    }

    mutating func toss(
        _ texture: MTLTexture, origin: CGPoint, size: CGSize, tilt: CGFloat, lift: CGFloat, index: Int,
        bin place: CGPoint, floor: CGFloat, seed: UInt64
    ) {
        let target: TrashBin
        if let existing = bin {
            if papers.isEmpty { existing.base = place }
            target = existing
        } else {
            target = TrashBin(base: place, floor: floor)
            bin = target
        }
        target.show()
        let paper = Paper(
            texture: texture, origin: origin, size: size, tilt: tilt, lift: lift, index: index, bin: target, seed: seed
        )
        if paper.hasStarted {
            paper.didPlayCrumple = true
            TrashBin.Sound.playCrumple(index: index)
        }
        papers.append(paper)
    }

    mutating func step(_ dt: CGFloat) {
        guard let bin else { return }
        let landed = papers.count(where: \.hasLanded)
        Paper.step(papers, by: Float(dt))
        for paper in papers where paper.hasStarted && !paper.didPlayCrumple {
            paper.didPlayCrumple = true
            TrashBin.Sound.playCrumple(index: paper.index)
        }
        for paper in papers where paper.shouldPlayLand && !paper.didPlayLand {
            paper.didPlayLand = true
            TrashBin.Sound.playLand()
        }
        let landedNow = papers.count(where: \.hasLanded)
        if landedNow > landed {
            bin.catchPaper()
        }
        bin.step(dt, isWaiting: landedNow < papers.count)
        if bin.isGone { self = TossScene() }
    }
}

/// One shot on its way into the Trash.
final class Paper {
    fileprivate let texture: MTLTexture
    fileprivate let sheet: PaperSheet
    fileprivate let size: SIMD2<Float>
    fileprivate let index: Int
    fileprivate let lift: Float
    fileprivate let wrinkles: SIMD2<Float>
    private let bin: TrashBin
    private let origin: SIMD2<Float>
    private let tilt: Float
    /// The axis it tumbles around, and how far it has turned when it lands.
    private let axis: SIMD3<Float>
    private let turns: Float
    /// A slower roll on top, so the tumble wanders instead of spinning like a wheel.
    private let roll: Float
    private var elapsed: Float

    // The throw, solved so the paper passes through the middle of the mouth.
    private let mouth: SIMD2<Float>
    private let rest: SIMD2<Float>
    private let hop: Float
    private let gravity: Float
    /// Seconds until it reaches the mouth, until it hits the bottom, and when to fire the landing sound
    /// ahead of the current audio output device's latency (e.g. AirPods Bluetooth delay).
    private let arrival: Float
    private let landing: Float
    private let landSoundTime: Float
    /// How far behind the glass the bin stands. Far enough for the wad to fit through the mouth.
    private let distance: Float

    static let eye: Float = 900
    private static let rise: Float = 72
    /// The hand crushes it on the spot for a moment, then flicks it up.
    private static let windup: Float = 0.035
    /// How wide a wad looks once it is at the bin.
    private static let wad: Float = 48

    init(
        texture: MTLTexture, origin: CGPoint, size: CGSize, tilt: CGFloat, lift: CGFloat, index: Int,
        bin: TrashBin, seed: UInt64
    ) {
        self.texture = texture
        self.origin = SIMD2(origin)
        self.size = SIMD2(Float(size.width), Float(size.height))
        self.tilt = Float(tilt)
        self.lift = Float(lift)
        self.index = index
        self.bin = bin
        var random = SeededRandom(state: seed)
        sheet = PaperSheet(size: self.size, seed: seed)
        wrinkles = SIMD2(random.next(0...1), random.next(0...1))
        let side: Float = index.isMultiple(of: 2) ? 1 : -1
        // End over end, away from you, and a little sideways.
        axis = simd_normalize(SIMD3(-1, side * random.next(0.25...0.55), -side * random.next(0.1...0.3)))
        turns = random.next(1.25...1.55) * 2 * .pi
        roll = side * random.next(0.4...0.9)
        // A pile goes in one after the other, far enough apart to feel each catch.
        elapsed = -0.11 * Float(min(index, 2)) - 0.045 * Float(max(0, index - 2))

        // Later paper comes to rest on what is already there.
        let layer = CGFloat(min(index, 2))
        mouth = SIMD2(bin.place(0.5, TrashBin.Icon.mouth))
        rest = SIMD2(bin.place(0.5 + [0, 0.05, -0.05][index % 3], TrashBin.Icon.rest - 0.06 * layer))

        let fall = self.origin.y - mouth.y
        let peak = max(0, -fall) + Self.rise
        let flight = 0.33 + 0.0003 * max(0, fall)
        arrival = flight + Self.windup
        let pace = (2 * peak).squareRoot() + (2 * (peak + fall)).squareRoot()
        gravity = (pace / flight) * (pace / flight)
        hop = (2 * gravity * peak).squareRoot()
        landing = Self.windup + (hop + (hop * hop + 2 * gravity * (self.origin.y - rest.y)).squareRoot()) / gravity
        let audioLead = min(Float(TrashBin.Sound.outputLatency()), max(0, landing - 0.18))
        landSoundTime = landing - audioLead

        let width = PaperSheet.target * max(self.size.x, self.size.y)
        distance = simd_clamp(Self.eye * width / Self.wad - Self.eye, 900, 1300)
    }

    /// Every sheet is independent, so a pile takes no longer than one shot.
    static func step(_ papers: [Paper], by dt: Float) {
        papers.forEach { $0.elapsed += dt }
        nonisolated(unsafe) let work = papers.map { (sheet: $0.sheet, time: $0.time) }
        DispatchQueue.concurrentPerform(iterations: work.count) { @Sendable index in
            work[index].sheet.advance(to: work[index].time)
        }
    }

    fileprivate var time: Float { max(0, elapsed) }
    fileprivate var progress: Float { sheet.progress }
    fileprivate var hasStarted: Bool { elapsed >= 0 }
    fileprivate var hasLanded: Bool { elapsed >= landing }
    fileprivate var shouldPlayLand: Bool { elapsed >= landSoundTime }
    fileprivate var didPlayCrumple = false
    fileprivate var didPlayLand = false

    /// Seconds since it left the hand. Eases in, so the flick is quick but not a jump.
    private var airtime: Float {
        time - Self.windup * (1 - exp(-time / Self.windup))
    }

    /// Reaches 1 at the mouth.
    private var flight: Float {
        pow(min(1, airtime / (arrival - Self.windup)), 1.5)
    }

    /// How far into the screen it has flown.
    fileprivate var depth: Float {
        distance * flight + 120 * simd_smoothstep(arrival, landing, time)
    }

    /// Where it would be if the bin never moved.
    private var path: SIMD2<Float> {
        // Sideways it is done a little early, so it drops straight through the mouth.
        let across = simd_smoothstep(0, 0.94, time / arrival)
        let air = airtime
        var point = origin + SIMD2((mouth.x - origin.x) * across, hop * air - gravity * air * air / 2)
        if time > arrival { point.x += (rest.x - mouth.x) * simd_smoothstep(arrival, landing, time) }
        if time > landing {
            let since = time - landing
            point.y = rest.y + 3 * exp(-since * 20) * abs(sin(since * 28))
        }
        return point
    }

    /// From here on the front of the bin covers it. Its lowest point is then just level with the rim,
    /// so nothing changes on screen at that moment.
    fileprivate var isInside: Bool {
        guard time > arrival * 0.6 else { return false }
        let half = sheet.reach * Self.eye / (Self.eye + depth)
        return center.y - half < Float(bin.carry(bin.place(0, TrashBin.Icon.rimTop)).y)
    }

    /// On the canvas. Once inside, it moves with the bin.
    fileprivate var center: SIMD2<Float> {
        let point = path
        let held = simd_smoothstep(arrival - 0.02, landing, time)
        guard held > 0 else { return point }
        let carried = SIMD2(bin.carry(CGPoint(x: CGFloat(point.x), y: CGFloat(point.y))))
        return point + (carried - point) * held
    }

    /// The hand holds it at first, so the turn picks up as it is let go. The bin soon stops it.
    fileprivate var rotation: simd_quatf {
        func spin(_ time: Float) -> Float { time * time * time / (time * time + 0.026) }
        var turn = spin(min(time, landing)) / spin(landing)
        if time > landing { turn += 0.06 * (1 - exp((landing - time) * 40)) }
        let forward = SIMD3<Float>(0, 0, 1)
        return simd_quatf(angle: roll * turn, axis: forward)
            * simd_quatf(angle: turns * turn, axis: axis)
            * simd_quatf(angle: tilt, axis: forward)
    }

    fileprivate var reach: CGRect {
        let top = CGFloat(max(origin.y, mouth.y) + Self.rise + max(size.x, size.y) * 0.4)
        let half = CGFloat(simd_length(size) / 2)
        let bottom = min(0, CGFloat(rest.y))
        return CGRect(x: CGFloat(origin.x) - half, y: bottom, width: half * 2, height: top - bottom)
    }
}

extension SIMD2 where Scalar == Float {
    init(_ point: CGPoint) { self.init(Float(point.x), Float(point.y)) }
}

/// Turns the scene into pixels.
final class PaperRenderer {
    static let colorFormat = MTLPixelFormat.bgra8Unorm
    static let colorSpace = CGColorSpace(name: CGColorSpace.displayP3)
    private static let samples = 4
    private static let shadowSide = 512

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let paper, shade, shadow, bin: MTLRenderPipelineState
    private let writesDepth, ignoresDepth: MTLDepthStencilState
    private let wrinkles: MTLTexture
    private let shadowMap: MTLTexture
    private let icon: MTLTexture
    private let iconParts: MTLTexture
    private var color: MTLTexture?
    private var depth: MTLTexture?

    private struct Vertex {
        /// Relative to the middle of the wad. `w` is how open the spot is to light from around.
        var position: SIMD4<Float>
        var normal: SIMD4<Float>
        /// Distance to each side of the triangle, in points.
        var distances: SIMD4<Float>
        /// How sharply each side is folded.
        var folds: SIMD4<Float>
        /// Place on the flat sheet, in points from its middle.
        var place: SIMD4<Float>
    }

    private struct Uniforms {
        var view: SIMD2<Float>
        var center: SIMD2<Float>
        var size: SIMD2<Float>
        var fill: SIMD2<Float>
        var wrinkles: SIMD2<Float>
        var radius: Float
        var progress: Float
        var lift: Float
        var depth: Float
        var isInside: Float
        /// Corner and size of the bin, in the view.
        var bin: SIMD4<Float>
    }

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: Self.shaders, options: nil) else { return nil }
        self.device = device
        self.queue = queue

        func pipeline(_ name: String, blends: Bool) -> MTLRenderPipelineState? {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: name + "_vertex")
            descriptor.depthAttachmentPixelFormat = .depth32Float
            if blends {
                descriptor.fragmentFunction = library.makeFunction(name: name + "_fragment")
                descriptor.rasterSampleCount = Self.samples
                let attachment = descriptor.colorAttachments[0]!
                attachment.pixelFormat = Self.colorFormat
                attachment.isBlendingEnabled = true
                attachment.sourceRGBBlendFactor = .one
                attachment.sourceAlphaBlendFactor = .one
                attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
                attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            }
            return try? device.makeRenderPipelineState(descriptor: descriptor)
        }
        func depthState(writes: Bool) -> MTLDepthStencilState? {
            let descriptor = MTLDepthStencilDescriptor()
            descriptor.depthCompareFunction = writes ? .less : .always
            descriptor.isDepthWriteEnabled = writes
            return device.makeDepthStencilState(descriptor: descriptor)
        }
        let map = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .depth32Float, width: Self.shadowSide, height: Self.shadowSide, mipmapped: false
        )
        map.usage = [.renderTarget, .shaderRead]
        map.storageMode = .private

        guard let paper = pipeline("paper", blends: true), let shade = pipeline("shade", blends: true),
              let shadow = pipeline("shadow", blends: false), let bin = pipeline("bin", blends: true),
              let writes = depthState(writes: true), let ignores = depthState(writes: false),
              let wrinkles = Self.makeWrinkles(on: device), let shadowMap = device.makeTexture(descriptor: map),
              let image = TrashBin.Icon.load(),
              let icon = Self.makeTexture(from: image, on: device, queue: queue),
              let iconParts = Self.makeIconParts(from: image, on: device, queue: queue)
        else { return nil }
        self.paper = paper
        self.shade = shade
        self.shadow = shadow
        self.bin = bin
        self.icon = icon
        self.iconParts = iconParts
        writesDepth = writes
        ignoresDepth = ignores
        self.wrinkles = wrinkles
        self.shadowMap = shadowMap
    }

    /// Commands that draw everything into `target`. The caller commits them.
    ///
    /// Back to front: the inside of the bin, the paper in it, the front of the bin, the paper in the air.
    func draw(_ scene: TossScene, into target: MTLTexture, size: CGSize, isLeft: Bool) -> MTLCommandBuffer? {
        prepareTargets(width: target.width, height: target.height)
        guard let bin = scene.bin, let commands = queue.makeCommandBuffer(), let color, let depth else { return nil }

        let view = SIMD2(Float(size.width), Float(size.height))
        let frame = bin.frame
        // From the canvas to the view, which starts at the bottom of the screen.
        let shift = SIMD2(isLeft ? 0 : view.x, Float(scene.floor))
        let place = SIMD4(
            Float(frame.minX) + shift.x, Float(frame.minY) + shift.y, Float(frame.width), Float(frame.height)
        )
        // The first paper of a pile is in front of the others.
        let papers = scene.papers.sorted { $0.index > $1.index }
        let inside = papers.filter(\.isInside), flying = papers.filter { !$0.isInside }
        enum Layer { case back, front, paper(Paper) }
        let layers = [.back] + inside.map(Layer.paper) + [.front] + flying.map(Layer.paper)

        for (order, layer) in layers.enumerated() {
            var shot: (paper: Paper, vertices: MTLBuffer)?
            if case .paper(let paper) = layer {
                guard let vertices = makeVertices(for: paper) else { return nil }
                castShadow(vertices, count: paper.sheet.corners.count, in: commands)
                shot = (paper, vertices)
            }

            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = color
            pass.colorAttachments[0].resolveTexture = target
            pass.colorAttachments[0].loadAction = order == 0 ? .clear : .load
            pass.colorAttachments[0].storeAction = order == layers.count - 1 ? .multisampleResolve : .store
            pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            pass.depthAttachment.texture = depth
            pass.depthAttachment.loadAction = .clear
            pass.depthAttachment.storeAction = .dontCare
            pass.depthAttachment.clearDepth = 1
            guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return nil }

            if let (paper, vertices) = shot {
                draw(paper, vertices: vertices, view: view, shift: shift, bin: place, with: encoder)
            } else {
                var uniforms = Uniforms(
                    view: view, center: .zero, size: .zero, fill: .zero, wrinkles: .zero, radius: 0, progress: 0,
                    lift: 0, depth: 0, isInside: 0, bin: place
                )
                var isFront: Float = if case .front = layer { 1 } else { 0 }
                encoder.setRenderPipelineState(self.bin)
                encoder.setDepthStencilState(ignoresDepth)
                encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
                encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
                encoder.setFragmentBytes(&isFront, length: MemoryLayout<Float>.stride, index: 2)
                encoder.setFragmentTexture(icon, index: 0)
                encoder.setFragmentTexture(iconParts, index: 1)
                encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            }
            encoder.endEncoding()
        }
        return commands
    }

    /// Each paper casts shadows only on itself.
    private func castShadow(_ vertices: MTLBuffer, count: Int, in commands: MTLCommandBuffer) {
        let light = MTLRenderPassDescriptor()
        light.depthAttachment.texture = shadowMap
        light.depthAttachment.loadAction = .clear
        light.depthAttachment.storeAction = .store
        light.depthAttachment.clearDepth = 1
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: light) else { return }
        encoder.setRenderPipelineState(shadow)
        encoder.setDepthStencilState(writesDepth)
        encoder.setVertexBuffer(vertices, offset: 0, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: count)
        encoder.endEncoding()
    }

    private func draw(
        _ paper: Paper, vertices: MTLBuffer, view: SIMD2<Float>, shift: SIMD2<Float>, bin: SIMD4<Float>,
        with encoder: MTLRenderCommandEncoder
    ) {
        var uniforms = Uniforms(
            view: view, center: paper.center + shift,
            size: paper.size, fill: Self.fill(paper.texture, in: paper.size), wrinkles: paper.wrinkles,
            radius: Float(Metrics.cardRadius), progress: paper.progress, lift: paper.lift,
            depth: paper.depth, isInside: paper.isInside ? 1 : 0, bin: bin
        )
        encoder.setFrontFacing(.counterClockwise)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)

        encoder.setRenderPipelineState(shade)
        encoder.setDepthStencilState(ignoresDepth)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)

        encoder.setRenderPipelineState(self.paper)
        encoder.setDepthStencilState(writesDepth)
        encoder.setVertexBuffer(vertices, offset: 0, index: 0)
        encoder.setFragmentTexture(paper.texture, index: 0)
        encoder.setFragmentTexture(shadowMap, index: 1)
        encoder.setFragmentTexture(wrinkles, index: 2)
        encoder.setFragmentTexture(iconParts, index: 3)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: paper.sheet.corners.count)
    }

    private func prepareTargets(width: Int, height: Int) {
        guard color?.width != width || color?.height != height else { return }
        func target(_ format: MTLPixelFormat, _ storage: MTLStorageMode) -> MTLTexture? {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: format, width: width, height: height, mipmapped: false
            )
            descriptor.textureType = .type2DMultisample
            descriptor.sampleCount = Self.samples
            descriptor.usage = .renderTarget
            descriptor.storageMode = storage
            return device.makeTexture(descriptor: descriptor)
        }
        color = target(Self.colorFormat, .private)
        depth = target(.depth32Float, .memoryless)
    }

    /// The share of the picture that shows on a card, matching the card's own aspect fill.
    private static func fill(_ texture: MTLTexture, in size: SIMD2<Float>) -> SIMD2<Float> {
        let picture = Float(texture.width) / Float(texture.height)
        let card = size.x / size.y
        return picture > card ? SIMD2(card / picture, 1) : SIMD2(1, picture / card)
    }

    private func makeVertices(for paper: Paper) -> MTLBuffer? {
        let sheet = paper.sheet
        let corners = sheet.corners
        guard let buffer = device.makeBuffer(
            length: corners.count * MemoryLayout<Vertex>.stride, options: .storageModeShared
        ) else { return nil }
        let vertices = buffer.contents().bindMemory(to: Vertex.self, capacity: corners.count)

        sheet.measureFolds()
        let rotation = simd_float3x3(paper.rotation)
        let reach = max(1, sheet.reach), middle = sheet.middle
        let points = sheet.points.map { rotation * ($0 - middle) }
        // Longer for bigger triangles, so they count for more below.
        let faces = stride(from: 0, to: corners.count, by: 3).map { t in
            let a = points[Int(corners[t].point)]
            return simd_cross(points[Int(corners[t + 1].point)] - a, points[Int(corners[t + 2].point)] - a)
        }
        let directions = faces.map { simd_length($0) > 1e-6 ? simd_normalize($0) : SIMD3(0, 0, 1) }

        for index in corners.indices {
            let corner = corners[index]
            let point = Int(corner.point), face = index / 3, first = face * 3
            // Smooth across gentle bends, but not across a crease.
            var normal = SIMD3<Float>.zero
            for k in Int(sheet.fanOffsets[point])..<Int(sheet.fanOffsets[point + 1]) {
                let other = Int(sheet.fan[k])
                let likeness = simd_dot(directions[face], directions[other])
                normal += faces[other] * simd_smoothstep(0.72, 0.95, likeness)
            }
            var distances = SIMD4<Float>.zero
            distances[index - first] = corner.height
            func fold(_ k: Int) -> Float {
                let hinge = corners[first + k].hinge
                return hinge < 0 ? 0 : sheet.folds[Int(hinge)]
            }
            let place = sheet.rest[point]
            let openness = simd_length(points[point]) / reach
            vertices[index] = Vertex(
                position: SIMD4(points[point], openness), normal: SIMD4(simd_normalize(normal), 0),
                distances: distances, folds: SIMD4(fold(0), fold(1), fold(2), 0), place: SIMD4(place.x, place.y, 0, 0)
            )
        }
        return buffer
    }

    // MARK: - Textures

    func makeTexture(from image: CGImage) -> MTLTexture? {
        Self.makeTexture(from: image, on: device, queue: queue)
    }

    private static func makeTexture(
        from image: CGImage, on device: MTLDevice, queue: MTLCommandQueue
    ) -> MTLTexture? {
        let scale = min(1, 1024 / Double(max(image.width, image.height)))
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        guard let space = colorSpace, let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let data = context.data else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return makeTexture(
            on: device, queue: queue, .rgba8Unorm, width: width, height: height, bytes: data, rowBytes: width * 4
        )
    }

    /// Splits the icon by its own pixels, so the paper goes in exactly at the lip.
    /// Red is the front wall with its rim. Green is where paper in the bin may show.
    private static func makeIconParts(
        from image: CGImage, on device: MTLDevice, queue: MTLCommandQueue
    ) -> MTLTexture? {
        let side = 512
        guard let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue
        ), let data = context.data else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        let alpha = data.bindMemory(to: UInt8.self, capacity: side * side)
        func at(_ x: Int, _ y: Int) -> Float { Float(alpha[y * side + x]) }

        let mouth = Int(TrashBin.Icon.mouth * CGFloat(side)), base = TrashBin.Icon.base * CGFloat(side)
        // The rim is solid and the walls are not. Down from the mouth, the first solid row is the front lip.
        let solid: Float = 215
        let lips = (0..<side).map { x -> Float in
            for y in mouth..<(mouth + side / 8) where at(x, y) >= solid {
                let before = at(x, y - 1)
                return y == mouth ? Float(y) : Float(y) - (at(x, y) - solid) / max(1, at(x, y) - before)
            }
            return Float(mouth)
        }

        var parts = [UInt8](repeating: 0, count: side * side * 2)
        func share(_ value: Float) -> UInt8 { UInt8(simd_clamp(value, 0, 1) * 255) }
        for y in 0..<side {
            // A little inside the walls, and clear of the rounded base.
            let row = (0..<side).filter { at($0, y) > 100 }
            let left = Float(row.first ?? side) + 7, right = Float(row.last ?? 0) - 7
            for x in 0..<side {
                let spot = (y * side + x) * 2
                parts[spot] = share(Float(y) - lips[x] + 0.5)
                if y < mouth {
                    parts[spot + 1] = 255
                } else {
                    let room = min(Float(x) - left, right - Float(x), Float(base) - 9 - Float(y))
                    parts[spot + 1] = share(room / 2 + 0.5)
                }
            }
        }
        return makeTexture(
            on: device, queue: queue, .rg8Unorm, width: side, height: side, bytes: parts, rowBytes: side * 2
        )
    }

    private static func makeTexture(
        on device: MTLDevice, queue: MTLCommandQueue?, _ format: MTLPixelFormat,
        width: Int, height: Int, bytes: UnsafeRawPointer, rowBytes: Int
    ) -> MTLTexture? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: format, width: width, height: height, mipmapped: queue != nil
        )
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        texture.replace(
            region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: bytes, bytesPerRow: rowBytes
        )
        if let commands = queue?.makeCommandBuffer(), let encoder = commands.makeBlitCommandEncoder() {
            if texture.mipmapLevelCount > 1 { encoder.generateMipmaps(for: texture) }
            encoder.endEncoding()
            commands.commit()
        }
        return texture
    }

    /// Fine wrinkles as a tiling height map: small flat facets between random peaks, at two sizes.
    private static func makeWrinkles(on device: MTLDevice) -> MTLTexture? {
        let side = 256
        var heights = [Float](repeating: 0, count: side * side)
        var random = SeededRandom(state: 7)
        for (cells, amount) in [(9, Float(1)), (21, Float(0.42))] {
            var peaks: [(SIMD2<Float>, Float)] = []
            for j in 0..<cells {
                for i in 0..<cells {
                    let nudge = SIMD2(random.next(0.1...0.9), random.next(0.1...0.9))
                    peaks.append(((SIMD2(Float(i), Float(j)) + nudge) / Float(cells), random.next(-1...1)))
                }
            }
            func peak(_ i: Int, _ j: Int) -> (SIMD2<Float>, Float) {
                let (x, y) = ((i + cells) % cells, (j + cells) % cells)
                let found = peaks[y * cells + x]
                return (found.0 + SIMD2(Float(i - x), Float(j - y)) / Float(cells), found.1)
            }
            for y in 0..<side {
                for x in 0..<side {
                    let p = SIMD2(Float(x) + 0.5, Float(y) + 0.5) / Float(side)
                    let (i, j) = (Int(p.x * Float(cells)), Int(p.y * Float(cells)))
                    search: for b in (j - 2)...(j + 1) {
                        for a in (i - 2)...(i + 1) {
                            let quad = [peak(a, b), peak(a + 1, b), peak(a + 1, b + 1), peak(a, b + 1)]
                            for (q, r, s) in [(quad[0], quad[1], quad[2]), (quad[0], quad[2], quad[3])] {
                                let (u, v, w) = (r.0 - q.0, s.0 - q.0, p - q.0)
                                let area = u.x * v.y - u.y * v.x
                                guard abs(area) > 1e-7 else { continue }
                                let m = (w.x * v.y - w.y * v.x) / area, n = (u.x * w.y - u.y * w.x) / area
                                guard m >= 0, n >= 0, m + n <= 1 else { continue }
                                heights[y * side + x] += amount * (q.1 + (r.1 - q.1) * m + (s.1 - q.1) * n)
                                break search
                            }
                        }
                    }
                }
            }
        }
        return heights.withUnsafeBytes {
            makeTexture(
                on: device, queue: nil, .r32Float, width: side, height: side,
                bytes: $0.baseAddress!, rowBytes: side * 4
            )
        }
    }

    // MARK: - Shaders

    private static let shaders = """
    #include <metal_stdlib>
    using namespace metal;

    struct Vertex { float4 position, normal, distances, folds, place; };
    struct Uniforms {
        float2 view, center, size, fill, wrinkles;
        float radius, progress, lift, depth, isInside;
        float4 bin;
    };

    // A soft lamp up and to the left.
    constant float3 lamp = float3(-0.4435, 0.5747, 0.6878);
    constant float reach = 135.0;

    static float3 fromLamp(float3 p) {
        float3 right = normalize(cross(float3(0, 1, 0), lamp));
        float3 up = cross(lamp, right);
        return float3(dot(p, right) / reach, dot(p, up) / reach, 0.5 - dot(p, lamp) / (2.0 * reach));
    }

    vertex float4 shadow_vertex(const device Vertex* vertices [[buffer(0)]], uint id [[vertex_id]]) {
        return float4(fromLamp(vertices[id].position.xyz), 1);
    }

    struct Varying {
        float4 position [[position]];
        float3 point, normal, distances;
        float3 folds [[flat]];
        float2 place;
        float2 spot;
        float openness;
    };

    vertex Varying paper_vertex(
        const device Vertex* vertices [[buffer(0)]], constant Uniforms& u [[buffer(1)]], uint id [[vertex_id]]
    ) {
        Vertex v = vertices[id];
        // Farther into the screen is smaller.
        float near = 900.0 / (900.0 + u.depth - v.position.z);
        float2 spot = u.center + v.position.xy * near;
        Varying out;
        out.spot = spot;
        out.position = float4(spot / u.view * 2.0 - 1.0, 0.5 - v.position.z / 400.0, 1);
        out.point = v.position.xyz;
        out.normal = v.normal.xyz;
        out.distances = v.distances.xyz;
        out.folds = v.folds.xyz;
        out.place = v.place.xy;
        out.openness = v.position.w;
        return out;
    }

    static float roundedBox(float2 p, float2 half_size, float radius) {
        float2 q = abs(p) - half_size + radius;
        return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
    }

    struct Ink { float4 color [[color(0)]]; uint samples [[sample_mask]]; };

    fragment Ink paper_fragment(
        Varying in [[stage_in]], bool isPrint [[front_facing]], constant Uniforms& u [[buffer(1)]],
        texture2d<float> picture [[texture(0)]], depth2d<float> shadows [[texture(1)]],
        texture2d<float> wrinkles [[texture(2)]], texture2d<float> parts [[texture(3)]]
    ) {
        constexpr sampler smooth(filter::linear, mip_filter::linear, max_anisotropy(8), address::clamp_to_edge);
        constexpr sampler tiled(filter::linear, address::repeat);
        constexpr sampler compare(filter::linear, address::clamp_to_edge, compare_func::less_equal);

        // Straight sides end with the mesh. Only the corners need cutting.
        float edge = roundedBox(in.place, u.size * 0.5, u.radius);
        float2 beyond = abs(in.place) - u.size * 0.5 + u.radius;
        float inside = min(beyond.x, beyond.y) > 0 ? saturate(0.5 - edge / max(fwidth(edge), 1e-4)) : 1.0;
        // In the bin, the walls hold it in, and the frosted front lets only a hint of it through.
        float veil = 1.0;
        if (u.isInside > 0.5) {
            float2 at = (in.spot - u.bin.xy) / u.bin.zw;
            at.y = 1.0 - at.y;
            float2 part = parts.sample(smooth, at).rg;
            if (at.y < 0.0) part = float2(0, 1);
            inside *= part.g;
            veil = mix(1.0, 0.8, part.r);
        }

        // Soft corners cover some of the samples. Blending them would hide the paper behind, leaving a dark rim.
        uint covered = uint(round(inside * 4.0));
        if (covered == 0) discard_fragment();

        float side = isPrint ? 1.0 : -1.0;
        float worn = smoothstep(0.0, 0.7, u.progress);
        float3 N = normalize(in.normal) * side;

        // Fine wrinkles tilt the surface without moving it.
        float2 at = in.place / 118.0 + u.wrinkles;
        float2 dx = dfdx(at), dy = dfdy(at);
        float here = wrinkles.sample(tiled, at).r;
        float bx = wrinkles.sample(tiled, at + dx).r - here, by = wrinkles.sample(tiled, at + dy).r - here;
        float3 px = dfdx(in.point), py = dfdy(in.point);
        float3 r1 = cross(py, N), r2 = cross(N, px);
        float det = dot(px, r1);
        float3 slope = (bx * r1 + by * r2) * sign(det) * side;
        N = normalize(abs(det) * N - slope * 1.5 * worn + N * 1e-6);
        if (N.z < 0.02) N = normalize(float3(N.xy, 0.02));

        // Creases, seen from this side: ridges stand out, valleys sink in.
        float3 near = 1.0 - smoothstep(0.0, 1.0, in.distances / 1.1);
        float3 wide = 1.0 - smoothstep(0.0, 1.0, in.distances / 4.5);
        float3 folds = in.folds * side;
        float3 sharp = smoothstep(0.16, 0.6, abs(in.folds));
        float ridge = max3(near.x * sharp.x * step(0.0, folds.x), near.y * sharp.y * step(0.0, folds.y),
                           near.z * sharp.z * step(0.0, folds.z));
        float valley = max3(wide.x * sharp.x * step(folds.x, 0.0), wide.y * sharp.y * step(folds.y, 0.0),
                            wide.z * sharp.z * step(folds.z, 0.0));

        // The print, with clear parts turning to paper, and the bare back with a hint of print behind it.
        float4 ink = picture.sample(smooth, float2(0.5) + float2(in.place.x, -in.place.y) / u.size * u.fill);
        float3 stock = float3(0.955, 0.95, 0.935);
        float alpha = mix(ink.a, 1.0, worn);
        float3 base = ink.rgb + stock * (alpha - ink.a);
        // Worn ink along a ridge. Kept faint on dark prints, where it would look like cracked glass.
        float ink_light = dot(ink.rgb, float3(0.3, 0.6, 0.1));
        base = mix(base, stock * alpha, ridge * mix(0.07, 0.4, ink_light) * worn);
        if (!isPrint) base = mix(stock, stock * ink.rgb, 0.07) * alpha;

        // Shadows the wad casts on itself.
        float3 seen = fromLamp(in.point + N * 1.6);
        float2 spot = float2(seen.x * 0.5 + 0.5, 0.5 - seen.y * 0.5);
        float lit = 0;
        for (int y = -2; y <= 2; y++) {
            for (int x = -2; x <= 2; x++) {
                lit += shadows.sample_compare(compare, spot + float2(x, y) * 1.7 / 512.0, seen.z - 0.006);
            }
        }
        lit = mix(1.0, 0.12 + 0.88 * lit / 25.0, worn);

        // Flat paper facing the screen comes out exactly as bright as the card it replaces.
        float open = mix(1.0, mix(0.64, 1.0, smoothstep(0.3, 0.9, in.openness)), worn);
        open *= 1.0 - valley * 0.32 * worn;
        float sky = 0.62 * (1.0 + 0.16 * N.y) * mix(0.86, 1.0, N.z);
        float key = 0.38 * max(dot(N, lamp), 0.0) / lamp.z;
        float shine = pow(max(dot(N, normalize(lamp + float3(0, 0, 1))), 0.0), 34.0);
        float flatShine = pow(normalize(lamp + float3(0, 0, 1)).z, 34.0);
        float light = sky * open + key * lit * mix(1.0, open, 0.35);
        // White paper passes light on from fold to fold, so shade never gets sooty.
        light = light < 1.0 ? mix(light, 1.0, 0.38) : light;
        // Comes in with the first bend instead of all at once.
        float settled = smoothstep(0.0, 0.3, u.progress);
        light = mix(1.0, light * 0.91, settled);
        // The gloss of the print shows on dark pictures, where shade alone would not.
        float dark = 1.0 - dot(base, float3(0.3, 0.6, 0.1));
        float3 color = base * light;
        float facing = max(dot(N, normalize(lamp + float3(0, 0, 1))), 0.0);
        if (isPrint) color += 0.17 * pow(facing, 9.0) * lit * open * dark * settled * alpha;
        color += max(0.0, shine - flatShine) * lit * worn * (isPrint ? 0.10 + 0.16 * dark : 0.03);
        return { float4(min(color, alpha), alpha) * veil, (1u << covered) - 1u };
    }

    struct Bin { float4 position [[position]]; float2 at; };

    vertex Bin bin_vertex(constant Uniforms& u [[buffer(1)]], uint id [[vertex_id]]) {
        float2 corner = float2(id & 1, id >> 1);
        Bin out;
        out.at = float2(corner.x, 1.0 - corner.y);
        out.position = float4((u.bin.xy + corner * u.bin.zw) / u.view * 2.0 - 1.0, 0.5, 1);
        return out;
    }

    // Back and front add up to the whole icon, so an empty bin looks just like the one in the Dock.
    // They meet under the solid rim, where a little overlap hides the seam.
    fragment float4 bin_fragment(
        Bin in [[stage_in]], constant Uniforms& u [[buffer(1)]], constant float& isFront [[buffer(2)]],
        texture2d<float> icon [[texture(0)]], texture2d<float> parts [[texture(1)]]
    ) {
        constexpr sampler smooth(filter::linear, mip_filter::linear, max_anisotropy(8), address::clamp_to_edge);
        float front = parts.sample(smooth, in.at).r;
        return icon.sample(smooth, in.at) * (isFront > 0.5 ? front : 1.0 - smoothstep(0.9, 1.0, front));
    }

    // The soft shadow the card had on the desktop. It fades as the paper comes away.
    struct Shade { float4 position [[position]]; float2 place; };

    vertex Shade shade_vertex(constant Uniforms& u [[buffer(1)]], uint id [[vertex_id]]) {
        float2 corner = float2(id & 1, id >> 1) * 2.0 - 1.0;
        Shade out;
        out.place = corner * (u.size * 0.5 + 24.0);
        out.position = float4((u.center + out.place + float2(0, -2)) / u.view * 2.0 - 1.0, 0.99, 1);
        return out;
    }

    fragment float4 shade_fragment(Shade in [[stage_in]], constant Uniforms& u [[buffer(1)]]) {
        float edge = roundedBox(in.place, u.size * 0.5, u.radius);
        float fade = saturate(1.0 - u.progress * 3.0);
        return float4(0, 0, 0, 0.2 * u.lift * fade * smoothstep(15.0, -15.0, edge));
    }
    """
}
