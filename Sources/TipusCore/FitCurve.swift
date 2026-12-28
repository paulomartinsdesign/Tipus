import Foundation

public enum CurveFit {
    /// Percent of the distance from each endpoint to the intersection of its two tangent rays.
    case percentage(Double)
    /// Change each handle by this many percentage points, preserving unequal lengths.
    case increment(Double)

    fileprivate func fraction(current: Double) -> Double {
        let value: Double
        switch self {
        case .percentage(let percent): value = percent / 100
        case .increment(let delta): value = current + delta / 100
        }
        return min(1, max(0.01, value))
    }
}

extension OutlinePath {
    public mutating func fitCurve(handles: Set<Int>, using fit: CurveFit) {
        guard !handles.isEmpty else { return }
        for (end, points) in cubicSegments() {
            let first = (end + nodes.count - 2) % nodes.count
            let second = (end + nodes.count - 1) % nodes.count
            guard handles.contains(first) || handles.contains(second) else { continue }
            let a = points[0], b = points[3]
            let ax = points[1].x - a.x, ay = points[1].y - a.y
            let bx = points[2].x - b.x, by = points[2].y - b.y
            let determinant = ax * by - ay * bx
            guard abs(determinant) > 1e-9 * hypot(ax, ay) * hypot(bx, by) else { continue }
            let dx = b.x - a.x, dy = b.y - a.y
            let t = (dx * by - dy * bx) / determinant
            let u = (dx * ay - dy * ax) / determinant
            guard t.isFinite, u.isFinite, t > 0, u > 0 else { continue }
            let left = t * fit.fraction(current: 1 / t)
            let right = u * fit.fraction(current: 1 / u)
            nodes[first].x = a.x + ax * left
            nodes[first].y = a.y + ay * left
            nodes[second].x = b.x + bx * right
            nodes[second].y = b.y + by * right
        }
    }
}
