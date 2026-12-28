import Foundation

// Open corners: the segments either side of a corner run past each other and a
// short line joins their ends, so the corner reads as two crossing strokes.
// Export erases them again.
//
// `OpenCorners.erase` and `OpenCorners.crossing` are ported from glyphsLib
// 6.16.2, `glyphsLib/filters/eraseOpenCorners.py`,
// licensed under the Apache License, Version 2.0 (LICENSES/Apache-2.0.txt).
// Modified: Swift port working on segment arrays instead of a pen; own
// segment intersection code. Same rule, so fontmake and the native exporter
// close the same corners.

extension OutlinePath {

    /// The corner at on-curve node `index` opened: the incoming segment runs
    /// `overlap` units past the corner, the outgoing one starts `overlap` units
    /// before it, and a line joins the two ends. Closed paths only; lines and
    /// cubic segments. Nil when the node cannot be opened.
    public func openingCorner(at index: Int, overlap: Double? = nil) -> OutlinePath? {
        guard closed, nodes.indices.contains(index), nodes[index].type.isOnCurve,
              nodes.filter(\.type.isOnCurve).count >= 2 else { return nil }
        // Rotate so the corner is last: outgoing handles first, incoming handles before the end.
        let rotated = Array(nodes[(index + 1)...] + nodes[...index])
        let corner = rotated.last!
        let outCount = rotated.prefix { !$0.type.isOnCurve }.count
        let inCount = rotated.dropLast().reversed().prefix { !$0.type.isOnCurve }.count
        guard outCount == 0 || outCount == 2, inCount == 0 || inCount == 2,
              corner.type == (inCount == 2 ? .curve : .line) else { return nil }
        let next = rotated[outCount]
        guard next.type == (outCount == 2 ? .curve : .line) else { return nil }
        let prevIndex = rotated.count - 2 - inCount
        let incoming = [rotated[prevIndex].point] + rotated[(prevIndex + 1)..<(rotated.count - 1)].map(\.point) + [corner.point]
        let outgoing = [corner.point] + rotated[0..<outCount].map(\.point) + [next.point]

        let shorter = min(OpenCorners.length(incoming), OpenCorners.length(outgoing))
        let d = overlap ?? min(20, shorter / 4)
        guard d > 0, shorter > 0 else { return nil }
        let newIn = OpenCorners.extend(incoming, atEndBy: d)
        let newOut = OpenCorners.extend(outgoing, atStartBy: d)

        var result: [Node] = []
        for p in newOut.dropFirst().dropLast() { result.append(Node(x: p.x, y: p.y, type: .offcurve)) }
        result += rotated[outCount...prevIndex]
        for p in newIn.dropFirst().dropLast() { result.append(Node(x: p.x, y: p.y, type: .offcurve)) }
        result.append(Node(x: newIn.last!.x, y: newIn.last!.y, type: corner.type))
        result.append(Node(x: newOut[0].x, y: newOut[0].y, type: .line))
        var path = self
        path.nodes = result
        return path
    }

    /// The path with its open corners closed: where the segments either side of
    /// a short line cross, they are cut at the crossing and the line goes.
    /// Returns the path unchanged when it has none.
    public func erasingOpenCorners() -> OutlinePath {
        guard closed, let s = PathSegments(self) else { return self }
        var segs: [[CGPointLike]] = []
        var current = s.start
        for seg in s.segments {
            segs.append([current] + seg)
            current = seg.last!
        }
        // Like a pen's closePath: no zero-length closing line.
        if let last = segs.last, last.count == 2, last[0] == last[1] { segs.removeLast() }
        guard let erased = OpenCorners.erase(segs) else { return self }
        var out: [Node] = []
        for seg in erased {
            for p in seg.dropFirst().dropLast() { out.append(Node(x: p.x, y: p.y, type: .offcurve)) }
            let end = seg.last!
            let smooth = nodes.first { $0.type.isOnCurve && $0.point == end }?.smooth ?? false
            out.append(Node(x: end.x, y: end.y, type: seg.count == 4 ? .curve : .line, smooth: smooth))
        }
        var path = self
        path.nodes = out
        return path
    }
}

extension Layer {
    /// Erases the open corners of every closed path; true when any changed.
    @discardableResult
    public mutating func eraseOpenCorners() -> Bool {
        var changed = false
        for i in paths.indices {
            let erased = paths[i].erasingOpenCorners()
            if erased != paths[i] { paths[i] = erased; changed = true }
        }
        return changed
    }
}

enum OpenCorners {
    typealias P = CGPointLike

    static func point(_ seg: [P], _ t: Double) -> P {
        seg.count == 2 ? P(x: seg[0].x + (seg[1].x - seg[0].x) * t, y: seg[0].y + (seg[1].y - seg[0].y) * t)
                       : OutlinePath.splitOnce(seg, t).0[3]
    }

    static func split(_ seg: [P], _ t: Double) -> ([P], [P]) {
        if seg.count == 2 {
            let m = point(seg, t)
            return ([seg[0], m], [m, seg[1]])
        }
        return OutlinePath.splitOnce(seg, t)
    }

    /// Length of the control polygon and chord averaged (good enough to size an overlap).
    static func length(_ seg: [P]) -> Double {
        func dist(_ a: P, _ b: P) -> Double { ((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)).squareRoot() }
        let chord = dist(seg.first!, seg.last!)
        guard seg.count == 4 else { return chord }
        return (chord + dist(seg[0], seg[1]) + dist(seg[1], seg[2]) + dist(seg[2], seg[3])) / 2
    }

    /// The same line or cubic continued past its end (de Casteljau at t > 1).
    static func extend(_ seg: [P], atEndBy d: Double) -> [P] {
        split(seg, 1 + d / length(seg)).0
    }

    /// The same line or cubic continued before its start (de Casteljau at t < 0).
    static func extend(_ seg: [P], atStartBy d: Double) -> [P] {
        split(seg, -d / length(seg)).1
    }

    // MARK: - Erasing (rule from glyphsLib's eraseOpenCorners)

    static func erase(_ input: [[P]]) -> [[P]]? {
        var segs = input
        var affected = false
        var ix = 0
        while segs.count > 2 && ix < segs.count {
            let prev = (ix - 1 + segs.count) % segs.count, next = (ix + 1) % segs.count
            guard segs[ix].count == 2, let (t1, t2) = crossing(segs[prev], segs[ix], segs[next]) else {
                ix += 1
                continue
            }
            segs[prev] = split(segs[prev], t1).0
            segs[next] = split(segs[next], t2).1
            segs[next][0] = segs[prev].last!
            segs.remove(at: ix)
            affected = true
            ix = 0
        }
        return affected ? segs : nil
    }

    static func isLeft(_ line: [P], _ p: P) -> Bool {
        let a = line[0], b = line[1]
        return (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x) >= 0
    }

    /// Where the segments either side of `line` cross, when `line` joins an open corner.
    static func crossing(_ prev: [P], _ line: [P], _ next: [P]) -> (Double, Double)? {
        guard !isLeft(line, prev[prev.count - 2]), !isLeft(line, next[1]),
              let hit = intersections(prev, next).first else { return nil }
        // 0 at the open corner, 1 far from it, on both sides.
        let t1 = 1 - hit.0, t2 = hit.1
        let near = (t1 < 0.5 && t2 < 0.5) || (t1 < 0.3 && t2 < 0.99) || (t1 < 0.99 && t2 < 0.3)
        return near && t1 > 0.001 && t2 > 0.001 ? hit : nil
    }

    /// Parameters (on `a`, on `b`) where two lines or cubics cross, in 0…1.
    static func intersections(_ a: [P], _ b: [P]) -> [(Double, Double)] {
        switch (a.count, b.count) {
        case (2, 2):
            let d1 = P(x: a[1].x - a[0].x, y: a[1].y - a[0].y), d2 = P(x: b[1].x - b[0].x, y: b[1].y - b[0].y)
            let den = d1.x * d2.y - d1.y * d2.x
            guard abs(den) > 1e-12 else { return [] }
            let ox = b[0].x - a[0].x, oy = b[0].y - a[0].y
            let t = (ox * d2.y - oy * d2.x) / den, u = (ox * d1.y - oy * d1.x) / den
            return (0...1).contains(t) && (0...1).contains(u) ? [(t, u)] : []
        case (2, _):
            return lineCurve(a, b).map { ($0.0, $0.1) }
        case (_, 2):
            return lineCurve(b, a).map { ($0.1, $0.0) }
        default:
            var out: [(Double, Double)] = []
            curveCurve(a, 0, 1, b, 0, 1, depth: 0, into: &out)
            return out
        }
    }

    /// (t on the line, t on the cubic).
    private static func lineCurve(_ line: [P], _ c: [P]) -> [(Double, Double)] {
        let dx = line[1].x - line[0].x, dy = line[1].y - line[0].y
        let len2 = dx * dx + dy * dy
        guard len2 > 0 else { return [] }
        let q = c.map { ($0.x - line[0].x) * dy - ($0.y - line[0].y) * dx }
        let roots = Layer.cubicRoots(-q[0] + 3 * q[1] - 3 * q[2] + q[3], 3 * q[0] - 6 * q[1] + 3 * q[2],
                                     -3 * q[0] + 3 * q[1], q[0])
        return roots.filter { (0...1).contains($0) }.sorted().compactMap { t in
            let p = point(c, t)
            let u = ((p.x - line[0].x) * dx + (p.y - line[0].y) * dy) / len2
            return (0...1).contains(u) ? (u, t) : nil
        }
    }

    private static func bounds(_ c: [P]) -> (Double, Double, Double, Double) {
        (c.map(\.x).min()!, c.map(\.y).min()!, c.map(\.x).max()!, c.map(\.y).max()!)
    }

    /// Bounding-box subdivision until both pieces are tiny, in fontTools' order
    /// (the first hit decides which crossing an open corner uses).
    private static func curveCurve(_ a: [P], _ a0: Double, _ a1: Double, _ b: [P], _ b0: Double, _ b1: Double,
                                   depth: Int, into out: inout [(Double, Double)]) {
        let ba = bounds(a), bb = bounds(b)
        guard ba.0 <= bb.2 + 1e-9, bb.0 <= ba.2 + 1e-9, ba.1 <= bb.3 + 1e-9, bb.1 <= ba.3 + 1e-9, out.count < 16 else { return }
        let size = max(ba.2 - ba.0, ba.3 - ba.1, bb.2 - bb.0, bb.3 - bb.1)
        if size < 1e-7 || depth > 48 {
            let t = (a0 + a1) / 2, u = (b0 + b1) / 2
            if !out.contains(where: { abs($0.0 - t) < 1e-5 && abs($0.1 - u) < 1e-5 }) { out.append((t, u)) }
            return
        }
        let (a1s, a2s) = OutlinePath.splitOnce(a, 0.5), (b1s, b2s) = OutlinePath.splitOnce(b, 0.5)
        let am = (a0 + a1) / 2, bm = (b0 + b1) / 2
        curveCurve(a1s, a0, am, b1s, b0, bm, depth: depth + 1, into: &out)
        curveCurve(a2s, am, a1, b1s, b0, bm, depth: depth + 1, into: &out)
        curveCurve(a1s, a0, am, b2s, bm, b1, depth: depth + 1, into: &out)
        curveCurve(a2s, am, a1, b2s, bm, b1, depth: depth + 1, into: &out)
    }
}
