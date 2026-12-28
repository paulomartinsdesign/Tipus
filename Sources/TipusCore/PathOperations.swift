import Foundation

/// Path clean-up and construction: direction, extremes, tidying, knife cuts and
/// primitives. Paths use the PostScript convention (outer contours run
/// counter-clockwise, counters clockwise).
extension OutlinePath {

    /// The outline as a polygon, each curve sampled in 8 steps.
    var flattenedPolygon: [CGPointLike] {
        guard let s = PathSegments(self) else { return nodes.map(\.point) }
        var points = [s.start]
        var current = s.start
        for seg in s.segments {
            if seg.count == 3 {
                for k in 1...8 {
                    let t = Double(k) / 8, mt = 1 - t
                    let a = mt * mt * mt, b = 3 * mt * mt * t, c = 3 * mt * t * t, d = t * t * t
                    points.append(CGPointLike(x: a * current.x + b * seg[0].x + c * seg[1].x + d * seg[2].x,
                                              y: a * current.y + b * seg[0].y + c * seg[1].y + d * seg[2].y))
                }
            } else {
                points.append(seg[0])
            }
            current = seg.last!
        }
        if points.count > 1, let last = points.last, last == s.start { points.removeLast() }
        return points
    }

    /// Signed area of the node polygon (positive = counter-clockwise).
    public var signedArea: Double {
        let n = nodes
        return n.indices.reduce(0.0) { sum, i in
            let a = n[i], b = n[(i + 1) % n.count]
            return sum + (a.x * b.y - b.x * a.y) / 2
        }
    }

    /// The same outline traced the other way; segment types move to the nodes
    /// that end each segment.
    public func reversed() -> OutlinePath {
        guard nodes.count > 1 else { return self }
        var result = self
        let n = nodes
        if closed {
            // Each on-curve keeps the type of the segment that now ends at it,
            // which is the segment that used to start there.
            let count = n.count
            var out: [Node] = []
            for k in 0..<count {
                var node = n[(count - k) % count]
                if node.type.isOnCurve {
                    // The segment ending at this node is the old one that started here:
                    // its type is the type of the next on-curve in the old order.
                    let start = (count - k) % count
                    var j = (start + 1) % count
                    while !n[j].type.isOnCurve { j = (j + 1) % count }
                    node.type = n[j].type
                }
                out.append(node)
            }
            result.nodes = out
        } else {
            var out = Array(n.reversed())
            var segmentTypes = n.filter(\.type.isOnCurve).dropFirst().map(\.type).reversed().makeIterator()
            for i in out.indices where out[i].type.isOnCurve {
                if i == out.startIndex { out[i].type = .line } else { out[i].type = segmentTypes.next() ?? .line }
            }
            result.nodes = out
        }
        return result
    }

    /// Cubic segments as (index of the end node, start, handle, handle, end).
    func cubicSegments() -> [(end: Int, points: [CGPointLike])] {
        guard let first = nodes.firstIndex(where: { $0.type.isOnCurve }) else { return [] }
        var result: [(Int, [CGPointLike])] = []
        let count = nodes.count
        var i = first
        repeat {
            var j = (i + 1) % count
            var handles: [CGPointLike] = []
            while !nodes[j].type.isOnCurve {
                handles.append(nodes[j].point)
                j = (j + 1) % count
            }
            if nodes[j].type == .curve && handles.count == 2 && (closed || j > i) {
                result.append((j, [nodes[i].point, handles[0], handles[1], nodes[j].point]))
            }
            if !closed && j <= i { break }
            i = j
        } while i != first
        return result
    }

    /// Adds on-curve nodes at the horizontal and vertical extremes of curves.
    public func addingExtremes() -> OutlinePath {
        var result = self
        // Work from the last segment backwards so indices stay valid.
        for (end, p) in cubicSegments().sorted(by: { $0.end > $1.end }) {
            let ts = (CurveBounds.extremes(p[0].x, p[1].x, p[2].x, p[3].x) + CurveBounds.extremes(p[0].y, p[1].y, p[2].y, p[3].y))
                .filter { $0 > 0.01 && $0 < 0.99 }.sorted()
            var unique: [Double] = []
            for t in ts where unique.last.map({ t - $0 > 0.01 }) ?? true { unique.append(t) }
            guard !unique.isEmpty else { continue }
            let pieces = Self.split(p, at: unique)
            var new: [Node] = []
            for (k, piece) in pieces.enumerated() {
                new.append(Node(x: piece[1].x, y: piece[1].y, type: .offcurve))
                new.append(Node(x: piece[2].x, y: piece[2].y, type: .offcurve))
                if k < pieces.count - 1 {
                    new.append(Node(x: piece[3].x, y: piece[3].y, type: .curve, smooth: true))
                }
            }
            // Replace the two handles before `end` with the split segment.
            let count = result.nodes.count
            let h1 = (end - 2 + count) % count
            if h1 < end {
                result.nodes.replaceSubrange(h1..<end, with: new)
            } else {
                // The handles wrap around the start of a closed path.
                result.nodes.removeSubrange(h1..<count)
                result.nodes.removeSubrange(0..<end)
                result.nodes.append(contentsOf: new)
            }
        }
        return result
    }

    static func nearestCubicParameter(_ p: [CGPointLike], x: Double, y: Double) -> Double {
        // Coarse sampling, then a finer look around the best sample.
        var bestT = 0.0, bestD = Double.infinity
        for k in 0...48 {
            let t = Double(k) / 48, q = Self.point(p, t)
            let d = hypot(q.x - x, q.y - y)
            if d < bestD { bestD = d; bestT = t }
        }
        var lo = max(0, bestT - 1.0 / 48), hi = min(1, bestT + 1.0 / 48)
        for _ in 0..<20 {
            let a = lo + (hi - lo) / 3, b = hi - (hi - lo) / 3
            let pa = Self.point(p, a), pb = Self.point(p, b)
            if hypot(pa.x - x, pa.y - y) < hypot(pb.x - x, pb.y - y) { hi = b } else { lo = a }
        }
        return (lo + hi) / 2
    }

    /// The point of a segment nearest to (x, y): the segment (by its end
    /// node), the parameter on it and the distance. Lines and cubic curves.
    public func nearestSegmentPoint(toX x: Double, y: Double) -> (end: Int, t: Double, distance: Double)? {
        var best: (Int, Double, Double)?
        func consider(_ end: Int, _ t: Double, _ px: Double, _ py: Double) {
            let d = hypot(px - x, py - y)
            if best == nil || d < best!.2 { best = (end, t, d) }
        }
        for (end, p) in cubicSegments() {
            let t = Self.nearestCubicParameter(p, x: x, y: y), q = Self.point(p, t)
            consider(end, t, q.x, q.y)
        }
        for end in nodes.indices where nodes[end].type == .line {
            let start = end > 0 ? end - 1 : (closed ? nodes.count - 1 : -1)
            guard start >= 0, nodes[start].type.isOnCurve else { continue }
            let a = nodes[start], b = nodes[end]
            let dx = b.x - a.x, dy = b.y - a.y, len2 = dx * dx + dy * dy
            let t = len2 == 0 ? 0 : max(0, min(1, ((x - a.x) * dx + (y - a.y) * dy) / len2))
            consider(end, t, a.x + dx * t, a.y + dy * t)
        }
        return best.map { (end: $0.0, t: $0.1, distance: $0.2) }
    }

    /// The cubic's point at `t`.
    static func point(_ p: [CGPointLike], _ t: Double) -> CGPointLike {
        let mt = 1 - t, a = mt * mt * mt, b = 3 * mt * mt * t, c = 3 * mt * t * t, d = t * t * t
        return CGPointLike(x: a * p[0].x + b * p[1].x + c * p[2].x + d * p[3].x, y: a * p[0].y + b * p[1].y + c * p[2].y + d * p[3].y)
    }

    /// Parameters of a cubic's extremes (horizontal and vertical) and
    /// inflections, inside the segment.
    public func specialParameters(segmentEnd end: Int) -> [Double] {
        guard let p = cubicSegments().first(where: { $0.end == end })?.points else { return [] }
        var ts = CurveBounds.extremes(p[0].x, p[1].x, p[2].x, p[3].x) + CurveBounds.extremes(p[0].y, p[1].y, p[2].y, p[3].y)
        // Inflections: B'(t) × B''(t) = 0, a quadratic in t.
        let a = CGPointLike(x: p[1].x - p[0].x, y: p[1].y - p[0].y)
        let b = CGPointLike(x: p[2].x - p[1].x - a.x, y: p[2].y - p[1].y - a.y)
        let c = CGPointLike(x: p[3].x - p[2].x - (p[2].x - p[1].x) - b.x, y: p[3].y - p[2].y - (p[2].y - p[1].y) - b.y)
        let qa = b.x * c.y - b.y * c.x, qb = a.x * c.y - a.y * c.x, qc = a.x * b.y - a.y * b.x
        if abs(qa) > 1e-12 {
            let disc = qb * qb - 4 * qa * qc
            if disc >= 0 { ts += [(-qb + disc.squareRoot()) / (2 * qa), (-qb - disc.squareRoot()) / (2 * qa)] }
        } else if abs(qb) > 1e-12 {
            ts.append(-qc / qb)
        }
        var unique: [Double] = []
        for t in ts.filter({ $0 > 0.001 && $0 < 0.999 }).sorted() where unique.last.map({ t - $0 > 1e-6 }) ?? true {
            unique.append(t)
        }
        return unique
    }

    /// Adds an on-curve node on the segment ending at `end`, at parameter
    /// `t` (a curve is split there, keeping its shape; the new node is smooth).
    /// Returns the path and the new node's index.
    public func insertingNode(segmentEnd end: Int, t: Double) -> (path: OutlinePath, node: Int)? {
        guard nodes.indices.contains(end), t > 0, t < 1 else { return nil }
        var result = self
        if nodes[end].type == .line {
            let start = end > 0 ? end - 1 : nodes.count - 1
            let a = nodes[start], b = nodes[end]
            result.nodes.insert(Node(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t, type: .line), at: end)
            return (result, end)
        }
        guard let p = cubicSegments().first(where: { $0.end == end })?.points else { return nil }
        let pieces = Self.split(p, at: [t])
        let new = [Node(x: pieces[0][1].x, y: pieces[0][1].y, type: .offcurve), Node(x: pieces[0][2].x, y: pieces[0][2].y, type: .offcurve),
                   Node(x: pieces[0][3].x, y: pieces[0][3].y, type: .curve, smooth: true),
                   Node(x: pieces[1][1].x, y: pieces[1][1].y, type: .offcurve), Node(x: pieces[1][2].x, y: pieces[1][2].y, type: .offcurve)]
        let count = nodes.count, h1 = (end - 2 + count) % count
        if h1 < end {
            result.nodes.replaceSubrange(h1..<end, with: new)
            return (result, h1 + 2)
        }
        // The handles wrap around the start of a closed path.
        result.nodes.removeSubrange(h1..<count)
        result.nodes.removeSubrange(0..<end)
        result.nodes.append(contentsOf: new)
        return (result, result.nodes.count - 3)
    }

    /// Cubic split at increasing parameters (de Casteljau).
    static func split(_ p: [CGPointLike], at ts: [Double]) -> [[CGPointLike]] {
        var pieces: [[CGPointLike]] = []
        var rest = p, consumed = 0.0
        for t in ts {
            let local = (t - consumed) / (1 - consumed)
            let (a, b) = splitOnce(rest, local)
            pieces.append(a)
            rest = b
            consumed = t
        }
        pieces.append(rest)
        return pieces
    }

    static func splitOnce(_ p: [CGPointLike], _ t: Double) -> ([CGPointLike], [CGPointLike]) {
        func lerp(_ a: CGPointLike, _ b: CGPointLike) -> CGPointLike {
            CGPointLike(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
        }
        let ab = lerp(p[0], p[1]), bc = lerp(p[1], p[2]), cd = lerp(p[2], p[3])
        let abc = lerp(ab, bc), bcd = lerp(bc, cd), mid = lerp(abc, bcd)
        return ([p[0], ab, abc, mid], [mid, bcd, cd, p[3]])
    }

    /// Removes repeated nodes, line nodes in the middle of a straight run and
    /// handles that sit on their on-curve (turning such curves into lines).
    public func tidied(tolerance: Double = 0.01) -> OutlinePath {
        var n = nodes
        func same(_ a: Node, _ b: Node) -> Bool { abs(a.x - b.x) <= tolerance && abs(a.y - b.y) <= tolerance }
        // Curves whose handles both sit on the segment ends become lines.
        var i = 0
        while i < n.count, n.count > 3 {
            if n[i].type == .curve, n.count >= 3 {
                let h2 = (i - 1 + n.count) % n.count, h1 = (i - 2 + n.count) % n.count, s = (i - 3 + n.count) % n.count
                if n[h1].type == .offcurve, n[h2].type == .offcurve, n[s].type.isOnCurve,
                   same(n[h1], n[s]) || same(n[h1], n[i]), same(n[h2], n[i]) || same(n[h2], n[s]),
                   closed || i >= 3 {
                    n[i].type = .line
                    n.remove(at: max(h1, h2))
                    n.remove(at: min(h1, h2))
                    i = 0
                    continue
                }
            }
            i += 1
        }
        // Repeated on-curve points and collinear line nodes.
        var changed = true
        while changed && n.count > 2 {
            changed = false
            for k in n.indices {
                let prev = n[(k - 1 + n.count) % n.count], next = n[(k + 1) % n.count]
                guard closed || (k > 0 && k < n.count - 1) else { continue }
                if n[k].type == .line && prev.type.isOnCurve && same(n[k], prev) {
                    n.remove(at: k); changed = true; break
                }
                if n[k].type == .line && next.type == .line && prev.type.isOnCurve {
                    let cross = (n[k].x - prev.x) * (next.y - prev.y) - (n[k].y - prev.y) * (next.x - prev.x)
                    let len = hypot(next.x - prev.x, next.y - prev.y)
                    if len > 0, abs(cross) / len <= tolerance,
                       (n[k].x - prev.x) * (next.x - n[k].x) + (n[k].y - prev.y) * (next.y - n[k].y) >= 0 {
                        n.remove(at: k); changed = true; break
                    }
                }
            }
        }
        var result = self
        result.nodes = n
        return result
    }

    /// A closed rectangle, counter-clockwise from the bottom left.
    public static func rectangle(x0: Double, y0: Double, x1: Double, y1: Double) -> OutlinePath {
        let (l, r, b, t) = (min(x0, x1), max(x0, x1), min(y0, y1), max(y0, y1))
        return OutlinePath(closed: true, nodes: [(l, b), (r, b), (r, t), (l, t)].map { Node(x: $0.0, y: $0.1, type: .line) })
    }

    /// A closed ellipse in the box, four curves with handles at the usual 0.5523 ratio.
    public static func ellipse(x0: Double, y0: Double, x1: Double, y1: Double) -> OutlinePath {
        let (cx, cy) = ((x0 + x1) / 2, (y0 + y1) / 2)
        let (rx, ry) = (abs(x1 - x0) / 2, abs(y1 - y0) / 2)
        let (kx, ky) = (0.5522847498 * rx, 0.5522847498 * ry)
        // Counter-clockwise from the right point; each list is handle, handle, on-curve.
        let segments: [[(Double, Double)]] = [
            [(cx + kx, cy - ry), (cx + rx, cy - ky), (cx + rx, cy)],   // bottom → right
            [(cx + rx, cy + ky), (cx + kx, cy + ry), (cx, cy + ry)],   // right → top
            [(cx - kx, cy + ry), (cx - rx, cy + ky), (cx - rx, cy)],   // top → left
            [(cx - rx, cy - ky), (cx - kx, cy - ry), (cx, cy - ry)],   // left → bottom
        ]
        let nodes = segments.flatMap { seg in
            [Node(x: seg[0].0, y: seg[0].1, type: .offcurve), Node(x: seg[1].0, y: seg[1].1, type: .offcurve),
             Node(x: seg[2].0, y: seg[2].1, type: .curve, smooth: true)]
        }
        return OutlinePath(closed: true, nodes: nodes)
    }
}

extension Layer {
    /// Only full containment makes a counter. An overlapping pair must
    /// keep both contours positive, even if one starts inside the other.
    public mutating func correctPathDirections() {
        let closed = paths.indices.filter { paths[$0].closed && paths[$0].nodes.count > 2 }
        let polygons = paths.map { $0.closed ? $0.flattenedPolygon : [] }
        let bounds = polygons.map { points -> CGRect in
            guard let first = points.first else { return .null }
            var left = first.x, right = first.x, bottom = first.y, top = first.y
            for p in points.dropFirst() {
                left = min(left, p.x)
                right = max(right, p.x)
                bottom = min(bottom, p.y)
                top = max(top, p.y)
            }
            return CGRect(x: left, y: bottom, width: right - left, height: top - bottom)
        }
        let areas = paths.map(\.signedArea)
        for i in closed where areas[i] != 0 && !bounds[i].isEmpty {
            let points = polygons[i]
            var depth = 0
            for j in closed where i != j && bounds[j].contains(bounds[i]) {
                // Equal duplicates cannot contain each other. Test whole
                // edges too: both ends can sit inside the arms of a U.
                if bounds[j] == bounds[i] && abs(areas[j]) <= abs(areas[i]) { continue }
                let outer = polygons[j]
                if points.allSatisfy({ Self.contains($0, outer) }) && !Self.edgesCross(points, outer) {
                    depth += 1
                }
            }
            if (areas[i] > 0) != depth.isMultiple(of: 2) { paths[i] = paths[i].reversed() }
        }
    }

    /// Use the same tolerance for boundary hits and crossings. Two sampled
    /// tangent curves can be collinear to within floating-point roundoff.
    private static func side(_ a: CGPointLike, _ b: CGPointLike, _ c: CGPointLike) -> Int {
        let dx = b.x - a.x, dy = b.y - a.y
        let cross = dx * (c.y - a.y) - dy * (c.x - a.x)
        let tolerance = 1e-9 * max(abs(dx), abs(dy))
        if abs(cross) <= tolerance { return 0 }
        return cross > 0 ? 1 : -1
    }

    /// Strict crossings. An inner contour may touch an outer edge.
    static func edgesCross(_ p: [CGPointLike], _ q: [CGPointLike]) -> Bool {
        for i in p.indices {
            let a = p[i], b = p[(i + 1) % p.count]
            let minX = min(a.x, b.x), maxX = max(a.x, b.x), minY = min(a.y, b.y), maxY = max(a.y, b.y)
            for j in q.indices {
                let c = q[j], d = q[(j + 1) % q.count]
                if max(c.x, d.x) < minX || min(c.x, d.x) > maxX || max(c.y, d.y) < minY || min(c.y, d.y) > maxY { continue }
                if side(a, b, c) * side(a, b, d) < 0 && side(c, d, a) * side(c, d, b) < 0 { return true }
            }
        }
        return false
    }

    static func contains(_ p: CGPointLike, _ polygon: [CGPointLike]) -> Bool {
        var inside = false
        var j = polygon.count - 1
        for i in polygon.indices {
            let a = polygon[i], b = polygon[j]
            if p.x >= min(a.x, b.x), p.x <= max(a.x, b.x),
               p.y >= min(a.y, b.y), p.y <= max(a.y, b.y),
               side(a, b, p) == 0 {
                return true
            }
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
            j = i
        }
        return inside
    }
}
