import Foundation

/// Outline filters: offset curve, round corners, roughen and hatch outline.
/// They change paths only; components are left alone.

fileprivate typealias P = CGPointLike

fileprivate extension CGPointLike {
    static func + (a: P, b: P) -> P { P(x: a.x + b.x, y: a.y + b.y) }
    static func - (a: P, b: P) -> P { P(x: a.x - b.x, y: a.y - b.y) }
    static func * (a: P, k: Double) -> P { P(x: a.x * k, y: a.y * k) }
    var length: Double { hypot(x, y) }
    var unit: P { let l = length; return l > 1e-12 ? self * (1 / l) : self }
    func dot(_ b: P) -> Double { x * b.x + y * b.y }
    func cross(_ b: P) -> Double { x * b.y - y * b.x }
    /// The normal on the right of a direction (outward for PostScript-direction paths).
    var rightNormal: P { P(x: y, y: -x).unit }
}

/// A segment with its start: two points (line) or four (cubic).
fileprivate enum Seg {
    static func point(_ s: [P], _ t: Double) -> P {
        guard s.count == 4 else { return s[0] + (s[1] - s[0]) * t }
        let u = 1 - t
        return s[0] * (u * u * u) + s[1] * (3 * u * u * t) + s[2] * (3 * u * t * t) + s[3] * (t * t * t)
    }

    /// Direction of travel at t, falling back on the control polygon where the derivative vanishes.
    static func tangent(_ s: [P], _ t: Double) -> P {
        guard s.count == 4 else { return (s[1] - s[0]).unit }
        let u = 1 - t
        let d = (s[1] - s[0]) * (3 * u * u) + (s[2] - s[1]) * (6 * u * t) + (s[3] - s[2]) * (3 * t * t)
        if d.length > 1e-9 { return d.unit }
        if t < 0.5 { return ((s[1] - s[0]).length > 1e-9 ? s[1] - s[0] : (s[2] - s[0]).length > 1e-9 ? s[2] - s[0] : s[3] - s[0]).unit }
        return ((s[3] - s[2]).length > 1e-9 ? s[3] - s[2] : (s[3] - s[1]).length > 1e-9 ? s[3] - s[1] : s[3] - s[0]).unit
    }

    static func split(_ s: [P], _ t: Double) -> ([P], [P]) {
        guard s.count == 4 else { let m = point(s, t); return ([s[0], m], [m, s[1]]) }
        let (a, b) = OutlinePath.splitOnce(s, t)
        return (a, b)
    }

    /// The part between parameters t0 < t1.
    static func sub(_ s: [P], _ t0: Double, _ t1: Double) -> [P] {
        var piece = s
        if t1 < 1 { piece = split(piece, t1).0 }
        if t0 > 0 { piece = split(piece, t0 / max(t1, 1e-12)).1 }
        return piece
    }

    /// Cumulative arc length at evenly spaced parameters.
    static func lengths(_ s: [P], steps: Int = 64) -> [Double] {
        guard s.count == 4 else { return [0, (s[1] - s[0]).length] }
        var result = [0.0], last = s[0]
        for i in 1...steps {
            let p = point(s, Double(i) / Double(steps))
            result.append(result.last! + (p - last).length)
            last = p
        }
        return result
    }

    /// The parameter at arc length `d` from the start.
    static func parameter(_ s: [P], at d: Double, table: [Double]) -> Double {
        let total = table.last!
        guard total > 0 else { return 0 }
        guard s.count == 4 else { return min(max(d / total, 0), 1) }
        let steps = table.count - 1
        guard let i = table.firstIndex(where: { $0 >= d }) else { return 1 }
        guard i > 0 else { return 0 }
        let f = (d - table[i - 1]) / max(table[i] - table[i - 1], 1e-12)
        return (Double(i - 1) + f) / Double(steps)
    }

    static func reversed(_ s: [P]) -> [P] { s.reversed() }
}

extension PathSegments {
    /// Segments with their start point included.
    fileprivate var full: [[P]] {
        var current = start
        return segments.map { seg in
            defer { current = seg.last! }
            return [current] + seg
        }
    }

    fileprivate init(full: [[P]], closed: Bool) {
        self.init(start: full.first?.first ?? P(x: 0, y: 0), segments: full.map { Array($0.dropFirst()) }, closed: closed)
    }
}

// MARK: - Offset curve

extension Layer {

    /// Offsets closed paths outward by `x`/`y` (negative shrinks them), as if
    /// traced with an elliptical pen. With `makeStroke`, or for open paths, the
    /// path becomes a stroke `2·x` wide (`2·y` vertically); `position` is the
    /// share of the stroke on the right of the path direction (outside a
    /// correctly oriented contour), 0.5 centring it. Overlaps from the offset
    /// are removed when `removeOverlap` is set and the system supports it.
    public mutating func offsetCurve(x: Double, y: Double, makeStroke: Bool = false, position: Double = 0.5,
                                     removeOverlap: Bool = true) {
        guard x != 0 || y != 0 else { return }
        var result: [OutlinePath] = []
        for path in paths {
            guard let s = PathSegments(path), !s.segments.isEmpty else { result.append(path); continue }
            if path.closed && !makeStroke {
                result.append(Self.offset(s, x, y).outline)
            } else {
                let right = 2 * position, left = 2 * (1 - position)
                let a = Self.offset(s, x * right, y * right)
                let b = Self.offset(s, -x * left, -y * left)
                if path.closed {
                    result += [a.outline, Self.reversed(b).outline]
                } else {
                    // One closed outline with butt caps: right side out, left side back.
                    let back = Self.reversed(b)
                    var full = a.full
                    full.append([full.last!.last!, back.start])
                    full += back.full
                    full.append([back.full.last!.last!, a.start])
                    result.append(PathSegments(full: full, closed: true).outline)
                }
            }
        }
        paths = result.map { $0.tidied(tolerance: 1e-6) }
        if removeOverlap, #available(macOS 14, *) {
            self.removeOverlap()
        } else if makeStroke || paths.contains(where: { !$0.closed }) {
            correctPathDirections()
        }
    }

    /// Displacement of a point with normal `n` traced by an ellipse with radii |x|, |y|.
    fileprivate static func displacement(_ n: P, _ x: Double, _ y: Double) -> P {
        if x == y { return n * x }
        let (ax, ay) = (abs(x), abs(y))
        let d = (ax * ax * n.x * n.x + ay * ay * n.y * n.y).squareRoot()
        guard d > 1e-12 else { return P(x: 0, y: 0) }
        return P(x: (x < 0 ? -1 : 1) * ax * ax * n.x / d, y: (y < 0 ? -1 : 1) * ay * ay * n.y / d)
    }

    fileprivate static func reversed(_ s: PathSegments) -> PathSegments {
        PathSegments(full: s.full.reversed().map(Seg.reversed), closed: s.closed)
    }

    /// The path moved to the right of its direction; corners get mitred joins
    /// on the outside and trimmed (or looped, for curves) on the inside.
    fileprivate static func offset(_ s: PathSegments, _ x: Double, _ y: Double) -> PathSegments {
        let segments = s.full.filter { seg in seg.dropFirst().contains { ($0 - seg[0]).length > 1e-9 } }
        guard !segments.isEmpty else { return s }
        func disp(_ seg: [P], _ t: Double) -> P { displacement(Seg.tangent(seg, t).rightNormal, x, y) }
        var pieces: [[[P]]] = segments.map { seg in
            seg.count == 2 ? [[seg[0] + disp(seg, 0), seg[1] + disp(seg, 1)]] : offsetCubic(seg, x, y, depth: 0)
        }
        let sign: Double = x + y >= 0 ? 1 : -1
        let reach = max(abs(x), abs(y))
        var joins: [[P]?] = Array(repeating: nil, count: segments.count)   // join before piece k
        let corners = s.closed ? Array(segments.indices) : Array(segments.indices.dropFirst())
        for k in corners {
            let j = (k - 1 + segments.count) % segments.count
            guard let a = pieces[j].last?.last, let b = pieces[k].first?.first, (a - b).length > 1e-6 else { continue }
            let tIn = Seg.tangent(segments[j], 1), tOut = Seg.tangent(segments[k], 0)
            let denominator = tIn.cross(tOut)
            let corner = segments[k][0]
            if abs(denominator) < 1e-9 {
                joins[k] = [a, b]
                continue
            }
            // Intersection of the two offset tangent lines.
            let along = (b - a).cross(tOut) / denominator
            let miter = a + tIn * along
            let convex = denominator * sign > 0
            if !convex, segments[j].count == 2, segments[k].count == 2, along < 0,
               (miter - pieces[j][0][0]).dot(tIn) > 0, (pieces[k][0][1] - miter).dot(tOut) > 0 {
                // Inner corner between lines: trim both to the intersection.
                pieces[j][pieces[j].count - 1][1] = miter
                pieces[k][0][0] = miter
            } else if convex, (miter - corner).length <= 4 * reach + 1e-9 {
                joins[k] = [a, miter, b]
            } else {
                joins[k] = [a, b]
            }
        }
        var full: [[P]] = []
        for k in segments.indices {
            if let join = joins[k] {
                for i in 1..<join.count where (join[i] - join[i - 1]).length > 1e-9 { full.append([join[i - 1], join[i]]) }
            }
            full += pieces[k]
        }
        if s.closed, let first = full.first?.first, let last = full.last?.last, (first - last).length > 1e-9 {
            full.append([last, first])
        }
        // A closed path is rotated so that the closing segment ends on its start.
        return PathSegments(full: full, closed: s.closed)
    }

    /// A cubic approximating the offset of a cubic, split until within a quarter unit.
    fileprivate static func offsetCubic(_ c: [P], _ x: Double, _ y: Double, depth: Int) -> [[P]] {
        func exact(_ t: Double) -> P { Seg.point(c, t) + displacement(Seg.tangent(c, t).rightNormal, x, y) }
        let q0 = exact(0), q3 = exact(1)
        let u = Seg.tangent(c, 0), v = Seg.tangent(c, 1) * -1
        // Handle lengths a, b along the end tangents so the midpoint matches.
        let target = exact(0.5) * 8 - q0 * 4 - q3 * 4
        let det = 3 * u.x * 3 * v.y - 3 * v.x * 3 * u.y
        var a = (c[1] - c[0]).length, b = (c[2] - c[3]).length
        if abs(det) > 1e-9 {
            let sa = (target.x * 3 * v.y - 3 * v.x * target.y) / det
            let sb = (3 * u.x * target.y - target.x * 3 * u.y) / det
            if sa >= 0 && sb >= 0 { a = sa; b = sb }
        }
        let fit = [q0, q0 + u * a, q3 + v * b, q3]
        guard depth < 6 else { return [fit] }
        var error = 0.0
        for t in [0.15, 0.3, 0.7, 0.85] {
            let p = exact(t)
            let nearest = (0...48).map { (Seg.point(fit, Double($0) / 48) - p).length }.min()!
            error = max(error, nearest)
        }
        guard error > 0.25 else { return [fit] }
        let (l, r) = Seg.split(c, 0.5)
        return offsetCubic(l, x, y, depth: depth + 1) + offsetCubic(r, x, y, depth: depth + 1)
    }
}

// MARK: - Round corners

extension Layer {

    /// Replaces corners (where the direction turns by more than a couple of
    /// degrees) with round arcs touching the sides `radius` units before and
    /// after the corner, or half the side where it is shorter.
    public mutating func roundCorners(radius: Double) {
        guard radius > 0 else { return }
        paths = paths.map { path in
            guard let s = PathSegments(path) else { return path }
            let segments = s.full.filter { seg in seg.dropFirst().contains { ($0 - seg[0]).length > 1e-9 } }
            guard !segments.isEmpty else { return path }
            let tables = segments.map { Seg.lengths($0) }
            var cutStart = Array(repeating: 0.0, count: segments.count)
            var cutEnd = Array(repeating: 0.0, count: segments.count)
            var corner = Array(repeating: false, count: segments.count)
            let corners = s.closed ? Array(segments.indices) : Array(segments.indices.dropFirst())
            for k in corners {
                let j = (k - 1 + segments.count) % segments.count
                let tIn = Seg.tangent(segments[j], 1), tOut = Seg.tangent(segments[k], 0)
                guard acos(min(max(tIn.dot(tOut), -1), 1)) > 2 * .pi / 180 else { continue }
                let r = min(radius, tables[j].last! / 2, tables[k].last! / 2)
                guard r > 1e-6 else { continue }
                cutEnd[j] = r
                cutStart[k] = r
                corner[k] = true
            }
            var full: [[P]] = []
            func trimmed(_ k: Int) -> [P] {
                let total = tables[k].last!
                let t0 = Seg.parameter(segments[k], at: cutStart[k], table: tables[k])
                let t1 = Seg.parameter(segments[k], at: total - cutEnd[k], table: tables[k])
                return Seg.sub(segments[k], t0, t1)
            }
            let pieces = segments.indices.map(trimmed)
            for k in segments.indices {
                if corner[k] {
                    let j = (k - 1 + segments.count) % segments.count
                    full.append(Self.fillet(from: pieces[j].last!, Seg.tangent(pieces[j], 1),
                                            to: pieces[k][0], Seg.tangent(pieces[k], 0)))
                }
                full.append(pieces[k])
            }
            var result = PathSegments(full: full, closed: s.closed).outline
            result.extra = path.extra
            // Arcs join their sides smoothly.
            for i in result.nodes.indices where result.nodes[i].type.isOnCurve {
                let prev = result.nodes[(i - 1 + result.nodes.count) % result.nodes.count]
                let next = result.nodes[(i + 1) % result.nodes.count]
                if prev.type == .offcurve || next.type == .offcurve,
                   path.closed || (i > 0 && i < result.nodes.count - 1) {
                    let a = P(x: result.nodes[i].x - prev.x, y: result.nodes[i].y - prev.y).unit
                    let b = P(x: next.x - result.nodes[i].x, y: next.y - result.nodes[i].y).unit
                    if a.dot(b) > 0.9999 { result.nodes[i].smooth = true }
                }
            }
            return result
        }
    }

    /// A circular-looking arc between two points with the given tangents.
    fileprivate static func fillet(from a: P, _ ta: P, to b: P, _ tb: P) -> [P] {
        let turn = acos(min(max(ta.dot(tb), -1), 1))
        let chord = (b - a).length
        guard turn > 1e-6, chord > 1e-9 else { return [a, b] }
        let radius = chord / (2 * sin(turn / 2))
        let handle = 4.0 / 3.0 * tan(turn / 4) * radius
        return [a, a + ta * handle, b - tb * handle, b]
    }
}

// MARK: - Roughen

extension Layer {

    /// Redraws paths as straight pieces about `segmentLength` long whose
    /// nodes are moved at random by up to `horizontal`/`vertical` units,
    /// the displacement turned by `angle` degrees. The same seed gives the
    /// same result.
    public mutating func roughen(segmentLength: Double, horizontal: Double, vertical: Double,
                                 angle: Double = 0, seed: UInt64 = 1) {
        guard segmentLength > 0 else { return }
        var random = SplitMix(seed: seed)
        let (c, s) = (cos(angle * .pi / 180), sin(angle * .pi / 180))
        paths = paths.map { path in
            guard let segments = PathSegments(path)?.full, !segments.isEmpty else { return path }
            var points: [P] = [segments[0][0]]
            for seg in segments {
                let table = Seg.lengths(seg)
                let count = max(1, Int((table.last! / segmentLength).rounded()))
                for i in 1...count {
                    points.append(Seg.point(seg, Seg.parameter(seg, at: table.last! * Double(i) / Double(count), table: table)))
                }
            }
            if path.closed, points.count > 1, (points[0] - points.last!).length < 1e-9 { points.removeLast() }
            var result = path
            result.nodes = points.map { p in
                let dx = horizontal * random.nextSigned(), dy = vertical * random.nextSigned()
                return Node(x: p.x + dx * c - dy * s, y: p.y + dx * s + dy * c, type: .line)
            }
            return result
        }
    }
}

/// A small deterministic generator (SplitMix64).
struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    /// Uniform in [-1, 1].
    mutating func nextSigned() -> Double { Double(next() >> 11) / Double(1 << 53) * 2 - 1 }
}

// MARK: - Hatch outline

extension Layer {

    /// Replaces the closed paths with parallel hatch lines `stepWidth` apart
    /// at `angle` degrees through `origin`, clipped to the filled area
    /// (non-zero winding). With `offset` > 0 each line becomes a stroke
    /// `2·offset` wide; otherwise it is an open two-node path.
    public mutating func hatchOutline(origin: CGPointLike = CGPointLike(x: 0, y: 0), stepWidth: Double,
                                      angle: Double, offset: Double = 0) {
        guard stepWidth > 0 else { return }
        let closed = paths.filter(\.closed)
        guard !closed.isEmpty else { return }
        // Polygons from the outlines, curves cut into short pieces.
        let polygons: [[P]] = closed.compactMap { path in
            guard let segments = PathSegments(path)?.full else { return nil }
            var points: [P] = []
            for seg in segments {
                let steps = seg.count == 2 ? 1 : max(8, Int(Seg.lengths(seg, steps: 16).last! / 4))
                for i in 0..<steps { points.append(Seg.point(seg, Double(i) / Double(steps))) }
            }
            return points
        }
        let dir = P(x: cos(angle * .pi / 180), y: sin(angle * .pi / 180))
        let normal = P(x: -dir.y, y: dir.x)
        let all = polygons.flatMap { $0 }
        let levels = all.map { ($0 - origin).dot(normal) }
        guard let low = levels.min(), let high = levels.max() else { return }
        var hatches: [OutlinePath] = []
        var k = (low / stepWidth).rounded(.up)
        while k * stepWidth <= high {
            let level = k * stepWidth
            k += 1
            var crossings: [(u: Double, winding: Int)] = []
            for polygon in polygons {
                for i in polygon.indices {
                    let a = polygon[i], b = polygon[(i + 1) % polygon.count]
                    let sa = (a - origin).dot(normal) - level, sb = (b - origin).dot(normal) - level
                    guard (sa > 0) != (sb > 0) else { continue }
                    let p = a + (b - a) * (sa / (sa - sb))
                    crossings.append(((p - origin).dot(dir), sb > sa ? 1 : -1))
                }
            }
            crossings.sort { $0.u < $1.u }
            var winding = 0
            var enter: Double?
            for c in crossings {
                let was = winding
                winding += c.winding
                if was == 0 && winding != 0 { enter = c.u }
                if was != 0 && winding == 0, let u0 = enter, c.u - u0 > 1e-6 {
                    let p0 = origin + normal * level + dir * u0, p1 = origin + normal * level + dir * c.u
                    if offset > 0 {
                        let n = normal * offset
                        let corners = [p0 - n, p1 - n, p1 + n, p0 + n]
                        hatches.append(OutlinePath(closed: true, nodes: corners.map { Node(x: $0.x, y: $0.y, type: .line) }))
                    } else {
                        hatches.append(OutlinePath(closed: false, nodes: [Node(x: p0.x, y: p0.y, type: .line),
                                                                          Node(x: p1.x, y: p1.y, type: .line)]))
                    }
                    enter = nil
                }
            }
        }
        paths = paths.filter { !$0.closed } + hatches
    }
}

// MARK: - Filter custom parameters

/// A "Filter" or "PreFilter" custom parameter: `Name;arg;arg;include:a,b`.
public struct FilterSpec: Hashable, Sendable {
    public var name: String
    public var arguments: [Double]
    public var include: Set<String>?
    public var exclude: Set<String>

    public init?(_ text: String) {
        let parts = text.split(separator: ";", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard let first = parts.first, !first.isEmpty else { return nil }
        name = first
        arguments = []
        include = nil
        exclude = []
        for part in parts.dropFirst() where !part.isEmpty {
            if let colon = part.firstIndex(of: ":") {
                let key = part[..<colon].lowercased()
                let names = part[part.index(after: colon)...].split(whereSeparator: { $0 == "," || $0 == " " }).map(String.init)
                if key == "include" { include = Set(names) } else if key == "exclude" { exclude = Set(names) }
            } else {
                arguments.append(Double(part) ?? (part.lowercased() == "true" ? 1 : 0))
            }
        }
    }

    /// Filters Tipus can run.
    public static let supported: Set<String> = ["OffsetCurve", "RoundCorner", "Roughenizer", "HatchOutlineFilter", "AddExtremes"]

    func argument(_ i: Int, _ fallback: Double) -> Double { arguments.indices.contains(i) ? arguments[i] : fallback }

    public func applies(to glyph: String) -> Bool { (include?.contains(glyph) ?? true) && !exclude.contains(glyph) }

    /// Runs the filter on one layer of `glyph`.
    public func apply(to layer: inout Layer, glyph: String) {
        switch name {
        case "OffsetCurve":
            // x; y; make stroke (0/1); position (0–1, or a percentage)
            let position = argument(3, 0.5)
            layer.offsetCurve(x: argument(0, 0), y: argument(1, argument(0, 0)), makeStroke: argument(2, 0) != 0,
                              position: position > 1 ? position / 100 : position)
        case "RoundCorner":
            layer.roundCorners(radius: argument(0, 0))
        case "Roughenizer":
            // segment length; horizontal; vertical; angle — seeded by the glyph name.
            var seed: UInt64 = 0xcbf2_9ce4_8422_2325
            for byte in glyph.utf8 { seed = (seed ^ UInt64(byte)) &* 0x100_0000_01b3 }
            layer.roughen(segmentLength: argument(0, 10), horizontal: argument(1, 0), vertical: argument(2, 0),
                          angle: argument(3, 0), seed: seed)
        case "HatchOutlineFilter":
            // origin x; origin y; step width; angle; offset
            layer.hatchOutline(origin: CGPointLike(x: argument(0, 0), y: argument(1, 0)), stepWidth: argument(2, 20),
                               angle: argument(3, 45), offset: argument(4, 0))
        case "AddExtremes":
            layer.paths = layer.paths.map { $0.addingExtremes() }
        default:
            break
        }
    }
}

extension FontDocument {
    /// Active "PreFilter" then "Filter" custom parameters of an instance.
    public static func filters(of instance: Instance) -> [FilterSpec] {
        let params = (instance.extra["customParameters"]?.array ?? []).compactMap(\.dict)
            .filter { $0["disabled"]?.text != "1" }
        let pre = params.filter { $0["name"]?.text == "PreFilter" }
        let post = params.filter { $0["name"]?.text == "Filter" }
        return (pre + post).compactMap { $0["value"]?.text.flatMap(FilterSpec.init) }
    }

    /// Runs filters on every glyph's layers; returns the names it could not run.
    @discardableResult
    public mutating func apply(filters: [FilterSpec]) -> [String] {
        for spec in filters where FilterSpec.supported.contains(spec.name) {
            for g in glyphs.indices where spec.applies(to: glyphs[g].name) {
                for l in glyphs[g].layers.indices { spec.apply(to: &glyphs[g].layers[l], glyph: glyphs[g].name) }
            }
        }
        return filters.map(\.name).filter { !FilterSpec.supported.contains($0) }
    }
}
