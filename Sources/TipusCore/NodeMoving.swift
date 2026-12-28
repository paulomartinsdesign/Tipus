import Foundation

extension Layer {
    /// Moves the given nodes as the Edit view does when they are dragged or
    /// nudged: an on-curve node takes its neighbouring off-curve handles along;
    /// a handle moved alone next to a smooth on-curve node turns the handle on
    /// the other side so the two stay in line (that one keeps its length; when
    /// the other side is a straight segment the moved handle is kept on that
    /// line's direction instead). With `handles` false (⌥ while dragging)
    /// only the given nodes move.
    public mutating func moveNodes(_ refs: [(path: Int, node: Int)], dx: Double, dy: Double, handles: Bool = true) {
        guard dx != 0 || dy != 0 else { return }
        guard handles else {
            for r in refs where paths.indices.contains(r.path) && paths[r.path].nodes.indices.contains(r.node) {
                paths[r.path].nodes[r.node].x += dx
                paths[r.path].nodes[r.node].y += dy
            }
            return
        }
        var byPath: [Int: Set<Int>] = [:]
        for r in refs where paths.indices.contains(r.path) && paths[r.path].nodes.indices.contains(r.node) {
            byPath[r.path, default: []].insert(r.node)
        }
        for (p, selected) in byPath {
            var path = paths[p]
            let count = path.nodes.count
            func neighbour(_ i: Int, _ step: Int) -> Int? {
                let j = i + step
                if path.closed { return (j % count + count) % count }
                return path.nodes.indices.contains(j) ? j : nil
            }
            var moving = selected
            for i in selected where path.nodes[i].type.isOnCurve {
                for step in [-1, 1] {
                    if let j = neighbour(i, step), path.nodes[j].type == .offcurve { moving.insert(j) }
                }
            }
            for i in moving {
                path.nodes[i].x += dx
                path.nodes[i].y += dy
            }
            // Handles moved without their on-curve node, next to a smooth node.
            for h in moving where path.nodes[h].type == .offcurve {
                for step in [-1, 1] {
                    guard let anchor = neighbour(h, step), path.nodes[anchor].type.isOnCurve, path.nodes[anchor].smooth,
                          !moving.contains(anchor), let other = neighbour(anchor, step) else { continue }
                    let a = path.nodes[anchor]
                    let hx = path.nodes[h].x - a.x, hy = path.nodes[h].y - a.y
                    let hl = hypot(hx, hy)
                    guard hl > 1e-9 else { continue }
                    if path.nodes[other].type == .offcurve {
                        guard !moving.contains(other) else { continue }
                        let ol = hypot(path.nodes[other].x - a.x, path.nodes[other].y - a.y)
                        path.nodes[other].x = a.x - hx / hl * ol
                        path.nodes[other].y = a.y - hy / hl * ol
                    } else {
                        // A straight segment on the other side: the handle stays on its line.
                        let ox = a.x - path.nodes[other].x, oy = a.y - path.nodes[other].y
                        let olen = hypot(ox, oy)
                        guard olen > 1e-9 else { continue }
                        let along = max(0, (hx * ox + hy * oy) / olen)
                        path.nodes[h].x = a.x + ox / olen * along
                        path.nodes[h].y = a.y + oy / olen * along
                    }
                }
            }
            paths[p] = path
        }
    }
}

extension OutlinePath {
    /// The curve segment nearest to (x, y), by its end node, with the distance
    /// (each curve sampled in 24 steps); nil when the path has no curve.
    public func nearestCurveSegment(toX x: Double, y: Double) -> (end: Int, distance: Double)? {
        let n = nodes.count
        var best: (Int, Double)?
        for end in nodes.indices where nodes[end].type == .curve {
            let i1 = end - 2, i0 = end - 3
            guard i1 >= 0 || closed, i0 >= 0 || closed else { continue }
            let p0 = nodes[(i0 % n + n) % n], c1 = nodes[(i1 % n + n) % n], c2 = nodes[((end - 1) % n + n) % n], p3 = nodes[end]
            guard p0.type.isOnCurve, c1.type == .offcurve, c2.type == .offcurve else { continue }
            for k in 0...24 {
                let t = Double(k) / 24, mt = 1 - t
                let a = mt * mt * mt, b = 3 * mt * mt * t, c = 3 * mt * t * t, d = t * t * t
                let px = a * p0.x + b * c1.x + c * c2.x + d * p3.x, py = a * p0.y + b * c1.y + c * c2.y + d * p3.y
                let dist = hypot(px - x, py - y)
                if best == nil || dist < best!.1 { best = (end, dist) }
            }
        }
        return best.map { (end: $0.0, distance: $0.1) }
    }
}

extension Layer {
    /// Dragging a curve segment (Glyphs tutorial "Drawing good paths"): its
    /// two handles move with the pointer; with `keepDirection` (⌥) each one
    /// only slides along its own direction, by the part of the move in it.
    public mutating func dragCurveSegment(path p: Int, end: Int, dx: Double, dy: Double, keepDirection: Bool) {
        guard paths.indices.contains(p), paths[p].nodes.indices.contains(end), paths[p].nodes[end].type == .curve else { return }
        let n = paths[p].nodes.count
        let h2 = ((end - 1) % n + n) % n, h1 = ((end - 2) % n + n) % n, start = ((end - 3) % n + n) % n
        guard paths[p].nodes[h1].type == .offcurve, paths[p].nodes[h2].type == .offcurve else { return }
        guard keepDirection else { return moveNodes([(p, h1), (p, h2)], dx: dx, dy: dy) }
        for (h, anchor) in [(h1, start), (h2, end)] {
            let a = paths[p].nodes[anchor], hn = paths[p].nodes[h]
            let vx = hn.x - a.x, vy = hn.y - a.y, len = hypot(vx, vy)
            guard len > 1e-9 else { continue }
            let along = (dx * vx + dy * vy) / len
            paths[p].nodes[h].x += vx / len * along
            paths[p].nodes[h].y += vy / len * along
        }
    }

    /// Nudging (Glyphs tutorial "Drawing good paths": ⌃⌥ while dragging or
    /// with the arrows): the selected on-curve nodes move, and each curve
    /// next to them whose other end stays put is scaled along with them —
    /// its handles keep their place relative to the two ends, axis by axis —
    /// so it keeps its curvature. A curve with both ends moving travels
    /// whole. Selected handles alone move as usual.
    public mutating func nudgeNodes(_ refs: [(path: Int, node: Int)], dx: Double, dy: Double) {
        guard dx != 0 || dy != 0 else { return }
        var byPath: [Int: Set<Int>] = [:]
        for r in refs where paths.indices.contains(r.path) && paths[r.path].nodes.indices.contains(r.node) {
            byPath[r.path, default: []].insert(r.node)
        }
        for (p, selected) in byPath {
            var path = paths[p]
            let n = path.nodes.count
            let onCurve = selected.filter { path.nodes[$0].type.isOnCurve }
            // Handles selected on their own move as in a normal drag.
            let looseHandles = selected.subtracting(onCurve)
            func index(_ i: Int) -> Int? { path.closed ? (i % n + n) % n : (path.nodes.indices.contains(i) ? i : nil) }
            var moved = Set<Int>()
            // Each curve segment: on-curve start, two handles, on-curve end.
            for end in path.nodes.indices where path.nodes[end].type == .curve {
                guard let h2 = index(end - 1), let h1 = index(end - 2), let start = index(end - 3),
                      path.nodes[h1].type == .offcurve, path.nodes[h2].type == .offcurve,
                      path.nodes[start].type.isOnCurve else { continue }
                let startMoves = onCurve.contains(start), endMoves = onCurve.contains(end)
                guard startMoves || endMoves else { continue }
                if startMoves && endMoves {
                    for h in [h1, h2] where !moved.contains(h) {
                        path.nodes[h].x += dx; path.nodes[h].y += dy; moved.insert(h)
                    }
                    continue
                }
                let fixed = path.nodes[startMoves ? end : start], moving = path.nodes[startMoves ? start : end]
                let near = startMoves ? h1 : h2   // the handle on the moving end
                func scaled(_ value: Double, _ from: Double, _ old: Double, _ delta: Double, isNear: Bool) -> Double {
                    let span = old - from
                    // No extent on this axis: the moving end's handle goes along, the other stays.
                    guard abs(span) > 1e-9 else { return isNear ? value + delta : value }
                    return from + (value - from) * (span + delta) / span
                }
                for h in [h1, h2] where !moved.contains(h) {
                    path.nodes[h].x = scaled(path.nodes[h].x, fixed.x, moving.x, dx, isNear: h == near)
                    path.nodes[h].y = scaled(path.nodes[h].y, fixed.y, moving.y, dy, isNear: h == near)
                    moved.insert(h)
                }
            }
            for i in onCurve {
                path.nodes[i].x += dx
                path.nodes[i].y += dy
            }
            paths[p] = path
            if !looseHandles.isEmpty { moveNodes(looseHandles.map { (p, $0) }, dx: dx, dy: dy) }
        }
    }
}

extension FontDocument {
    /// The Edit view's grid step: grid length over its subdivisions (Glyphs 3
    /// `settings`, Glyphs 2 font keys `gridLength`/`gridSubDivision`; default 1).
    /// 0 means no grid.
    public var gridStep: Double {
        let settings = extra["settings"]?.dict
        let length = (settings?["gridLength"] ?? extra["gridLength"])?.text.flatMap(Double.init) ?? 1
        let divisions = (settings?["gridSubDivision"] ?? extra["gridSubDivision"])?.text.flatMap(Double.init) ?? 1
        guard length > 0 else { return 0 }
        return divisions > 0 ? length / divisions : length
    }

    /// The grid length and its subdivisions as stored (1 and 1 by default).
    public var gridSettings: (length: Double, subdivisions: Double) {
        let settings = extra["settings"]?.dict
        return ((settings?["gridLength"] ?? extra["gridLength"])?.text.flatMap(Double.init) ?? 1,
                (settings?["gridSubDivision"] ?? extra["gridSubDivision"])?.text.flatMap(Double.init) ?? 1)
    }

    /// Sets the grid (Glyphs 3 `settings`, or the font keys of a Glyphs 2
    /// file); the defaults (1, 1) are left out.
    public mutating func setGrid(length: Double, subdivisions: Double) {
        let values: [(String, Double)] = [("gridLength", length), ("gridSubDivision", subdivisions)]
        if sourceFormatVersion < 3 && extra["settings"] == nil {
            for (key, value) in values { extra[key] = value == 1 ? nil : .number(GlyphsFile.number(value)) }
            return
        }
        var settings = extra["settings"]?.dict ?? [:]
        for (key, value) in values { settings[key] = value == 1 ? nil : .number(GlyphsFile.number(value)) }
        extra["settings"] = settings.isEmpty ? nil : .dict(settings)
    }

    /// A font setting: Glyphs 3 `settings`, or the font's root in a Glyphs 2 file.
    private func setting(_ key: String) -> PlistValue? { extra["settings"]?.dict?[key] ?? extra[key] }

    /// Writes a font setting where the file keeps it; nil (the default value) removes it.
    private mutating func setSetting(_ key: String, _ value: PlistValue?) {
        if sourceFormatVersion < 3 && extra["settings"] == nil {
            extra[key] = value
            return
        }
        var settings = extra["settings"]?.dict ?? [:]
        settings[key] = value
        extra["settings"] = settings.isEmpty ? nil : .dict(settings)
    }

    /// The arrow-key steps (GlyphsSDK format v3 `settings`): plain
    /// (`keyboardIncrement`), with ⇧ (`keyboardIncrementBig`) and with ⌘⇧
    /// (`keyboardIncrementHuge`); 1, 10 and 100 by default, as glyphsLib reads them.
    public var keyboardIncrements: (normal: Double, big: Double, huge: Double) {
        func value(_ key: String, _ fallback: Double) -> Double {
            setting(key)?.text.flatMap(Double.init).flatMap { $0 > 0 ? $0 : nil } ?? fallback
        }
        return (value("keyboardIncrement", 1), value("keyboardIncrementBig", 10), value("keyboardIncrementHuge", 100))
    }

    public mutating func setKeyboardIncrements(normal: Double, big: Double, huge: Double) {
        for (key, value, fallback) in [("keyboardIncrement", normal, 1.0), ("keyboardIncrementBig", big, 10),
                                       ("keyboardIncrementHuge", huge, 100)] {
            setSetting(key, value == fallback ? nil : .number(GlyphsFile.number(value)))
        }
    }

    /// Whether dragged nodes snap to metric lines, other nodes, anchors and
    /// guides (`settings.snapToObjects`); on unless the file says 0.
    public var snapsToObjects: Bool { setting("snapToObjects")?.text != "0" }

    public mutating func setSnapsToObjects(_ on: Bool) { setSetting("snapToObjects", on ? nil : .number("0")) }

    /// Automatic alignment of components turned off for the whole font
    /// (`settings.disablesAutomaticAlignment` = 1).
    public var disablesAutomaticAlignment: Bool { setting("disablesAutomaticAlignment")?.text == "1" }

    public mutating func setDisablesAutomaticAlignment(_ off: Bool) {
        setSetting("disablesAutomaticAlignment", off ? .number("1") : nil)
    }

    public var usesCustomNames: Bool { setting("disablesNiceNames")?.text == "1" }

    public mutating func setUsesCustomNames(_ enabled: Bool) {
        setSetting("disablesNiceNames", enabled ? .number("1") : nil)
    }

    /// GlyphsSDK format v3 `settings.keepAlternatesTogether`. This controls display order.
    public var keepsAlternatesTogether: Bool { setting("keepAlternatesTogether")?.text == "1" }

    public mutating func setKeepsAlternatesTogether(_ enabled: Bool) {
        let legacyEnabled = extra["keepAlternatesTogether"]?.text == "1"
        setSetting("keepAlternatesTogether", enabled ? .number("1") : (legacyEnabled ? .number("0") : nil))
    }

    /// `value` on the grid (unchanged without a grid).
    public func snappedToGrid(_ value: Double) -> Double {
        let step = gridStep
        return step > 0 ? (value / step).rounded() * step : value
    }
}

extension OutlinePath {
    /// Turns a line into a cubic. Option adds collinear handles. Option–Shift
    /// gives diagonals orthogonal tangents with each handle extending two
    /// thirds toward the turning point, as in Glyphs 3.
    @discardableResult
    public mutating func convertLineToCurve(endingAt end: Int, orthogonal: Bool = false, gridStep: Double = 0) -> Bool {
        guard nodes.indices.contains(end), nodes[end].type == .line else { return false }
        let start: Int
        if end > 0 { start = end - 1 } else if closed { start = nodes.count - 1 } else { return false }
        guard nodes[start].type.isOnCurve else { return false }
        let a = nodes[start], b = nodes[end]

        func coordinate(_ from: Double, _ to: Double, _ fraction: Double) -> Double {
            guard from != to else { return from }
            let value = from + (to - from) * fraction
            if orthogonal, gridStep > 0, gridStep.isFinite {
                let snapped = (value / gridStep).rounded() * gridStep
                if snapped > min(from, to), snapped < max(from, to) { return snapped }
                return value // A coarse grid must not collapse a handle.
            }
            return (value * 100).rounded() / 100
        }

        let first: Node, second: Node
        let oneThird = 1.0 / 3, twoThirds = 2.0 / 3
        if orthogonal, a.x != b.x, a.y != b.y {
            // Bend to the left of the directed line, preserving both on-curve nodes.
            if (b.x > a.x) != (b.y > a.y) {
                first = Node(x: coordinate(a.x, b.x, twoThirds), y: a.y, type: .offcurve)
                second = Node(x: b.x, y: coordinate(b.y, a.y, twoThirds), type: .offcurve)
            } else {
                first = Node(x: a.x, y: coordinate(a.y, b.y, twoThirds), type: .offcurve)
                second = Node(x: coordinate(b.x, a.x, twoThirds), y: b.y, type: .offcurve)
            }
        } else {
            first = Node(x: coordinate(a.x, b.x, oneThird), y: coordinate(a.y, b.y, oneThird), type: .offcurve)
            second = Node(x: coordinate(a.x, b.x, twoThirds), y: coordinate(a.y, b.y, twoThirds), type: .offcurve)
        }
        nodes[end].type = .curve
        nodes.insert(contentsOf: [first, second], at: end)
        return true
    }

    /// The on-curve node ending the straight segment nearest to (x, y), with
    /// its distance; nil when the path has no straight segment.
    public func nearestLineSegment(toX x: Double, y: Double) -> (end: Int, distance: Double)? {
        var best: (Int, Double)?
        for end in nodes.indices where nodes[end].type == .line {
            let start = end > 0 ? end - 1 : (closed ? nodes.count - 1 : -1)
            guard start >= 0, nodes[start].type.isOnCurve else { continue }
            let a = nodes[start], b = nodes[end]
            let dx = b.x - a.x, dy = b.y - a.y
            let len2 = dx * dx + dy * dy
            let t = len2 == 0 ? 0 : max(0, min(1, ((x - a.x) * dx + (y - a.y) * dy) / len2))
            let d = hypot(x - (a.x + dx * t), y - (a.y + dy * t))
            if best == nil || d < best!.1 { best = (end, d) }
        }
        return best.map { (end: $0.0, distance: $0.1) }
    }
}

extension Layer {
    /// Applies an affine transform (Glyphs order a, b, c, d, tx, ty) to the
    /// selected nodes, components, anchors and local guides. With no selection,
    /// it transforms the layer artwork. A mirror reverses complete paths so
    /// their direction stays the same.
    public mutating func applyTransform(_ m: [Double], nodes: [(path: Int, node: Int)]? = nil,
                                        components selectedComponents: Set<Int>? = nil,
                                        anchors selectedAnchors: Set<Int>? = nil, guides selectedGuides: Set<Int> = []) {
        guard m.count == 6 else { return }
        let everything = nodes == nil && selectedComponents == nil && selectedAnchors == nil && selectedGuides.isEmpty
        transformGuides(selectedGuides, by: m)
        func apply(_ x: Double, _ y: Double) -> (Double, Double) {
            (m[0] * x + m[2] * y + m[4], m[1] * x + m[3] * y + m[5])
        }
        var byPath: [Int: Set<Int>] = [:]
        if everything {
            for p in paths.indices { byPath[p] = Set(paths[p].nodes.indices) }
        } else {
            for r in nodes ?? [] where paths.indices.contains(r.path) && paths[r.path].nodes.indices.contains(r.node) {
                byPath[r.path, default: []].insert(r.node)
            }
        }
        let mirrors = m[0] * m[3] - m[1] * m[2] < 0
        for (p, set) in byPath {
            for n in set {
                let q = apply(paths[p].nodes[n].x, paths[p].nodes[n].y)
                paths[p].nodes[n].x = q.0
                paths[p].nodes[n].y = q.1
            }
            if mirrors && set.count == paths[p].nodes.count { paths[p] = paths[p].reversed() }
        }
        for i in (everything ? Set(components.indices) : selectedComponents ?? []) where components.indices.contains(i) {
            let t = components[i].transform.count == 6 ? components[i].transform : [1, 0, 0, 1, 0, 0]
            // The transform after the component's own: M · T.
            components[i].transform = [
                m[0] * t[0] + m[2] * t[1], m[1] * t[0] + m[3] * t[1],
                m[0] * t[2] + m[2] * t[3], m[1] * t[2] + m[3] * t[3],
                m[0] * t[4] + m[2] * t[5] + m[4], m[1] * t[4] + m[3] * t[5] + m[5],
            ]
            components[i].extra["alignment"] = .number("-1")
        }
        for i in (everything ? Set(anchors.indices) : selectedAnchors ?? []) where anchors.indices.contains(i) {
            let q = apply(anchors[i].x, anchors[i].y)
            anchors[i].x = q.0
            anchors[i].y = q.1
        }
    }
}

/// Bounds of what is selected in the Edit view (nodes, anchors and the
/// outlines of components), for the inspector's selection box.
public struct SelectionBox: Equatable, Sendable {
    public var minX: Double, minY: Double, maxX: Double, maxY: Double
    public var width: Double { maxX - minX }
    public var height: Double { maxY - minY }

    public init(minX: Double, minY: Double, maxX: Double, maxY: Double) {
        self.minX = minX; self.minY = minY; self.maxX = maxX; self.maxY = maxY
    }

    public enum Origin: Int, CaseIterable, Sendable {
        case topLeft, top, topRight
        case left, center, right
        case bottomLeft, bottom, bottomRight
    }

    /// A reference point in font coordinates, where Y increases upward.
    public func point(at origin: Origin) -> (x: Double, y: Double) {
        let x: Double, y: Double
        switch origin {
        case .topLeft, .left, .bottomLeft: x = minX
        case .topRight, .right, .bottomRight: x = maxX
        default: x = minX + width / 2
        }
        switch origin {
        case .topLeft, .top, .topRight: y = maxY
        case .bottomLeft, .bottom, .bottomRight: y = minY
        default: y = minY + height / 2
        }
        return (x, y)
    }

    /// The box of a set of points and boxes; nil when empty.
    public static func around(points: [(Double, Double)], boxes: [SelectionBox] = []) -> SelectionBox? {
        let xs = points.map(\.0) + boxes.flatMap { [$0.minX, $0.maxX] }
        let ys = points.map(\.1) + boxes.flatMap { [$0.minY, $0.maxY] }
        guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() else { return nil }
        return SelectionBox(minX: x0, minY: y0, maxX: x1, maxY: y1)
    }

    /// The transform (Glyphs order) taking this box to `target`: scale about
    /// the lower left corner, then move. A zero side keeps its scale at 1.
    public func transform(to target: SelectionBox) -> [Double] {
        let sx = width == 0 ? 1 : target.width / width
        let sy = height == 0 ? 1 : target.height / height
        return [sx, 0, 0, sy, target.minX - minX * sx, target.minY - minY * sy]
    }
}

extension OutlinePath {
    /// The node the path starts at: the last one of a closed path (Glyphs
    /// keeps the start node at the end of the list, as glyphsLib reads it),
    /// the first one of an open path.
    public var startNodeIndex: Int? {
        nodes.isEmpty ? nil : (closed ? nodes.count - 1 : 0)
    }
}

extension Layer {
    /// Caminho → Tornar primeiro nó: the closed path starts at on-curve node
    /// `node` (rotated so it is last in the list). Node-bound hints of the
    /// path follow their nodes. Returns false when it cannot.
    @discardableResult
    public mutating func makeNodeFirst(path p: Int, node i: Int) -> Bool {
        guard paths.indices.contains(p), paths[p].closed, paths[p].nodes.indices.contains(i),
              paths[p].nodes[i].type.isOnCurve else { return false }
        let count = paths[p].nodes.count
        guard i != count - 1 else { return true }
        paths[p].nodes = Array(paths[p].nodes[(i + 1)...] + paths[p].nodes[...i])
        // Index paths of this path's nodes move with the rotation.
        let shape = shapeIndex(forPath: p)
        if let hints = extra["hints"]?.array {
            extra["hints"] = .array(hints.map { hint in
                guard var d = hint.dict else { return hint }
                for key in ["origin", "target", "other1", "other2"] {
                    guard let ref = d[key], var parts = GlyphsFile.legacyHintReference(ref).array,
                          (2...4).contains(parts.count) else { continue }
                    // A third index identifies an inflection. A fourth index completes
                    // a second shape/node pair for an intersection.
                    for offset in parts.count == 4 ? [0, 2] : [0] {
                        guard parts[offset].text.flatMap(Int.init) == shape,
                              let node = parts[offset + 1].text.flatMap(Int.init),
                              (0..<count).contains(node) else { continue }
                        parts[offset + 1] = .number(String((node - i - 1 + count) % count))
                    }
                    d[key] = .array(parts)
                }
                return .dict(d)
            })
        }
        return true
    }
}

/// An edge or centre line to align the selection to.
public enum AlignEdge: String, CaseIterable, Sendable {
    case left, centerX, right, top, centerY, bottom
}

extension Layer {
    /// Aligns nodes and anchors on the center line spanning the shorter side
    /// of their bounds. A single node instead matches the nearest background node.
    @discardableResult
    public mutating func alignSelectedPoints(nodes: [(path: Int, node: Int)], anchors selected: Set<Int>,
                                             italicAngle: Double = 0, origin: SelectionBox.Origin = .center,
                                             freeOrigin: CGPoint? = nil) -> Bool {
        let points = nodes.compactMap { ref -> (ref: (path: Int, node: Int), point: Node)? in
            guard paths.indices.contains(ref.path), paths[ref.path].nodes.indices.contains(ref.node) else { return nil }
            return (ref, paths[ref.path].nodes[ref.node])
        }
        let anchorIndices = selected.filter { anchors.indices.contains($0) }
        if points.count == 1 && anchorIndices.isEmpty {
            let point = points[0]
            let candidates = (background?.paths ?? []).flatMap(\.nodes).filter {
                $0.type.isOnCurve == point.point.type.isOnCurve
            }
            guard let nearest = candidates.min(by: {
                hypot($0.x - point.point.x, $0.y - point.point.y) < hypot($1.x - point.point.x, $1.y - point.point.y)
            }) else { return false }
            moveNodes([point.ref], dx: nearest.x - point.point.x, dy: nearest.y - point.point.y,
                      handles: point.point.type.isOnCurve)
            return true
        }
        if (1...2).contains(points.count), anchorIndices.count == 1, let i = anchorIndices.first {
            let anchorY = anchors[i].y
            let slant = tan(-italicAngle * .pi / 180)
            let projected = points.map { $0.point.x + (anchorY - $0.point.y) * slant }
            anchors[i].x = projected.reduce(0, +) / Double(projected.count)
            return true
        }
        guard points.count + anchorIndices.count > 1,
              let box = SelectionBox.around(points: points.map { ($0.point.x, $0.point.y) }
                   + anchorIndices.map { (anchors[$0].x, anchors[$0].y) }) else { return false }

        let alignX = box.width <= box.height
        let pivot = freeOrigin.map { (x: Double($0.x), y: Double($0.y)) } ?? box.point(at: origin)
        let target = alignX ? pivot.x : pivot.y
        for (ref, point) in points where point.type.isOnCurve {
            moveNodes([ref], dx: alignX ? target - point.x : 0, dy: alignX ? 0 : target - point.y)
        }
        // Selected handles always reach the alignment line, including handles
        // already translated along with a selected on-curve node.
        for (ref, _) in points {
            if alignX { paths[ref.path].nodes[ref.node].x = target }
            else { paths[ref.path].nodes[ref.node].y = target }
        }
        for i in anchorIndices {
            if alignX { anchors[i].x = target } else { anchors[i].y = target }
        }
        return true
    }
}

extension Layer {
    /// Where a dragged node lands with snapping: each coordinate within
    /// `tolerance` of a target value (vertical metrics for y, other nodes',
    /// anchors', the background's on-curve nodes and horizontal/vertical
    /// guides' x and y) takes the nearest one. `moving` are the nodes that
    /// travel with the drag (not targets).
    public func snapped(x: Double, y: Double, moving: Set<String>, metricsY: [Double],
                        tolerance: Double, guides: [Guide] = []) -> (x: Double, y: Double) {
        var xs: [Double] = anchors.map(\.x), ys = metricsY + anchors.map(\.y)
        // Horizontal guides give a y, vertical ones an x (slanted ones are left out).
        for g in guides {
            let a = (g.angle.truncatingRemainder(dividingBy: 180) + 180).truncatingRemainder(dividingBy: 180)
            if abs(a) < 1e-9 { ys.append(g.y) } else if abs(a - 90) < 1e-9 { xs.append(g.x) }
        }
        for (p, path) in paths.enumerated() {
            for (n, node) in path.nodes.enumerated() where node.type.isOnCurve && !moving.contains("\(p),\(n)") {
                xs.append(node.x)
                ys.append(node.y)
            }
        }
        // The background traced over (its components are left out).
        for node in (background?.paths ?? []).flatMap(\.nodes) where node.type.isOnCurve {
            xs.append(node.x)
            ys.append(node.y)
        }
        func snap(_ v: Double, _ targets: [Double]) -> Double {
            guard let best = targets.min(by: { abs($0 - v) < abs($1 - v) }), abs(best - v) <= tolerance else { return v }
            return best
        }
        return (snap(x, xs), snap(y, ys))
    }
}

extension OutlinePath {
    /// Pen tool: adds an on-curve node at the end of an open path. With the
    /// previous node's outgoing handle (`outgoing`, from dragging it), the new
    /// segment is a curve whose second handle sits on the new node.
    public mutating func penAppend(x: Double, y: Double, outgoing: (x: Double, y: Double)?) {
        if let out = outgoing, !nodes.isEmpty {
            nodes.append(Node(x: out.x, y: out.y, type: .offcurve))
            nodes.append(Node(x: x, y: y, type: .offcurve))
            nodes.append(Node(x: x, y: y, type: .curve))
        } else {
            nodes.append(Node(x: x, y: y, type: .line))
        }
    }

    /// Pen tool, dragging after a click: the last node becomes a smooth curve
    /// node whose incoming handle mirrors the drag point (the drag point is
    /// the outgoing handle, kept by the caller for the next segment).
    public mutating func penPullHandles(toX x: Double, y: Double) {
        guard let last = nodes.indices.last, nodes[last].type.isOnCurve else { return }
        let l = nodes[last]
        let incoming = Node(x: 2 * l.x - x, y: 2 * l.y - y, type: .offcurve)
        guard last > 0 else { return }
        if nodes[last - 1].type == .offcurve {
            nodes[last - 1] = incoming
        } else {
            let p = nodes[last - 1]
            let third = Node(x: ((p.x + (l.x - p.x) / 3) * 100).rounded() / 100,
                             y: ((p.y + (l.y - p.y) / 3) * 100).rounded() / 100, type: .offcurve)
            nodes.insert(contentsOf: [third, incoming], at: last)
        }
        let end = nodes.count - 1
        nodes[end].type = .curve
        nodes[end].smooth = true
    }

    /// Pen tool: closes the path on its first node; with an outgoing handle
    /// the closing segment is a curve.
    public mutating func penClose(outgoing: (x: Double, y: Double)?) {
        guard let first = nodes.first else { return }
        if let out = outgoing {
            nodes.append(Node(x: out.x, y: out.y, type: .offcurve))
            nodes.append(Node(x: first.x, y: first.y, type: .offcurve))
            nodes[0].type = .curve
        }
        closed = true
        // Glyphs keeps a closed path's start node last.
        nodes.append(nodes.removeFirst())
    }
}

extension Layer {
    /// ⌥ + arrow keys on handles: each selected off-curve point moves only
    /// along its own direction (from the on-curve node it belongs to), by the
    /// part of (dx, dy) in that direction. Other nodes are left alone.
    public mutating func nudgeHandlesKeepingDirection(_ refs: [(path: Int, node: Int)], dx: Double, dy: Double) {
        for r in refs where paths.indices.contains(r.path) && paths[r.path].nodes.indices.contains(r.node) {
            let path = paths[r.path]
            guard path.nodes[r.node].type == .offcurve else { continue }
            let count = path.nodes.count
            func at(_ i: Int) -> Int? { path.closed ? (i % count + count) % count : (path.nodes.indices.contains(i) ? i : nil) }
            // The handle belongs to the on-curve node next to it.
            guard let owner = [at(r.node - 1), at(r.node + 1)].compactMap({ $0 }).first(where: { path.nodes[$0].type.isOnCurve })
            else { continue }
            let h = path.nodes[r.node], n = path.nodes[owner]
            let len = hypot(h.x - n.x, h.y - n.y)
            guard len > 1e-9 else { continue }
            let ux = (h.x - n.x) / len, uy = (h.y - n.y) / len
            let along = dx * ux + dy * uy
            paths[r.path].nodes[r.node].x += ux * along
            paths[r.path].nodes[r.node].y += uy * along
        }
    }
}

extension OutlinePath {
    /// The path without the given nodes, kept valid: an on-curve node goes
    /// with its own handles (the neighbouring segments join into one); an
    /// off-curve handle takes the other handles of its segment along, so the
    /// segment becomes straight. A joined segment left with one handle gets the
    /// two-handle curve of the same shape; one left with none becomes a line.
    public func deletingNodes(_ indices: Set<Int>) -> OutlinePath {
        var remove = Set<Int>()
        let count = nodes.count
        func at(_ i: Int) -> Int? { closed ? (i % count + count) % count : (nodes.indices.contains(i) ? i : nil) }
        for i in indices where nodes.indices.contains(i) {
            remove.insert(i)
            if nodes[i].type.isOnCurve {
                for step in [-1, 1] { if let j = at(i + step), nodes[j].type == .offcurve { remove.insert(j) } }
            } else {
                // Every handle of this segment.
                for step in [-1, 1] {
                    var j = at(i + step)
                    while let k = j, nodes[k].type == .offcurve, k != i { remove.insert(k); j = at(k + step) }
                }
            }
        }
        var kept = nodes.enumerated().filter { !remove.contains($0.offset) }.map(\.element)
        guard kept.contains(where: { $0.type.isOnCurve }) else { return OutlinePath(closed: closed, nodes: []) }
        // Fix each on-curve node's segment: count the handles before it.
        var i = 0
        while i < kept.count {
            if kept[i].type.isOnCurve {
                var handles: [Int] = []
                var j = i - 1
                while true {
                    let k = closed ? (j % kept.count + kept.count) % kept.count : j
                    guard k >= 0, k < kept.count, k != i, kept[k].type == .offcurve else { break }
                    handles.insert(k, at: 0)
                    j -= 1
                }
                let startIndex = closed ? ((j % kept.count) + kept.count) % kept.count : j
                if handles.isEmpty, kept[i].type == .curve, !(i == 0 && !closed) {
                    kept[i].type = .line
                    kept[i].smooth = false
                } else if handles.count == 1, kept[i].type == .curve, startIndex >= 0, startIndex < kept.count {
                    // One handle left (quadratic shape): the same curve with two handles.
                    let p0 = kept[startIndex], c = kept[handles[0]], p3 = kept[i]
                    let h1 = Node(x: p0.x + 2.0 / 3 * (c.x - p0.x), y: p0.y + 2.0 / 3 * (c.y - p0.y), type: .offcurve)
                    let h2 = Node(x: p3.x + 2.0 / 3 * (c.x - p3.x), y: p3.y + 2.0 / 3 * (c.y - p3.y), type: .offcurve)
                    kept[handles[0]] = h1
                    kept.insert(h2, at: handles[0] + 1)
                    if handles[0] < i { i += 1 }
                }
            }
            i += 1
        }
        // An open path does not start or end on a handle.
        if !closed {
            while kept.first?.type == .offcurve { kept.removeFirst() }
            while kept.last?.type == .offcurve { kept.removeLast() }
            if !kept.isEmpty, kept[0].type == .curve { kept[0].type = .line }
        }
        return OutlinePath(closed: closed, nodes: kept)
    }
}

extension OutlinePath {
    /// Join both tangents without changing handle lengths. A straight segment
    /// or a single axis-aligned handle establishes the direction of the join.
    public mutating func makeSmooth(at i: Int) {
        guard nodes.indices.contains(i), nodes[i].type.isOnCurve else { return }
        nodes[i].smooth = true
        let count = nodes.count
        func at(_ j: Int) -> Int? { closed ? (j % count + count) % count : (nodes.indices.contains(j) ? j : nil) }
        guard let prev = at(i - 1), let next = at(i + 1) else { return }
        let n = nodes[i]
        func unit(_ k: Int) -> (Double, Double, Double)? {
            let dx = nodes[k].x - n.x, dy = nodes[k].y - n.y, l = hypot(dx, dy)
            return l > 1e-9 ? (dx / l, dy / l, l) : nil
        }
        guard let a = unit(prev), let b = unit(next) else { return }
        let prevHandle = nodes[prev].type == .offcurve, nextHandle = nodes[next].type == .offcurve
        // Preserve an axis-aligned tangent at an extremum when only one
        // handle is still horizontal or vertical. Conflicting axes are a tie.
        let prevAxis = abs(a.0) < 1e-9 || abs(a.1) < 1e-9
        let nextAxis = abs(b.0) < 1e-9 || abs(b.1) < 1e-9
        let dx = b.0 - a.0, dy = b.1 - a.1
        let length = hypot(dx, dy)
        if prevHandle && (!nextHandle || (nextAxis && !prevAxis)) {
            nodes[prev].x = n.x - b.0 * a.2
            nodes[prev].y = n.y - b.1 * a.2
        } else if nextHandle && (!prevHandle || prevAxis != nextAxis || length < 1e-9) {
            // If both handles point the same way there is no bisector.
            // Keep the incoming tangent and flip the outgoing handle.
            nodes[next].x = n.x - a.0 * b.2
            nodes[next].y = n.y - a.1 * b.2
        } else if prevHandle && nextHandle {
            // Bisect the incoming and outgoing travel directions.
            nodes[prev].x = n.x - dx / length * a.2
            nodes[prev].y = n.y - dy / length * a.2
            nodes[next].x = n.x + dx / length * b.2
            nodes[next].y = n.y + dy / length * b.2
        }
    }
}

extension Layer {
    /// Converts the segment and keeps manual PostScript hints on their nodes.
    @discardableResult
    public mutating func convertLineToCurve(path: Int, endingAt end: Int, orthogonal: Bool, gridStep: Double) -> Bool {
        guard paths.indices.contains(path) else { return false }
        let before = self
        guard paths[path].convertLineToCurve(endingAt: end, orthogonal: orthogonal, gridStep: gridStep) else { return false }
        remapPostScriptHints(from: before)
        return true
    }
}
