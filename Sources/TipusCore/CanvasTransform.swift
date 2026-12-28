import Foundation

/// A drag is measured from its initial ray around a fixed point in font coordinates.
public enum CanvasTransform {
    case rotate, scale

    public func matrix(pivot: CGPoint, start: CGPoint, end: CGPoint, constrained: Bool) -> [Double]? {
        let x = start.x - pivot.x, y = start.y - pivot.y
        let u = end.x - pivot.x, v = end.y - pivot.y
        let length = hypot(x, y)
        guard length > 0.000001 else { return nil }
        let a, b, c, d: Double
        switch self {
        case .rotate:
            guard hypot(u, v) > 0.000001 else { return nil }
            var angle = atan2(v, u) - atan2(y, x)
            if constrained { angle = (angle / (.pi / 2)).rounded() * (.pi / 2) }
            a = cos(angle)
            b = sin(angle)
            c = -b
            d = a
        case .scale:
            if constrained {
                let sign = x * u + y * v < 0 ? -1.0 : 1.0
                a = sign * hypot(u, v) / length
                d = a
            } else {
                a = abs(x) > 0.000001 ? u / x : 1
                d = abs(y) > 0.000001 ? v / y : 1
            }
            b = 0
            c = 0
        }
        return [a, b, c, d, pivot.x - a * pivot.x - c * pivot.y, pivot.y - b * pivot.x - d * pivot.y]
    }
}
