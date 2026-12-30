import CoreGraphics
import Foundation

/// A path as a list of line and cubic segments (quadratic ones elevated).
struct PathSegments {
    var start: CGPointLike
    /// Each segment's control points after the start: one (line) or three (cubic).
    var segments: [[CGPointLike]]
    var closed: Bool

    init(start: CGPointLike, segments: [[CGPointLike]], closed: Bool) {
        self.start = start
        self.segments = segments
        self.closed = closed
    }

    init?(_ path: OutlinePath) {
        guard let first = path.nodes.firstIndex(where: { $0.type.isOnCurve }) else { return nil }
        let nodes = Array(path.nodes[first...] + path.nodes[..<first])
        start = nodes[0].point
        closed = path.closed
        segments = []
        var current = start
        var pending: [CGPointLike] = []
        func end(_ node: Node) {
            switch (node.type, pending.count) {
            case (.curve, 2):
                segments.append([pending[0], pending[1], node.point])
            case (.curve, 1), (.qcurve, 1):
                let q = pending[0]
                segments.append([CGPointLike(x: current.x + 2 * (q.x - current.x) / 3, y: current.y + 2 * (q.y - current.y) / 3),
                                 CGPointLike(x: node.x + 2 * (q.x - node.x) / 3, y: node.y + 2 * (q.y - node.y) / 3), node.point])
            case (.qcurve, let n) where n > 1:
                var s = current
                for (i, q) in pending.enumerated() {
                    let e = i == n - 1 ? node.point : CGPointLike(x: (q.x + pending[i + 1].x) / 2, y: (q.y + pending[i + 1].y) / 2)
                    segments.append([CGPointLike(x: s.x + 2 * (q.x - s.x) / 3, y: s.y + 2 * (q.y - s.y) / 3),
                                     CGPointLike(x: e.x + 2 * (q.x - e.x) / 3, y: e.y + 2 * (q.y - e.y) / 3), e])
                    s = e
                }
            default:
                segments.append([node.point])
            }
            pending.removeAll()
            current = node.point
        }
        for node in nodes.dropFirst() {
            if node.type.isOnCurve { end(node) } else { pending.append(node.point) }
        }
        if closed {
            // Two handles before the first node may be consecutive quadratic
            // controls with an implied midpoint, not a cubic closing segment.
            let cubic = pending.count == 2 && nodes[0].type != .qcurve
            end(Node(x: start.x, y: start.y, type: pending.isEmpty ? .line : (cubic ? .curve : .qcurve)))
        }
    }

    /// Back to nodes; a closed path starts on its first point with the type of the closing segment.
    var outline: OutlinePath {
        var nodes = [Node(x: start.x, y: start.y, type: .line)]
        for s in segments {
            if s.count == 3 {
                nodes += [Node(x: s[0].x, y: s[0].y, type: .offcurve), Node(x: s[1].x, y: s[1].y, type: .offcurve),
                          Node(x: s[2].x, y: s[2].y, type: .curve)]
            } else {
                nodes.append(Node(x: s[0].x, y: s[0].y, type: .line))
            }
        }
        if closed, nodes.count > 1, let last = nodes.last, abs(last.x - start.x) < 1e-9, abs(last.y - start.y) < 1e-9 {
            // The closing segment now ends on the first node (its handles stay last).
            nodes[0].type = last.type
            nodes.removeLast()
        }
        return OutlinePath(closed: closed, nodes: nodes)
    }
}

public enum PathBoolean: Sendable { case union, subtract, intersect }

extension Layer {

    func cgPath(of indices: [Int], includingOpen: Bool = false) -> CGPath {
        let result = CGMutablePath()
        for i in indices {
            guard let s = PathSegments(paths[i]), includingOpen || paths[i].closed else { continue }
            result.move(to: CGPoint(x: s.start.x, y: s.start.y))
            for seg in s.segments {
                if seg.count == 3 {
                    result.addCurve(to: CGPoint(x: seg[2].x, y: seg[2].y), control1: CGPoint(x: seg[0].x, y: seg[0].y),
                                    control2: CGPoint(x: seg[1].x, y: seg[1].y))
                } else {
                    result.addLine(to: CGPoint(x: seg[0].x, y: seg[0].y))
                }
            }
            if paths[i].closed { result.closeSubpath() }
        }
        return result
    }

    package static func outlines(from path: CGPath) -> [OutlinePath] {
        var result: [PathSegments] = []
        var current: PathSegments?
        var last = CGPointLike(x: 0, y: 0)
        func p(_ c: CGPoint) -> CGPointLike { CGPointLike(x: Double(c.x), y: Double(c.y)) }
        path.applyWithBlock { element in
            let e = element.pointee
            switch e.type {
            case .moveToPoint:
                if let c = current { result.append(c) }
                last = p(e.points[0])
                current = PathSegments(start: last, segments: [], closed: false)
            case .addLineToPoint:
                last = p(e.points[0])
                current?.segments.append([last])
            case .addQuadCurveToPoint:
                let q = p(e.points[0]), end = p(e.points[1])
                current?.segments.append([CGPointLike(x: last.x + 2 * (q.x - last.x) / 3, y: last.y + 2 * (q.y - last.y) / 3),
                                          CGPointLike(x: end.x + 2 * (q.x - end.x) / 3, y: end.y + 2 * (q.y - end.y) / 3), end])
                last = end
            case .addCurveToPoint:
                last = p(e.points[2])
                current?.segments.append([p(e.points[0]), p(e.points[1]), last])
            case .closeSubpath:
                if var c = current {
                    c.closed = true
                    if let end = c.segments.last?.last, abs(end.x - c.start.x) > 1e-9 || abs(end.y - c.start.y) > 1e-9 {
                        c.segments.append([c.start])
                    }
                    result.append(c)
                }
                current = nil
            @unknown default:
                break
            }
        }
        if let c = current { result.append(c) }
        return result.filter { !$0.segments.isEmpty }.map(\.outline)
    }

    /// Merges all closed paths into their union (overlaps removed); open paths stay.
    /// Directions are fixed first, so overlapping shapes add up even when they
    /// were drawn in opposite directions; only contours lying wholly inside
    /// another become counters (like skia-pathops' fix_winding).
    @available(macOS 14, *)
    public mutating func removeOverlap() {
        let closed = paths.indices.filter { paths[$0].closed }
        guard closed.count > 0 else { return }
        correctPathDirections()
        let merged = Layer.outlines(from: cgPath(of: closed).normalized(using: .winding))
        paths = paths.filter { !$0.closed } + merged
        correctPathDirections()
    }

    /// Union, difference (first paths minus the others) or intersection of path sets.
    @available(macOS 14, *)
    public mutating func combine(_ operation: PathBoolean, first: [Int], others: [Int]) {
        let a = cgPath(of: first), b = cgPath(of: others)
        let result: CGPath
        switch operation {
        case .union: result = a.union(b, using: .winding)
        case .subtract: result = a.subtracting(b, using: .winding)
        case .intersect: result = a.intersection(b, using: .winding)
        }
        let used = Set(first + others)
        paths = paths.indices.filter { !used.contains($0) }.map { paths[$0] } + Layer.outlines(from: result)
        correctPathDirections()
    }
}
