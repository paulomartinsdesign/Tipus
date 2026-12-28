import Foundation

/// Cutting paths with a straight line, like a knife tool.
extension Layer {

    /// Splits paths where the segment p0–p1 crosses them. A closed path cut in
    /// one place has coincident open ends. Two crossings make two closed
    /// paths joined along the cut. Open paths are split into pieces.
    @discardableResult
    public mutating func cut(from p0: CGPointLike, to p1: CGPointLike) -> Int {
        var result: [OutlinePath] = []
        var cutCount = 0
        var counts = [Int]()
        for path in paths {
            var pieces = Self.cut(path, p0, p1, depth: 0, done: [])
            if pieces.count > 1 || (path.closed && pieces.first?.closed == false) {
                cutCount += 1
                for i in pieces.indices { pieces[i].extra = path.extra }
            } else {
                pieces = [path]
            }
            counts.append(pieces.count)
            result += pieces
        }
        guard cutCount > 0 else { return 0 }
        if let order = validShapeOrder {
            var i = 0
            shapeOrder = order.map { kind -> String in
                guard kind == "P" else { return String(kind) }
                defer { i += 1 }
                return String(repeating: "P", count: counts[i])
            }.joined()
        }
        paths = result
        return cutCount
    }

    /// Crossings of the knife with a path: segment index, curve parameter and
    /// position along the knife (0…1).
    static func crossings(_ s: PathSegments, _ p0: CGPointLike, _ p1: CGPointLike) -> [(seg: Int, t: Double, u: Double)] {
        let dx = p1.x - p0.x, dy = p1.y - p0.y
        let length2 = dx * dx + dy * dy
        guard length2 > 0 else { return [] }
        // Signed distance from the knife line, and position along it.
        func d(_ p: CGPointLike) -> Double { ((p.x - p0.x) * dy - (p.y - p0.y) * dx) }
        func u(_ p: CGPointLike) -> Double { ((p.x - p0.x) * dx + (p.y - p0.y) * dy) / length2 }
        var out: [(Int, Double, Double)] = []
        var current = s.start
        for (i, seg) in s.segments.enumerated() {
            let pts = [current] + seg
            let ts: [Double]
            if seg.count == 1 {
                let (a, b) = (d(pts[0]), d(pts[1]))
                ts = a != b && (a == 0 || b == 0 || (a < 0) != (b < 0)) ? [a / (a - b)] : []
            } else {
                // d(B(t)) as a cubic polynomial in t.
                let q = pts.map(d)
                let c3 = -q[0] + 3 * q[1] - 3 * q[2] + q[3]
                let c2 = 3 * q[0] - 6 * q[1] + 3 * q[2]
                let c1 = -3 * q[0] + 3 * q[1]
                ts = cubicRoots(c3, c2, c1, q[0])
            }
            // A crossing at a segment's end is the next segment's start (t = 0).
            for t in ts where t >= -1e-6 && t < 1 - 1e-6 {
                let t = t < 1e-6 ? 0 : t
                let point = seg.count == 1
                    ? CGPointLike(x: pts[0].x + (pts[1].x - pts[0].x) * t, y: pts[0].y + (pts[1].y - pts[0].y) * t)
                    : OutlinePath.splitOnce(pts, t).0[3]
                let along = u(point)
                if along >= 0 && along <= 1 && !out.contains(where: { abs($0.2 - along) < 1e-6 }) {
                    out.append((i, t, along))
                }
            }
            current = seg.last!
        }
        return out
    }

    /// Real roots of a t³ + b t² + c t + d (lower degrees handled).
    static func cubicRoots(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> [Double] {
        if abs(a) < 1e-12 {
            if abs(b) < 1e-12 { return abs(c) < 1e-12 ? [] : [-d / c] }
            let disc = c * c - 4 * b * d
            guard disc >= 0 else { return [] }
            return [(-c + disc.squareRoot()) / (2 * b), (-c - disc.squareRoot()) / (2 * b)]
        }
        let (p, q, r) = (b / a, c / a, d / a)
        let A = q - p * p / 3, B = 2 * p * p * p / 27 - p * q / 3 + r
        let disc = B * B / 4 + A * A * A / 27
        var roots: [Double]
        if disc > 1e-14 {
            let s = (-B / 2 + disc.squareRoot()), t = (-B / 2 - disc.squareRoot())
            roots = [cbrt(s) + cbrt(t)]
        } else if disc > -1e-14 {
            let u = cbrt(-B / 2)
            roots = [2 * u, -u]
        } else {
            let rho = (-A * A * A / 27).squareRoot(), phi = acos(max(-1, min(1, -B / (2 * rho))))
            let m = 2 * cbrt(rho)
            roots = (0..<3).map { m * cos((phi + 2 * .pi * Double($0)) / 3) }
        }
        return roots.map { $0 - p / 3 }
    }

    /// `done`: positions along the knife already cut, whose crossings (on the new
    /// closing edges) are ignored.
    static func cut(_ path: OutlinePath, _ p0: CGPointLike, _ p1: CGPointLike, depth: Int, done: [Double]) -> [OutlinePath] {
        guard depth < 16, var s = PathSegments(path) else { return [path] }
        let hits = crossings(s, p0, p1).filter { hit in !done.contains { abs($0 - hit.u) < 1e-6 } }
            .sorted { $0.u < $1.u }
        guard !hits.isEmpty else { return [path] }
        if depth == 0, s.closed, hits.count == 1, let hit = hits.first {
            // Open at the intersection without rebuilding the untouched curves,
            // so their smooth flags, node names and custom data survive the cut.
            let indices = path.nodes.indices.filter { path.nodes[$0].type.isOnCurve }
            if indices.count == s.segments.count, !path.nodes.contains(where: { $0.type == .qcurve }) {
                var opened = path
                var index = indices[hit.seg]
                if hit.t > 0 {
                    let end = indices[(hit.seg + 1) % indices.count]
                    guard let split = path.insertingNode(segmentEnd: end, t: hit.t) else { return [path] }
                    opened = split.path
                    index = split.node
                }
                var start = opened.nodes[index]
                start.type = .line
                start.smooth = false
                opened.nodes[index].smooth = false
                opened.nodes = [start] + Array(opened.nodes[(index + 1)...]) + Array(opened.nodes[...index])
                opened.closed = false
                return [opened]
            }
        }
        guard !s.closed || depth == 0 || hits.count >= 2 else { return [path] }

        // Split the crossed segments (latest first so earlier indices stay valid)
        // and keep, for each cut, the index of the segment that ends there. A cut
        // on an existing node uses that node.
        let chosen = s.closed ? Array(hits.prefix(2)) : hits
        var ends: [Int] = []
        var upper = [Int: Double]()
        for hit in chosen.sorted(by: { ($0.seg, $0.t) > ($1.seg, $1.t) }) {
            if hit.t < 1e-6 {
                let previous = hit.seg == 0 ? (s.closed ? s.segments.count - 1 : -1) : hit.seg - 1
                if previous >= 0 && !ends.contains(previous) { ends.append(previous) }
                continue
            }
            // Two cuts of one cubic use parameters on successively shorter prefixes.
            let t = hit.t / (upper[hit.seg] ?? 1)
            upper[hit.seg] = hit.t
            let startPoint = hit.seg == 0 ? s.start : s.segments[hit.seg - 1].last!
            let seg = s.segments[hit.seg]
            if seg.count == 1 {
                let m = CGPointLike(x: startPoint.x + (seg[0].x - startPoint.x) * t,
                                    y: startPoint.y + (seg[0].y - startPoint.y) * t)
                s.segments.replaceSubrange(hit.seg...hit.seg, with: [[m], seg])
            } else {
                let (a, b) = OutlinePath.splitOnce([startPoint] + seg, t)
                s.segments.replaceSubrange(hit.seg...hit.seg, with: [Array(a.dropFirst()), Array(b.dropFirst())])
            }
            ends = ends.map { $0 >= hit.seg ? $0 + 1 : $0 }
            ends.append(hit.seg)
        }
        ends.sort()

        if s.closed, ends.count == 1, let end = ends.first, depth == 0, hits.count == 1 {
            let chain = Array(s.segments[(end + 1)...]) + Array(s.segments[...end])
            return [PathSegments(start: s.segments[end].last!, segments: chain, closed: false).outline]
        }
        if !s.closed {
            var pieces: [OutlinePath] = []
            var start = s.start, from = 0
            for e in ends + [s.segments.count - 1] where e >= from {
                let piece = PathSegments(start: start, segments: Array(s.segments[from...e]), closed: false)
                pieces.append(piece.outline)
                start = s.segments[e].last!
                from = e + 1
            }
            return pieces.filter { $0.nodes.count > 1 }
        }
        guard ends.count == 2, ends[0] < ends[1] else { return [path] }
        let (a, b) = (ends[0], ends[1])
        let pa = s.segments[a].last!, pb = s.segments[b].last!
        // Piece 1: from cut A to cut B along the path, closed with the cut line.
        let first = PathSegments(start: pa, segments: Array(s.segments[(a + 1)...b]) + [[pa]], closed: true)
        // Piece 2: from cut B around the end of the path to cut A.
        var rest = Array(s.segments[(b + 1)...]) + Array(s.segments[...a])
        rest.append([pb])
        let second = PathSegments(start: pb, segments: rest, closed: true)
        let pieces = [first.outline, second.outline]
        guard hits.count > 2 else { return pieces }
        let cutHere = done + chosen.map(\.u)
        return pieces.flatMap { cut($0, p0, p1, depth: depth + 1, done: cutHere) }
    }
}

extension FontDocument {
    /// Where a measuring line crosses the layer's outlines (components
    /// included), ordered from `p0` to `p1`.
    public func measureCrossings(layer: Layer, from p0: CGPointLike, to p1: CGPointLike) -> [CGPointLike] {
        let dx = p1.x - p0.x, dy = p1.y - p0.y
        let us = decomposedPaths(of: layer).compactMap(PathSegments.init)
            .flatMap { Layer.crossings($0, p0, p1).map(\.u) }
            .sorted()
        var unique: [Double] = []
        for u in us where unique.last.map({ u - $0 > 1e-6 }) ?? true { unique.append(u) }
        return unique.map { CGPointLike(x: p0.x + dx * $0, y: p0.y + dy * $0) }
    }
}
