import Foundation

// Corner components: a "_corner.*" glyph whose first path replaces a node of
// the host path (a serif, an ink trap), fitted to the strokes either side.
// Glyphs stores them as layer hints of type Corner.
//
// Ported from glyphsLib 6.16.2, `glyphsLib/filters/cornerComponents.py`,
// Licensed under the Apache License, Version 2.0
// (LICENSES/Apache-2.0.txt). Modified: Swift port working on the model's
// node lists (Glyphs node order) instead of UFO contours; node identity kept
// with tags. Same fitting rules, so fontmake and the native exporter place
// corners the same way.

extension FontDocument {

    /// The layer's paths with its corner components applied (open corners are
    /// erased first, as Glyphs does), or nil when the layer has none that apply.
    public func pathsApplyingCorners(of layer: Layer) -> [OutlinePath]? {
        let hints = (layer.extra["hints"]?.array ?? []).compactMap(\.dict)
            .filter { ($0["type"]?.text ?? "").uppercased() == "CORNER" }
        guard !hints.isEmpty, !layer.paths.isEmpty else { return nil }
        let masterID = layer.associatedMasterId ?? layer.layerId

        var work = CornerWork(paths: layer.paths)
        var todo: [CornerApplier] = []
        var used = Set<[Int]>()
        for hint in hints {
            let origin = Self.numbers(hint["origin"])
            guard origin.count == 2, let name = hint["name"]?.text,
                  let p = layer.pathIndex(forShape: Int(origin[0])) else { continue }
            let path = work.paths[p]
            guard !path.nodes.isEmpty else { continue }
            let n = Int(origin[1]) % path.nodes.count
            // Glyphs ignores a corner on an off-curve point, and a second corner on a node.
            guard n >= 0, path.nodes[n].type.isOnCurve, used.insert([p, n]).inserted,
                  let cornerLayer = glyph(named: name)?.layer(for: masterID),
                  let cornerPath = cornerLayer.paths.first else { continue }
            func anchor(_ name: String) -> CornerApplier.P? {
                cornerLayer.anchors.first { $0.name == name }.map { ($0.x, $0.y) }
            }
            let scale = Self.numbers(hint["scale"])
            todo.append(CornerApplier(
                alignment: Int(hint["options"]?.text.flatMap(Double.init) ?? 0),
                scale: scale.count == 2 ? (scale[0], scale[1]) : nil,
                corner: cornerPath.nodes, others: Array(cornerLayer.paths.dropFirst()),
                pathIndex: p, target: work.tag(path: p, node: n),
                origin: anchor("origin") ?? (0, 0), left: anchor("left"), right: anchor("right")))
        }
        guard !todo.isEmpty else { return nil }
        work.eraseOpenCorners()
        for var corner in todo where work.index(of: corner.target, in: corner.pathIndex) != nil {
            corner.apply(to: &work)
        }
        return work.paths
    }

    /// Numbers in a plist value: an array, or text such as "(1, 2)" or "{1, 2}".
    static func numbers(_ value: PlistValue?) -> [Double] {
        if let array = value?.array { return array.compactMap { $0.text.flatMap(Double.init) } }
        guard let text = value?.text else { return [] }
        return text.split(whereSeparator: { !"-0123456789.eE".contains($0) }).compactMap { Double($0) }
    }
}

/// The host glyph's paths while corners go on, with a tag per node so a
/// target node can be found again after earlier corners changed its path.
struct CornerWork {
    var paths: [OutlinePath]
    var tags: [[Int?]]
    private var nextTag = 0

    init(paths: [OutlinePath]) {
        self.paths = paths
        tags = paths.map { Array(repeating: nil, count: $0.nodes.count) }
    }

    mutating func tag(path: Int, node: Int) -> Int {
        if let tag = tags[path][node] { return tag }
        nextTag += 1
        tags[path][node] = nextTag
        return nextTag
    }

    func index(of tag: Int, in path: Int) -> Int? { tags[path].firstIndex(of: tag) }

    /// Erases open corners in closed paths; a tagged node keeps its tag when a
    /// node is still at its place, and loses it when the erasing removed it.
    mutating func eraseOpenCorners() {
        for p in paths.indices where paths[p].closed {
            let erased = paths[p].erasingOpenCorners()
            guard erased != paths[p] else { continue }
            var newTags: [Int?] = Array(repeating: nil, count: erased.nodes.count)
            for (i, tag) in tags[p].enumerated() {
                guard let tag else { continue }
                let old = paths[p].nodes[i]
                if let j = erased.nodes.indices.first(where: {
                    newTags[$0] == nil && erased.nodes[$0].type.isOnCurve && erased.nodes[$0].point == old.point
                }) {
                    newTags[j] = tag
                }
            }
            paths[p] = erased
            tags[p] = newTags
        }
    }
}

struct CornerApplier {
    typealias P = (x: Double, y: Double)

    var alignment: Int // 0 outstroke ("left"), 1 instroke ("right"), 2 middle, 4 unaligned
    var scale: (Double, Double)?
    var corner: [Node]
    var others: [OutlinePath]
    var pathIndex: Int
    var target: Int
    var origin: P
    var left: P?
    var right: P?

    private var flipped = false
    private var mirror: CornerAffine?
    private var axes: [P] = [(1, 0), (0, 1)]
    private var sign = 1.0
    private var ends: (P, P) = ((0, 0), (0, 0))

    init(alignment: Int, scale: (Double, Double)?, corner: [Node], others: [OutlinePath], pathIndex: Int,
         target: Int, origin: P, left: P?, right: P?) {
        self.alignment = alignment
        self.scale = scale
        self.corner = corner
        self.others = others
        self.pathIndex = pathIndex
        self.target = target
        self.origin = origin
        self.left = left
        self.right = right
    }

    private var first: P { (corner[0].x, corner[0].y) }
    private var last: P { (corner[corner.count - 1].x, corner[corner.count - 1].y) }

    /// Moves every corner point (main and other paths).
    private mutating func transformAll(_ t: CornerAffine) {
        for i in corner.indices { (corner[i].x, corner[i].y) = t.apply((corner[i].x, corner[i].y)) }
        for p in others.indices {
            for i in others[p].nodes.indices {
                (others[p].nodes[i].x, others[p].nodes[i].y) = t.apply((others[p].nodes[i].x, others[p].nodes[i].y))
            }
        }
    }

    mutating func apply(to work: inout CornerWork) {
        guard corner.count >= 2, var targetIx = work.index(of: target, in: pathIndex) else { return }
        let path = work.paths[pathIndex].nodes

        // Align everything to the "origin" anchor.
        transformAll(CornerAffine().translate(-origin.x, -origin.y))
        left = left.map { ($0.x - origin.x, $0.y - origin.y) }
        right = right.map { ($0.x - origin.x, $0.y - origin.y) }

        // A negative scale on one axis flips the corner: it runs backwards and
        // its left and right anchors trade places.
        if let scale {
            flipped = scale.0 * scale.1 < 0
            let s = CornerAffine().scale(scale.0, scale.1)
            transformAll(s)
            left = left.map(s.apply)
            right = right.map(s.apply)
        }
        if flipped {
            corner = OutlinePath(closed: false, nodes: corner).reversed().nodes
            others = others.map { $0.reversed() }
            swap(&left, &right)
        }

        let node: P = (path[targetIx].x, path[targetIx].y)
        let strokes = [Array(Self.previousSegment(path, targetIx).map { (path[$0].x, path[$0].y) }.reversed()),
                       Self.nextSegment(path, targetIx).map { (path[$0].x, path[$0].y) }]
        var directions = [Self.aimAlong(strokes[0], hypot(first.x, first.y)),
                          Self.aimAlong(strokes[1], hypot(last.x, last.y))]
        let l = left ?? first, r = right ?? last

        // A corner turning the other way from its host is mirrored to fit
        // (unaligned ones turn their ends the other way instead).
        var hostTurn = Self.cross(directions[0], directions[1])
        if hostTurn == 0 && Self.dot(directions[0], directions[1]) < 0 { hostTurn = 1 }
        var cornerTurn = Self.cross(l, r)
        if Self.isZero(l) || Self.isZero(r) { cornerTurn = -1 }
        var turnsOtherWay = hostTurn * cornerTurn < 0
        if turnsOtherWay && alignment != 4 {
            mirrorPaths()
            turnsOtherWay = false
        }
        sign = turnsOtherWay ? -1 : 1
        ends = (left ?? first, right ?? last)

        // Each end aims again, as far along its stroke as fitting would leave it.
        var reach = [0.0, 0.0]
        for index in 0..<2 {
            let fit = endFit(index, directions, aiming: true) ?? CornerAffine()
            let end = fit.apply(index == 0 ? first : last)
            reach[index] = hypot(end.x, end.y)
            directions[index] = Self.aimAlong(strokes[index], reach[index])
        }

        let rotation = self.rotation(directions)
        for index in 0..<2 {
            guard let fit = endFit(index, directions) else { continue }
            for i in endPoints(index) { (corner[i].x, corner[i].y) = fit.apply((corner[i].x, corner[i].y)) }
        }

        let cuts = [hypot(first.x, first.y), hypot(last.x, last.y)]
        let pastEnd = [strokes[0].count == 4 && max(reach[0], cuts[0]) >= Self.cubicLength(strokes[0]),
                       strokes[1].count == 4 && reach[1] >= Self.cubicLength(strokes[1])]

        // An end with no vector does not slide the corner along its stroke.
        place(node, rotation, Self.isZero(ends.0) ? (0, 0) : directions[0], Self.isZero(ends.1) ? (0, 0) : directions[1])

        let originalOutstroke = strokes[1]
        var nodes = work.paths[pathIndex].nodes
        var tags = work.tags[pathIndex]
        Self.splitInstroke(&nodes, targetIx, first, cuts[0], straight: pastEnd[0])
        let inserted = corner.dropFirst().map { n -> Node in
            Node(x: Self.round(n.x), y: Self.round(n.y), type: n.type, smooth: n.smooth)
        }
        nodes.insert(contentsOf: inserted, at: targetIx + 1)
        tags.insert(contentsOf: Array(repeating: nil, count: inserted.count), at: targetIx + 1)
        if !pastEnd[1] {
            targetIx = (targetIx + corner.count - 1) % nodes.count
            Self.fixOutstroke(&nodes, targetIx, originalOutstroke, cuts[1])
        }
        work.paths[pathIndex].nodes = nodes
        work.tags[pathIndex] = tags

        // Other paths of the corner glyph are copied in as they are.
        for var other in others {
            for i in other.nodes.indices {
                other.nodes[i].x = Self.round(other.nodes[i].x)
                other.nodes[i].y = Self.round(other.nodes[i].y)
            }
            work.paths.append(other)
            work.tags.append(Array(repeating: nil, count: other.nodes.count))
        }
    }

    // MARK: - Fitting

    /// Reflects across the line from the origin to the first node; paths keep their direction.
    private mutating func mirrorPaths() {
        let angle = atan2(first.y, first.x)
        let m = CornerAffine().rotate(angle).scale(1, -1).rotate(-angle)
        mirror = m
        transformAll(m)
        left = left.map(m.apply)
        right = right.map(m.apply)
        axes = axes.map(m.apply)
    }

    /// How far the corner turns as a whole to fit strokes aiming along `directions`.
    private func rotation(_ directions: [P]) -> Double {
        let turns = [Self.turnTowards(Self.isZero(ends.0) ? axes[1] : ends.0, directions[0]),
                     Self.turnTowards(Self.isZero(ends.1) ? axes[1] : ends.1, directions[1])]
        switch alignment {
        case 0: return turns[1]
        case 1: return turns[0]
        case 2 where Self.isZero(ends.0) || Self.isZero(ends.1):
            let a = Self.angle(directions[0]), b = Self.angle(directions[1])
            return a + remainder(b - a, 2 * .pi) / 2 - Self.angle(axes[0])
        case 2: return turns[0] + remainder(turns[1] - turns[0], 2 * .pi) / 2
        default: return 0
        }
    }

    /// The end node at `index` and, if its segment is a curve, its handle.
    private func endPoints(_ index: Int) -> [Int] {
        let end = index == 0 ? 0 : corner.count - 1
        let neighbour = index == 0 ? 1 : corner.count - 2
        return corner[neighbour].type.isOnCurve ? [end] : [end, neighbour]
    }

    /// How one end turns (or shears) to fit its stroke; nil when it stays.
    private func endFit(_ index: Int, _ directions: [P], aiming: Bool = false) -> CornerAffine? {
        let end = corner[index == 0 ? 0 : corner.count - 1]
        let neighbour = corner[index == 0 ? 1 : corner.count - 2]
        let pivot = (index == 0 ? left : right) ?? (0, 0)
        let towards = index == 0 ? ends.0 : ends.1
        var segment: P = (neighbour.x - end.x, neighbour.y - end.y)
        if Self.isZero(segment) { return nil }
        var turn: Double
        let along: Bool
        if Self.isZero(towards) {
            turn = Self.turnTowards(axes[1], directions[index])
            along = true
        } else {
            let turned = CornerAffine().rotate(rotation(directions))
            var line = turned.apply(Self.unit(towards))
            segment = turned.apply(Self.unit(segment))
            if aiming && !Self.isZero(pivot) {
                // glyphsLib copies a Glyphs 3.5 quirk here on purpose.
                let d = anchorTurnOffset(turned, pivot)
                line = (line.x + d.x, line.y + d.y)
                segment = (segment.x + d.x, segment.y + d.y)
            }
            turn = Self.turnTowards(line, directions[index])
            along = abs(Self.cross(line, segment)) < 0.5
        }
        turn *= sign
        let fit: CornerAffine
        if along {
            fit = CornerAffine().rotate(turn)
        } else if abs(cos(turn)) <= 1e-4 {
            return nil
        } else {
            var axis = axes[0]
            if abs(Self.dot(axes[1], towards)) > abs(Self.dot(axes[0], towards)) { axis = axes[1] }
            fit = Self.shearAcross(axis, turn)
        }
        return CornerAffine().translate(pivot.x, pivot.y).transform(fit).translate(-pivot.x, -pivot.y)
    }

    private func anchorTurnOffset(_ turned: CornerAffine, _ anchor: P) -> P {
        guard let mirror else {
            let moved = turned.apply(anchor)
            return (anchor.x - moved.x, anchor.y - moved.y)
        }
        let a = mirror.apply(anchor)
        let moved = turned.transform(mirror).apply((-a.x, a.y))
        return (a.x + moved.x, a.y + moved.y)
    }

    /// Turns the corner and puts its origin on the node, then slides it along
    /// its aligned stroke until the opposite anchor sits on the other stroke.
    private mutating func place(_ node: P, _ rotation: Double, _ inDirection: P, _ outDirection: P) {
        var t = CornerAffine().translate(node.x, node.y).rotate(rotation)
        var slide: (anchor: P, along: P, onto: P)?
        if alignment == 0, let left { slide = (left, outDirection, inDirection) }
        if alignment == 1, let right { slide = (right, inDirection, outDirection) }
        if let slide, !Self.isZero(slide.along),
           let distance = Self.distanceToLine(t.apply(slide.anchor), slide.along, node, slide.onto) {
            t = CornerAffine().translate(slide.along.x * distance, slide.along.y * distance).transform(t)
        }
        transformAll(t)
    }

    // MARK: - Cutting the host strokes

    private static func splitInstroke(_ nodes: inout [Node], _ target: Int, _ first: P, _ distance: Double, straight: Bool) {
        let instroke = previousSegment(nodes, target)
        let x = round(first.x), y = round(first.y)
        if straight && instroke.count == 4 {
            let start = nodes[instroke[0]]
            for (k, f) in [(1, 1.0 / 3), (2, 2.0 / 3)] {
                nodes[instroke[k]].x = round(start.x + (x - start.x) * f)
                nodes[instroke[k]].y = round(start.y + (y - start.y) * f)
            }
            nodes[instroke[3]].x = x
            nodes[instroke[3]].y = y
            return
        }
        if instroke.count == 2 {
            nodes[target].x = x
            nodes[target].y = y
            return
        }
        let pts = instroke.map { (nodes[$0].x, nodes[$0].y) }
        let t = cubicT(forDistance: distance, Array(pts.reversed()))
        let piece = splitCubic(pts, 1 - t).0
        for (k, i) in instroke.enumerated() {
            nodes[i].x = round(piece[k].x)
            nodes[i].y = round(piece[k].y)
        }
    }

    private static func fixOutstroke(_ nodes: inout [Node], _ start: Int, _ original: [P], _ distance: Double) {
        let outstroke = nextSegment(nodes, start)
        guard outstroke.count == 4, original.count == 4 else { return }
        let piece = splitCubic(original, cubicT(forDistance: distance, original)).1
        for k in 1...2 {
            nodes[outstroke[k]].x = round(piece[k].x)
            nodes[outstroke[k]].y = round(piece[k].y)
        }
    }

    // MARK: - Geometry (as glyphsLib measures it)

    static func nextSegment(_ nodes: [Node], _ index: Int) -> [Int] {
        let n = nodes.count
        var seg = [index, (index + 1) % n]
        if !nodes[seg[1]].type.isOnCurve { seg += [(index + 2) % n, (index + 3) % n] }
        return seg
    }

    static func previousSegment(_ nodes: [Node], _ index: Int) -> [Int] {
        let n = nodes.count
        var seg = [index, (index - 1 + n) % n]
        if !nodes[seg[1]].type.isOnCurve { seg += [(index - 2 + 2 * n) % n, (index - 3 + 3 * n) % n] }
        return seg.reversed()
    }

    static func round(_ v: Double) -> Double { Double(otRound(v)) }
    static func isZero(_ p: P) -> Bool { p.x == 0 && p.y == 0 }
    static func cross(_ a: P, _ b: P) -> Double { a.x * b.y - a.y * b.x }
    static func dot(_ a: P, _ b: P) -> Double { a.x * b.x + a.y * b.y }
    static func angle(_ v: P) -> Double { atan2(v.y, v.x) }
    static func unit(_ v: P) -> P { let l = hypot(v.x, v.y); return (v.x / l, v.y / l) }

    static func turnTowards(_ vector: P, _ direction: P) -> Double {
        isZero(direction) ? 0 : remainder(angle(direction) - angle(vector), 2 * .pi)
    }

    static func shearAcross(_ axis: P, _ angle: Double) -> CornerAffine {
        let k = tan(angle)
        return CornerAffine(a: 1 - k * axis.x * axis.y, b: k * axis.x * axis.x,
                            c: -k * axis.y * axis.y, d: 1 + k * axis.x * axis.y, e: 0, f: 0)
    }

    static func distanceToLine(_ point: P, _ direction: P, _ origin: P, _ lineDirection: P) -> Double? {
        let denominator = cross(direction, lineDirection)
        if abs(denominator) <= 1e-9 { return nil }
        return cross((origin.x - point.x, origin.y - point.y), lineDirection) / denominator
    }

    static func cubicPoint(_ s: [P], _ t: Double) -> P {
        let t2 = t * t, u = 1 - t, u2 = u * u
        return (u2 * u * s[0].x + 3 * (u2 * t * s[1].x + u * t2 * s[2].x) + t2 * t * s[3].x,
                u2 * u * s[0].y + 3 * (u2 * t * s[1].y + u * t2 * s[2].y) + t2 * t * s[3].y)
    }

    static func splitCubic(_ s: [P], _ t: Double) -> ([P], [P]) {
        let (a, b) = OutlinePath.splitOnce(s.map { CGPointLike(x: $0.x, y: $0.y) }, t)
        return (a.map { ($0.x, $0.y) }, b.map { ($0.x, $0.y) })
    }

    /// Ten chords at even steps of t, as Glyphs measures a curve.
    static func cubicLength(_ s: [P]) -> Double {
        let pts = (0...10).map { cubicPoint(s, Double($0) / 10) }
        return zip(pts, pts.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
    }

    static func cubicT(forDistance distance: Double, _ s: [P]) -> Double {
        let length = cubicLength(s)
        if distance >= length { return 1 }
        if distance <= 0 { return 0 }
        var t = distance / length
        for _ in 0..<4 { t = t * (1 + distance / cubicLength(splitCubic(s, t).0)) / 2 }
        return t
    }

    static func pointAlong(_ s: [P], _ distance: Double) -> P {
        if s.count == 2 {
            let length = hypot(s[1].x - s[0].x, s[1].y - s[0].y)
            let t = length != 0 ? distance / length : 0
            return (s[0].x * (1 - t) + s[1].x * t, s[0].y * (1 - t) + s[1].y * t)
        }
        return cubicPoint(s, cubicT(forDistance: distance, s))
    }

    /// Where a corner end aims along its stroke: at the point `distance` along
    /// it, or along the stroke as it leaves its start.
    static func aimAlong(_ s: [P], _ distance: Double) -> P {
        let start = s[0]
        let candidates = s.count == 2 ? [s[1]] : [pointAlong(s, distance)] + s.dropFirst()
        for p in candidates where p.x != start.x || p.y != start.y {
            return unit((p.x - start.x, p.y - start.y))
        }
        return (0, 1)
    }
}

/// An affine transform with fontTools' `Transform` composition order.
struct CornerAffine {
    var a = 1.0, b = 0.0, c = 0.0, d = 1.0, e = 0.0, f = 0.0

    func apply(_ p: (x: Double, y: Double)) -> (x: Double, y: Double) {
        (a * p.x + c * p.y + e, b * p.x + d * p.y + f)
    }

    /// `o` first, then this transform.
    func transform(_ o: CornerAffine) -> CornerAffine {
        CornerAffine(a: o.a * a + o.b * c, b: o.a * b + o.b * d, c: o.c * a + o.d * c, d: o.c * b + o.d * d,
                     e: a * o.e + c * o.f + e, f: b * o.e + d * o.f + f)
    }

    func translate(_ x: Double, _ y: Double) -> CornerAffine { transform(CornerAffine(e: x, f: y)) }
    func scale(_ x: Double, _ y: Double) -> CornerAffine { transform(CornerAffine(a: x, d: y)) }

    func rotate(_ angle: Double) -> CornerAffine {
        func norm(_ v: Double) -> Double {
            if abs(v) < 1e-15 { return 0 }
            if v > 1 - 1e-15 { return 1 }
            if v < -1 + 1e-15 { return -1 }
            return v
        }
        let cs = norm(cos(angle)), sn = norm(sin(angle))
        return transform(CornerAffine(a: cs, b: sn, c: -sn, d: cs))
    }
}

extension Layer {
    /// Index of `paths[path]` in the file's shape list (paths and components).
    public func shapeIndex(forPath path: Int) -> Int {
        guard let order = validShapeOrder.map(Array.init) else { return path }
        var seen = -1
        for (i, kind) in order.enumerated() where kind == "P" {
            seen += 1
            if seen == path { return i }
        }
        return path
    }

    /// Corner component names on each (path, node) of this layer.
    public var cornerComponents: [(path: Int, node: Int, name: String)] {
        (extra["hints"]?.array ?? []).compactMap(\.dict).compactMap { h in
            guard (h["type"]?.text ?? "").uppercased() == "CORNER", let name = h["name"]?.text else { return nil }
            let origin = FontDocument.numbers(h["origin"])
            guard origin.count == 2, let p = pathIndex(forShape: Int(origin[0])) else { return nil }
            return (p, Int(origin[1]), name)
        }
    }

    /// Puts a corner component on an on-curve node, replacing one already there.
    /// `alignment`: 0 outstroke, 1 instroke, 2 middle, 4 unaligned (Glyphs' options).
    public mutating func addCornerComponent(_ name: String, path: Int, node: Int, alignment: Int = 0) {
        guard paths.indices.contains(path), paths[path].nodes.indices.contains(node),
              paths[path].nodes[node].type.isOnCurve else { return }
        removeCornerComponents(at: [(path, node)])
        var hint: [String: PlistValue] = [
            "type": .string("Corner"), "name": .string(name),
            "origin": .array([.number(String(shapeIndex(forPath: path))), .number(String(node))]),
        ]
        if alignment != 0 { hint["options"] = .number(String(alignment)) }
        extra["hints"] = .array((extra["hints"]?.array ?? []) + [.dict(hint)])
    }

    /// The scale of the corner component on a node ((1, 1) without one set;
    /// a negative value mirrors it on that axis); nil when the node has none.
    public func cornerComponentScale(path: Int, node: Int) -> (x: Double, y: Double)? {
        guard let i = cornerHintIndex(path: path, node: node), let d = extra["hints"]?.array?[i].dict else { return nil }
        let s = FontDocument.numbers(d["scale"])
        return s.count == 2 ? (s[0], s[1]) : (1, 1)
    }

    /// Sets the scale of the corner component on a node (1, 1 removes it).
    /// Returns false when the node has no corner component.
    @discardableResult
    public mutating func setCornerComponentScale(x: Double, y: Double, path: Int, node: Int) -> Bool {
        guard x != 0, y != 0, let i = cornerHintIndex(path: path, node: node), var hints = extra["hints"]?.array,
              var d = hints[i].dict else { return false }
        d["scale"] = x == 1 && y == 1 ? nil : .array([.number(GlyphsFile.number(x)), .number(GlyphsFile.number(y))])
        hints[i] = .dict(d)
        extra["hints"] = .array(hints)
        return true
    }

    private func cornerHintIndex(path: Int, node: Int) -> Int? {
        let target = [shapeIndex(forPath: path), node]
        return (extra["hints"]?.array ?? []).firstIndex { h in
            guard let d = h.dict, (d["type"]?.text ?? "").uppercased() == "CORNER" else { return false }
            return FontDocument.numbers(d["origin"]).map { Int($0) } == target
        }
    }

    /// Removes the corner components on the given (path, node) pairs.
    public mutating func removeCornerComponents(at nodes: [(Int, Int)]) {
        guard let hints = extra["hints"]?.array else { return }
        let targets = Set(nodes.map { [shapeIndex(forPath: $0.0), $0.1] })
        let kept = hints.filter { h in
            guard let d = h.dict, (d["type"]?.text ?? "").uppercased() == "CORNER" else { return true }
            return !targets.contains(FontDocument.numbers(d["origin"]).map { Int($0) })
        }
        extra["hints"] = kept.isEmpty ? nil : .array(kept)
    }
}

extension Layer {
    /// Match corner, PostScript and TrueType references after node moves,
    /// contour reversal, insertion or deletion. Changing the first node
    /// already updates all index paths in makeNodeFirst.
    public mutating func keepCornerHints(after old: Layer) {
        let follows: Set<String> = ["CORNER", "STEM", "TOPGHOST", "BOTTOMGHOST",
                                    "TTSNAP", "TTSTEM", "TTSHIFT", "TTINTERPOLATE",
                                    "TTANCHOR", "TTALIGN", "ANCHOR", "ALIGN", "INTERPOLATE"]
        guard let hints = extra["hints"]?.array,
              hints.contains(where: { follows.contains(($0.dict?["type"]?.text ?? "").uppercased()) }) else { return }
        /// The index path's new value; nil when its node was deleted.
        func remap(_ value: PlistValue) -> PlistValue?? {
            let parts = FontDocument.numbers(value)
            guard parts.count == 2, let shape = Int(exactly: parts[0]), let index = Int(exactly: parts[1]),
                  let p = old.pathIndex(forShape: shape), old.paths[p].nodes.indices.contains(index) else { return .some(value) }
            let point = old.paths[p].nodes[index].point
            if paths.count == old.paths.count, paths[p].nodes.count == old.paths[p].nodes.count {
                var n = index
                // Direction reversal permutes the same nodes. An ordinary
                // move retains indices even when the point changes position.
                if paths[p].nodes[index].point != point,
                   let candidate = paths[p].nodes.firstIndex(where: { $0.point == point }),
                   Set(paths[p].nodes.map(\.point)) == Set(old.paths[p].nodes.map(\.point)) {
                    n = candidate
                }
                if n == index && shapeIndex(forPath: p) == shape { return .some(value) }
                return .some(.array([.number(String(shapeIndex(forPath: p))), .number(String(n))]))
            }
            let order = paths.indices.contains(p) ? [p] + paths.indices.filter { $0 != p } : Array(paths.indices)
            for q in order {
                if let n = paths[q].nodes.firstIndex(where: { $0.type.isOnCurve && $0.point == point }) {
                    return .some(.array([.number(String(shapeIndex(forPath: q))), .number(String(n))]))
                }
            }
            return .none
        }
        // Changing the first node already rewrites all references.
        if old.extra["hints"] != extra["hints"], paths.count == old.paths.count,
           zip(paths, old.paths).allSatisfy({ $0.nodes.count == $1.nodes.count }) { return }
        let kept: [PlistValue] = hints.compactMap { hint in
            guard var d = hint.dict, follows.contains((d["type"]?.text ?? "").uppercased()) else { return hint }
            for key in ["origin", "target", "other1", "other2"] {
                guard let value = d[key], value.text != "up", value.text != "down" else { continue }
                guard let moved = remap(value) else { return nil }
                d[key] = moved
            }
            return .dict(d)
        }
        extra["hints"] = kept.isEmpty ? nil : .array(kept)
    }
}
