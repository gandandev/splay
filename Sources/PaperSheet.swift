import simd

/// A sheet of paper being crushed by a hand.
///
/// The sheet is a net of points whose edges cannot stretch, which is what makes paper buckle into
/// flat facets instead of denting like rubber. Bending resists up to a point and then gives way for good,
/// so folds gather into sharp creases and stay there. The hand is a lumpy ball that closes around it.
///
/// Steps have a fixed length, so the same seed gives the same wad at any frame rate.
nonisolated final class PaperSheet {
    /// Seconds from flat to fully crumpled.
    static let duration: Float = 0.24

    struct Corner {
        /// Point index and distance to the opposite side, in points.
        var point: Int32
        var height: Float
        /// The hinge along the opposite side, or -1 on the border.
        var hinge: Int32
    }

    let count: Int
    /// Three per triangle.
    let corners: [Corner]
    let rest: [SIMD2<Float>]
    private(set) var points: [SIMD3<Float>]
    /// How sharply each hinge is folded: positive toward the print, negative toward the back.
    private(set) var folds: [Float]
    /// Triangles around each point, as a flat list with offsets.
    let fanOffsets: [Int32]
    let fan: [Int32]

    private struct Edge { var a, b: Int32; var length: Float }
    private struct Hinge { var a, b, c, d: Int32; var weights: SIMD4<Float>; var limit, gain, length: Float }

    private static let step: Float = 1 / 1200
    private static let cell: Float = 5.2
    /// How big the wad ends up, next to the longer side of the sheet.
    static let target: Float = 0.57
    /// Seconds until the hand has a full grip. Paper gives slowly at first.
    private static let onset: Float = 0.07
    /// How thick the closed hand is from front to back, next to its width.
    private static let flatness: Float = 0.68
    /// Two layers never get closer than this.
    private static let thickness: Float = 4.0

    private var edges: [Edge] = []
    private var hinges: [Hinge] = []
    private var worn: [Bool]
    private var velocity: [SIMD3<Float>]
    private var previous: [SIMD3<Float>]
    private var elapsed: Float = 0
    private var steps = 0
    private let openRadius: Float
    private let closedRadius: Float
    private let longSide: Float
    /// How each spot is nudged out of the plane as the hand takes hold.
    private var nudges: [Float]
    /// The outline of the hand: an oval that leans toward the shape of the sheet, with a few waves in it.
    private let oval: SIMD2<Float>
    private var bulges: [(count: Float, phase: Float, size: Float)] = []
    private var lumps: [(direction: SIMD3<Float>, size: Float)] = []

    private static let gridSide = 72
    private var heads: [Int32]
    private var links: [Int32]
    private var homes: [Int]

    var progress: Float { min(1, elapsed / Self.duration) }

    init(size: SIMD2<Float>, seed: UInt64) {
        var random = SeededRandom(state: seed)
        let columns = max(8, Int((size.x / Self.cell).rounded()))
        let rows = max(8, Int((size.y / Self.cell).rounded()))
        let pitch = SIMD2<Float>(size.x / Float(columns), size.y / Float(rows))
        let across = columns + 1

        // Nudged off the grid, so creases do not run along rows and columns.
        var rest: [SIMD2<Float>] = []
        for j in 0...rows {
            for i in 0...columns {
                var p = SIMD2<Float>(Float(i), Float(j)) * pitch - size / 2
                if i > 0, i < columns { p.x += random.next(-0.27...0.27) * pitch.x }
                if j > 0, j < rows { p.y += random.next(-0.27...0.27) * pitch.y }
                rest.append(p)
            }
        }

        var triangles: [SIMD3<Int32>] = []
        for j in 0..<rows {
            for i in 0..<columns {
                let a = Int32(j * across + i), b = a + 1, c = a + Int32(across), d = c + 1
                // The shorter diagonal keeps triangles well shaped.
                if simd_distance(rest[Int(a)], rest[Int(d)]) < simd_distance(rest[Int(b)], rest[Int(c)]) {
                    triangles += [SIMD3(a, b, d), SIMD3(a, d, c)]
                } else {
                    triangles += [SIMD3(a, b, c), SIMD3(b, d, c)]
                }
            }
        }

        var sides: [UInt64: (edge: Int, triangle: Int, corner: Int)] = [:]
        var corners = [Corner](repeating: Corner(point: 0, height: 0, hinge: -1), count: triangles.count * 3)
        func cotangent(_ apex: SIMD2<Float>, _ p: SIMD2<Float>, _ q: SIMD2<Float>) -> Float {
            let u = p - apex, v = q - apex
            return simd_dot(u, v) / max(1e-4, abs(u.x * v.y - u.y * v.x))
        }
        for (t, triangle) in triangles.enumerated() {
            for k in 0..<3 {
                let apex = triangle[k], a = triangle[(k + 1) % 3], b = triangle[(k + 2) % 3]
                let (p, q, o) = (rest[Int(a)], rest[Int(b)], rest[Int(apex)])
                let length = simd_distance(p, q)
                let area = abs((p.x - o.x) * (q.y - o.y) - (p.y - o.y) * (q.x - o.x))
                corners[t * 3 + k].point = apex
                corners[t * 3 + k].height = area / length
                let key = UInt64(min(a, b)) << 32 | UInt64(max(a, b))
                guard let other = sides[key] else {
                    sides[key] = (edges.count, t, k)
                    edges.append(Edge(a: a, b: b, length: length))
                    continue
                }
                // Bending along a shared side, after Bergou et al., "A Quadratic Bending Model".
                let far = triangles[other.triangle][other.corner]
                let f = rest[Int(far)]
                let (c1, c2) = (cotangent(p, q, o), cotangent(p, q, f))
                let (c3, c4) = (cotangent(q, p, o), cotangent(q, p, f))
                let weights = SIMD4<Float>(c3 + c4, c1 + c2, -c1 - c3, -c2 - c4)
                corners[t * 3 + k].hinge = Int32(hinges.count)
                corners[other.triangle * 3 + other.corner].hinge = Int32(hinges.count)
                hinges.append(Hinge(
                    a: a, b: b, c: apex, d: far, weights: weights,
                    limit: 2 * length * sin(random.next(0.10...0.2) / 2),
                    gain: 1 / simd_length_squared(weights), length: length
                ))
            }
        }

        var offsets = [Int32](repeating: 0, count: rest.count + 1)
        for corner in corners { offsets[Int(corner.point) + 1] += 1 }
        for i in 1..<offsets.count { offsets[i] += offsets[i - 1] }
        var fill = offsets
        var fan = [Int32](repeating: 0, count: corners.count)
        for (index, corner) in corners.enumerated() {
            fan[Int(fill[Int(corner.point)])] = Int32(index / 3)
            fill[Int(corner.point)] += 1
        }

        count = rest.count
        self.corners = corners
        self.rest = rest
        self.fan = fan
        fanOffsets = offsets
        points = rest.map { SIMD3($0.x, $0.y, 0) }
        previous = points
        folds = [Float](repeating: 0, count: hinges.count)
        worn = [Bool](repeating: false, count: hinges.count)
        heads = [Int32](repeating: -1, count: Self.gridSide * Self.gridSide * Self.gridSide)
        links = [Int32](repeating: -1, count: rest.count)
        homes = [Int](repeating: 0, count: rest.count)

        let openRadius = simd_length(size) / 2 * 1.02
        self.openRadius = openRadius
        longSide = max(size.x, size.y)
        oval = SIMD2(pow(size.x / longSide, 0.4), pow(size.y / longSide, 0.4))
        // A little roomier than the target, because the fingers dent it.
        closedRadius = longSide * Self.target * 0.59

        // Uneven fingers: the paper starts to give in a few places at once.
        var waves: [(SIMD2<Float>, Float, Float)] = []
        for k in 0..<12 {
            let angle = random.next(0...(2 * .pi))
            let length = random.next(0.26...0.85) * openRadius
            waves.append((
                SIMD2(cos(angle), sin(angle)) * 2 * .pi / length, random.next(0...(2 * .pi)),
                random.next(180...330) * (k == 0 ? 1.4 : 1)
            ))
        }
        velocity = [SIMD3<Float>](repeating: .zero, count: rest.count)
        nudges = rest.map { p in
            // The rim folds back, which leaves most of the print on the outside.
            let rim = simd_length_squared(p) / (openRadius * openRadius)
            return waves.reduce(170 - 560 * rim) { $0 + sin(simd_dot(p, $1.0) + $1.1) * $1.2 }
        }
        for (count, size) in [(Float(2), Float(0.06)), (3, 0.07), (5, 0.05), (7, 0.03)] {
            bulges.append((count, random.next(0...(2 * .pi)), size * random.next(0.6...1.3)))
        }
        for _ in 0..<14 {
            let direction = SIMD3<Float>(random.next(-1...1), random.next(-1...1), random.next(-1...1))
            lumps.append((simd_normalize(direction + SIMD3(0, 0, 0.01)), random.next(-0.15...0)))
        }
    }

    /// Runs the crush up to `time` seconds after it began.
    func advance(to time: Float) {
        while elapsed + Self.step <= min(time, Self.duration) { tick() }
        if time >= Self.duration, elapsed < Self.duration { tick(); elapsed = Self.duration }
    }

    private func tick() {
        let dt = Self.step
        elapsed += dt
        steps += 1
        let t = min(1, elapsed / Self.duration)
        // Closing leads and the pull follows, which keeps the outline round instead of star-shaped.
        let radius = openRadius + (closedRadius - openRadius) * simd_smoothstep(0, 0.7, t)
        let wanted = 1 + (Self.target - 1) * simd_smoothstep(0.08, 0.9, t)
        let tuck = 0.08 * simd_smoothstep(0.3, 0.7, t)
        // The hand is smooth while open and gets lumpier as it closes.
        let unevenness = t
        let shape = simd_smoothstep(0.05, 0.4, t)
        let outline = simd_mix(SIMD2<Float>(1, 1), oval, SIMD2(shape, shape))

        points.withUnsafeMutableBufferPointer { points in
            velocity.withUnsafeMutableBufferPointer { velocity in
                previous.withUnsafeMutableBufferPointer { previous in
                    if elapsed < Self.onset {
                        let u = elapsed / Self.onset
                        let push = 6 * u * (1 - u) * dt / Self.onset
                        for i in 0..<count { velocity[i].z += nudges[i] * push }
                    }

                    // The hand holds still at the end, so the paper comes to rest instead of freezing mid-move.
                    let drag = exp(-(30 + 100 * simd_smoothstep(0.6, 0.9, t)) * dt)
                    for i in 0..<count {
                        previous[i] = points[i]
                        points[i] += velocity[i] * dt * drag
                    }

                    // The palm drags the whole sheet inward, so it buckles everywhere and not only at the rim.
                    // It feels how big the paper still is: it squeezes harder when behind, and lets the paper
                    // spring open a little when it went too far. That is why every wad ends up about as big.
                    var low = points[0], high = points[0], spread = SIMD3<Float>.zero
                    for i in 0..<count {
                        low = simd_min(low, points[i])
                        high = simd_max(high, points[i])
                    }
                    let middle = (low + high) / 2
                    for i in 0..<count {
                        let away = points[i] - middle
                        spread += away * away
                    }
                    spread = (spread / Float(count)).squareRoot()
                    spread = simd_max(spread, SIMD3(repeating: simd_reduce_max(spread) * 0.4))
                    let span = max(high.x - low.x, high.y - low.y) / longSide
                    let gather = simd_clamp((span - wanted) * 0.2, -0.012, 0.009)
                    for i in 0..<count {
                        let away = points[i] - middle
                        // Whatever sticks out of the wad gets tucked in harder.
                        let stray = max(0, simd_length(away / spread) - 2.05) * tuck
                        // Moved, not thrown: it adds no speed.
                        let pull = away * -(SIMD3(gather, gather, 0) + stray)
                        points[i] += pull
                        previous[i] += pull
                    }

                    for edge in edges {
                        let (a, b) = (Int(edge.a), Int(edge.b))
                        let d = points[b] - points[a]
                        let length = simd_length(d)
                        guard length > 1e-5 else { continue }
                        let push = d * (0.5 * (length - edge.length) / length)
                        points[a] += push
                        points[b] -= push
                    }

                    for i in hinges.indices {
                        let h = hinges[i]
                        let (a, b, c, d) = (Int(h.a), Int(h.b), Int(h.c), Int(h.d))
                        let bend = points[a] * h.weights.x + points[b] * h.weights.y
                            + points[c] * h.weights.z + points[d] * h.weights.w
                        let size = simd_length(bend)
                        guard size > 1e-5 else { continue }
                        if size > h.limit * 2.2 { worn[i] = true }
                        // Past the limit it pushes back no harder, and once creased it hardly does at all.
                        let hold = min(1, h.limit / size) * (worn[i] ? 0.16 : 0.62) * h.gain
                        points[a] -= bend * (hold * h.weights.x)
                        points[b] -= bend * (hold * h.weights.y)
                        points[c] -= bend * (hold * h.weights.z)
                        points[d] -= bend * (hold * h.weights.w)
                    }

                    if steps.isMultiple(of: 2) { separate(points) }

                    for i in 0..<count {
                        let squash = SIMD3<Float>(1 / outline.x, 1 / outline.y, 1 / Self.flatness)
                        let distance = simd_length(points[i] * squash)
                        guard distance > radius * 0.6 else { continue }
                        let direction = points[i] * squash / distance
                        var limit: Float = 1
                        for lump in lumps {
                            let facing = simd_dot(direction, lump.direction)
                            limit += lump.size * unevenness * simd_smoothstep(0.55, 1, facing)
                        }
                        if shape > 0 {
                            let angle = atan2(direction.y, direction.x)
                            let edge = shape * (1 - direction.z * direction.z)
                            for bulge in bulges { limit += edge * bulge.size * cos(bulge.count * angle + bulge.phase) }
                        }
                        limit = max(0.45, limit) * radius
                        if distance > limit { points[i] *= limit / distance }
                    }

                    for i in 0..<count { velocity[i] = (points[i] - previous[i]) / dt }
                }
            }
        }
    }

    /// Keeps layers from passing through each other.
    private func separate(_ points: UnsafeMutableBufferPointer<SIMD3<Float>>) {
        let side = Self.gridSide
        let reach = Self.thickness
        let half = Float(side) / 2
        heads.withUnsafeMutableBufferPointer { heads in
            links.withUnsafeMutableBufferPointer { links in
                rest.withUnsafeBufferPointer { rest in
                    @inline(__always) func slot(_ p: SIMD3<Float>) -> SIMD3<Int32> {
                        SIMD3<Int32>(simd_clamp(p / reach + half, .init(repeating: 1), .init(repeating: Float(side - 2))))
                    }
                    @inline(__always) func index(_ s: SIMD3<Int32>) -> Int {
                        (Int(s.z) * side + Int(s.y)) * side + Int(s.x)
                    }
                    for i in 0..<count {
                        let s = slot(points[i])
                        // Checks only points already filed, so each pair comes up once.
                        for z in -1...1 {
                            for y in -1...1 {
                                let row = ((Int(s.z) + z) * side + Int(s.y) + y) * side + Int(s.x)
                                for x in -1...1 {
                                    var j = Int(heads[row + x])
                                    while j >= 0 {
                                        let d = points[i] - points[j]
                                        let squared = simd_length_squared(d)
                                        if squared < reach * reach, squared > 1e-6,
                                           simd_distance_squared(rest[i], rest[j]) > reach * reach * 4 {
                                            let distance = squared.squareRoot()
                                            let push = d * (0.4 * (reach - distance) / distance)
                                            points[i] += push
                                            points[j] -= push
                                        }
                                        j = Int(links[j])
                                    }
                                }
                            }
                        }
                        let home = index(s)
                        links[i] = heads[home]
                        heads[home] = Int32(i)
                        homes[i] = home
                    }
                    for home in homes { heads[home] = -1 }
                }
            }
        }
    }

    /// The middle of the wad, and the farthest any of it is from there.
    var middle: SIMD3<Float> {
        var low = points[0], high = points[0]
        for point in points { (low, high) = (simd_min(low, point), simd_max(high, point)) }
        return (low + high) / 2
    }

    var reach: Float {
        let middle = middle
        return points.reduce(0) { max($0, simd_distance($1, middle)) }
    }

    /// Reads off how sharply every hinge is folded, for drawing.
    func measureFolds() {
        for (i, h) in hinges.enumerated() {
            let (a, b) = (points[Int(h.a)], points[Int(h.b)])
            let (c, d) = (points[Int(h.c)], points[Int(h.d)])
            let bend = a * h.weights.x + b * h.weights.y + c * h.weights.z + d * h.weights.w
            let normal = simd_cross(b - a, c - a) + simd_cross(d - a, b - a)
            let sharpness = min(1, simd_length(bend) / (2 * h.length))
            folds[i] = simd_dot(bend, normal) >= 0 ? sharpness : -sharpness
        }
    }
}

nonisolated struct SeededRandom {
    var state: UInt64

    mutating func next(_ range: ClosedRange<Float>) -> Float {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return range.lowerBound + (range.upperBound - range.lowerBound) * Float(z >> 40) / Float(1 << 24)
    }
}
