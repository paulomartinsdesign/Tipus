import CoreGraphics

/// Geometry for the pointer overlay. Build once per edited layer, not per frame.
package struct StemProbe {
    package struct Span: Equatable {
        package let start: CGPoint
        package let end: CGPoint
        package var length: CGFloat { hypot(end.x - start.x, end.y - start.y) }
    }

    private struct Edge {
        let points: [CGPointLike]
        let bounds: CGRect

        init(_ points: [CGPointLike]) {
            self.points = points
            let xs = points.map(\.x), ys = points.map(\.y)
            let left = xs.min()!, bottom = ys.min()!
            bounds = CGRect(x: left, y: bottom, width: xs.max()! - left, height: ys.max()! - bottom)
        }

        /// Project onto the edge itself, never onto its control polygon.
        func projection(_ p: CGPoint) -> (point: CGPoint, normal: CGVector)? {
            let a = points[0], b = points.last!
            let point: CGPoint
            let dx: Double, dy: Double
            if points.count == 2 {
                dx = b.x - a.x
                dy = b.y - a.y
                let d = dx * dx + dy * dy
                guard d > 0 else { return nil }
                let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / d))
                point = CGPoint(x: a.x + t * dx, y: a.y + t * dy)
            } else {
                let t = OutlinePath.nearestCubicParameter(points, x: p.x, y: p.y)
                let q = OutlinePath.point(points, t)
                point = CGPoint(x: q.x, y: q.y)
                // A symmetric secant also handles a zero-length end handle.
                let low = OutlinePath.point(points, max(0, t - 0.00001))
                let high = OutlinePath.point(points, min(1, t + 0.00001))
                dx = high.x - low.x
                dy = high.y - low.y
            }
            let length = hypot(dx, dy)
            guard length > 1e-12 else { return nil }
            return (point, CGVector(dx: -dy / length, dy: dx / length))
        }
    }

    private let contours: [PathSegments]
    private let edges: [Edge]
    private let ink: CGPath
    private let reach: Double

    package init(font: FontDocument, layer: Layer) {
        var geometry = Layer(layerId: layer.layerId)
        geometry.paths = font.decomposedPaths(of: layer).filter(\.closed)
        ink = geometry.cgPath(of: Array(geometry.paths.indices))
        let box = ink.boundingBox
        reach = box.isNull ? 0 : hypot(box.width, box.height) + 1
        contours = geometry.paths.compactMap(PathSegments.init)
        edges = contours.flatMap { contour in
            var start = contour.start
            return contour.segments.map { segment in
                defer { start = segment.last! }
                return Edge([start] + segment)
            }
        }
    }

    package func measure(near p: CGPoint, tolerance: CGFloat) -> Span? {
        var best = tolerance
        var hit: (point: CGPoint, normal: CGVector)?
        for edge in edges {
            let box = edge.bounds
            guard p.x >= box.minX - best, p.x <= box.maxX + best,
                  p.y >= box.minY - best, p.y <= box.maxY + best,
                  let projection = edge.projection(p) else { continue }
            let distance = hypot(p.x - projection.point.x, p.y - projection.point.y)
            if distance <= best { hit = projection; best = distance }
        }
        guard let (start, normal) = hit else { return nil }
        func at(_ offset: CGFloat) -> CGPointLike {
            CGPointLike(x: start.x + offset * normal.dx, y: start.y + offset * normal.dy)
        }

        // Look on both sides so winding and inner counters need no special cases.
        // Only measure the adjacent ink, never the gap to another stem.
        let from = at(-reach), to = at(reach)
        var lower = -CGFloat.infinity, upper = CGFloat.infinity
        for contour in contours {
            for crossing in Layer.crossings(contour, from, to) {
                let d = (crossing.u * 2 - 1) * reach
                if d < -0.0001 { lower = max(lower, d) }
                if d > 0.0001 { upper = min(upper, d) }
            }
        }
        for distance in [lower, upper].sorted(by: { abs($0) < abs($1) }) where distance.isFinite {
            let middle = at(distance / 2)
            guard ink.contains(CGPoint(x: middle.x, y: middle.y), using: .winding) else { continue }
            let end = at(distance)
            return Span(start: start, end: CGPoint(x: end.x, y: end.y))
        }
        return nil
    }
}
