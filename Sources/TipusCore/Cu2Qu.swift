// Copyright 2015 Google Inc. All Rights Reserved.
//
// Additional cu2qu notice from fontTools 4.60.2 LICENSE.external
// Copyright 2016 Google Inc. All Rights Reserved.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.
//
// Ported to Swift from fontTools.cu2qu (fontTools 4.60.2) for Tipus.
// Modified: complex numbers replaced by a 2D vector type, Cython hints
// removed, and only the all-quadratic mode is kept.

import Foundation

public enum Cu2QuError: Error, LocalizedError {
    case approxNotFound

    public var errorDescription: String? {
        "No quadratic approximation was found within the error limit."
    }
}

/// Cubic → quadratic Bézier conversion with a maximum error (port of fontTools.cu2qu).
public enum Cu2Qu {

    static let maxN = 100

    /// Approximates one cubic (4 points) with a quadratic spline.
    /// The result has implied on-curve points between consecutive off-curves,
    /// as used by TrueType `glyf` outlines: first and last points are on-curve.
    public static func curveToQuadratic(_ cubic: [CGPointLike], maxError: Double) throws -> [CGPointLike] {
        precondition(cubic.count == 4, "a cubic has 4 points")
        let curve = cubic.map(Vec2.init)
        for n in 1...maxN {
            if let spline = cubicApproxSpline(curve, n, maxError) {
                return spline.map(\.point)
            }
        }
        throw Cu2QuError.approxNotFound
    }

    /// Approximates several cubics with splines that all use the same number of
    /// segments, keeping them point-compatible (e.g. the same curve across masters).
    public static func curvesToQuadratic(_ cubics: [[CGPointLike]], maxErrors: [Double]) throws -> [[CGPointLike]] {
        precondition(cubics.count == maxErrors.count, "one error limit per curve")
        let curves = cubics.map { $0.map(Vec2.init) }
        let l = curves.count
        guard l > 0 else { return [] }
        var splines = [[Vec2]?](repeating: nil, count: l)
        var lastI = 0, i = 0, n = 1
        while true {
            guard let spline = cubicApproxSpline(curves[i], n, maxErrors[i]) else {
                if n == maxN { break }
                n += 1
                lastI = i
                continue
            }
            splines[i] = spline
            i = (i + 1) % l
            if i == lastI {
                return splines.map { $0!.map(\.point) }
            }
        }
        throw Cu2QuError.approxNotFound
    }

    // MARK: - Vector math

    struct Vec2: Equatable {
        var x: Double
        var y: Double

        init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
        init(_ p: CGPointLike) { self.init(p.x, p.y) }

        var point: CGPointLike { CGPointLike(x: x, y: y) }
        /// Length, like Python's `abs()` of a complex number.
        var length: Double { hypot(x, y) }
        /// Rotation by 90°, like multiplying a complex number by `1j`.
        var rotated90: Vec2 { Vec2(-y, x) }

        static let zero = Vec2(0, 0)
        static let nan = Vec2(.nan, .nan)

        static func + (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x + b.x, a.y + b.y) }
        static func - (a: Vec2, b: Vec2) -> Vec2 { Vec2(a.x - b.x, a.y - b.y) }
        static func * (a: Vec2, s: Double) -> Vec2 { Vec2(a.x * s, a.y * s) }
        static func * (s: Double, a: Vec2) -> Vec2 { Vec2(s * a.x, s * a.y) }
        static func / (a: Vec2, s: Double) -> Vec2 { Vec2(a.x / s, a.y / s) }
    }

    typealias Cubic = (Vec2, Vec2, Vec2, Vec2)

    static func dot(_ v1: Vec2, _ v2: Vec2) -> Double {
        let result = v1.x * v2.x + v1.y * v2.y
        return abs(result) < 1e-15 ? 0 : result
    }

    // MARK: - Splitting

    static func calcCubicPoints(_ a: Vec2, _ b: Vec2, _ c: Vec2, _ d: Vec2) -> Cubic {
        let p1 = d
        let p2 = c / 3.0 + d
        let p3 = (b + c) / 3.0 + p2
        let p4 = a + d + c + b
        return (p1, p2, p3, p4)
    }

    static func calcCubicParameters(_ p0: Vec2, _ p1: Vec2, _ p2: Vec2, _ p3: Vec2)
        -> (a: Vec2, b: Vec2, c: Vec2, d: Vec2) {
        let c = (p1 - p0) * 3.0
        let b = (p2 - p1) * 3.0 - c
        let d = p0
        let a = p3 - d - c - b
        return (a, b, c, d)
    }

    static func splitCubicIntoN(_ p0: Vec2, _ p1: Vec2, _ p2: Vec2, _ p3: Vec2, _ n: Int) -> [Cubic] {
        switch n {
        case 2:
            return splitCubicIntoTwo(p0, p1, p2, p3)
        case 3:
            return splitCubicIntoThree(p0, p1, p2, p3)
        case 4:
            let halves = splitCubicIntoTwo(p0, p1, p2, p3)
            return halves.flatMap { splitCubicIntoTwo($0.0, $0.1, $0.2, $0.3) }
        case 6:
            let halves = splitCubicIntoTwo(p0, p1, p2, p3)
            return halves.flatMap { splitCubicIntoThree($0.0, $0.1, $0.2, $0.3) }
        default:
            let (a, b, c, d) = calcCubicParameters(p0, p1, p2, p3)
            let dt = 1 / Double(n)
            let delta2 = dt * dt
            let delta3 = dt * delta2
            return (0..<n).map { i in
                let t1 = Double(i) * dt
                let t1_2 = t1 * t1
                let a1 = a * delta3
                let b1 = (3 * a * t1 + b) * delta2
                let c1 = (2 * b * t1 + c + 3 * a * t1_2) * dt
                let d1 = a * t1 * t1_2 + b * t1_2 + c * t1 + d
                return calcCubicPoints(a1, b1, c1, d1)
            }
        }
    }

    static func splitCubicIntoTwo(_ p0: Vec2, _ p1: Vec2, _ p2: Vec2, _ p3: Vec2) -> [Cubic] {
        let mid = (p0 + 3 * (p1 + p2) + p3) * 0.125
        let deriv3 = (p3 + p2 - p1 - p0) * 0.125
        return [
            (p0, (p0 + p1) * 0.5, mid - deriv3, mid),
            (mid, mid + deriv3, (p2 + p3) * 0.5, p3),
        ]
    }

    static func splitCubicIntoThree(_ p0: Vec2, _ p1: Vec2, _ p2: Vec2, _ p3: Vec2) -> [Cubic] {
        let mid1 = (8 * p0 + 12 * p1 + 6 * p2 + p3) * (1.0 / 27)
        let deriv1 = (p3 + 3 * p2 - 4 * p0) * (1.0 / 27)
        let mid2 = (p0 + 6 * p1 + 12 * p2 + 8 * p3) * (1.0 / 27)
        let deriv2 = (4 * p3 - 3 * p1 - p0) * (1.0 / 27)
        return [
            (p0, (2 * p0 + p1) / 3.0, mid1 - deriv1, mid1),
            (mid1, mid1 + deriv1, mid2 - deriv2, mid2),
            (mid2, mid2 + deriv2, (p2 + 2 * p3) / 3.0, p3),
        ]
    }

    // MARK: - Approximation

    /// Candidate quadratic control point at position `t` along the cubic's handles.
    static func cubicApproxControl(_ t: Double, _ p0: Vec2, _ p1: Vec2, _ p2: Vec2, _ p3: Vec2) -> Vec2 {
        let q1 = p0 + (p1 - p0) * 1.5
        let q2 = p3 + (p2 - p3) * 1.5
        return q1 + (q2 - q1) * t
    }

    /// Intersection of lines a–b and c–d, or NaN when they are parallel.
    static func calcIntersect(_ a: Vec2, _ b: Vec2, _ c: Vec2, _ d: Vec2) -> Vec2 {
        let ab = b - a
        let cd = d - c
        let p = ab.rotated90
        let denominator = dot(p, cd)
        guard denominator != 0 else {
            if b == c && (a == b || c == d) { return b }
            return .nan
        }
        let h = dot(p, a - c) / denominator
        return c + cd * h
    }

    /// True when the cubic lies within `tolerance` of the origin
    /// (only the inside of the curve is checked, not its end points).
    static func cubicFarthestFitInside(_ p0: Vec2, _ p1: Vec2, _ p2: Vec2, _ p3: Vec2,
                                       _ tolerance: Double) -> Bool {
        if p2.length <= tolerance && p1.length <= tolerance { return true }
        let mid = (p0 + 3 * (p1 + p2) + p3) * 0.125
        if mid.length > tolerance { return false }
        let deriv3 = (p3 + p2 - p1 - p0) * 0.125
        return cubicFarthestFitInside(p0, (p0 + p1) * 0.5, mid - deriv3, mid, tolerance)
            && cubicFarthestFitInside(mid, mid + deriv3, (p2 + p3) * 0.5, p3, tolerance)
    }

    static func cubicApproxQuadratic(_ cubic: [Vec2], _ tolerance: Double) -> [Vec2]? {
        let q1 = calcIntersect(cubic[0], cubic[1], cubic[2], cubic[3])
        if q1.y.isNaN { return nil }
        let c0 = cubic[0]
        let c3 = cubic[3]
        let c1 = c0 + (q1 - c0) * (2.0 / 3)
        let c2 = c3 + (q1 - c3) * (2.0 / 3)
        guard cubicFarthestFitInside(.zero, c1 - cubic[1], c2 - cubic[2], .zero, tolerance) else {
            return nil
        }
        return [c0, q1, c3]
    }

    /// Approximates the cubic with a spline of `n` quadratics: `n + 2` points, or nil.
    static func cubicApproxSpline(_ cubic: [Vec2], _ n: Int, _ tolerance: Double) -> [Vec2]? {
        if n == 1 { return cubicApproxQuadratic(cubic, tolerance) }

        let cubics = splitCubicIntoN(cubic[0], cubic[1], cubic[2], cubic[3], n)
        var nextCubic = cubics[0]
        var nextQ1 = cubicApproxControl(0, nextCubic.0, nextCubic.1, nextCubic.2, nextCubic.3)
        var q2 = cubic[0]
        var d1 = Vec2.zero
        var spline = [cubic[0], nextQ1]
        for i in 1...n {
            let (_, c1, c2, c3) = nextCubic
            let q0 = q2
            let q1 = nextQ1
            if i < n {
                nextCubic = cubics[i]
                nextQ1 = cubicApproxControl(Double(i) / Double(n - 1),
                                            nextCubic.0, nextCubic.1, nextCubic.2, nextCubic.3)
                spline.append(nextQ1)
                q2 = (q1 + nextQ1) * 0.5
            } else {
                q2 = c3
            }

            let d0 = d1
            d1 = q2 - c3

            if d1.length > tolerance || !cubicFarthestFitInside(
                d0,
                q0 + (q1 - q0) * (2.0 / 3) - c1,
                q2 + (q1 - q2) * (2.0 / 3) - c2,
                d1,
                tolerance
            ) {
                return nil
            }
        }
        spline.append(cubic[3])
        return spline
    }
}
