import Foundation

/// Component transform as Glyphs 3 stores it: separate position, scale,
/// rotation and slant instead of a raw matrix. Points are scaled first, then
/// rotated, then slanted, then moved (format as documented by glyphsLib).
public struct Glyphs3Transform: Equatable, Sendable {
    public var x: Double = 0
    public var y: Double = 0
    public var scaleX: Double = 1
    public var scaleY: Double = 1
    /// Degrees, counter-clockwise.
    public var angle: Double = 0
    /// Degrees; `slantY` is rare and not reachable from the UI.
    public var slantX: Double = 0
    public var slantY: Double = 0

    public init(x: Double = 0, y: Double = 0, scaleX: Double = 1, scaleY: Double = 1,
                angle: Double = 0, slantX: Double = 0, slantY: Double = 0) {
        self.x = x; self.y = y
        self.scaleX = scaleX; self.scaleY = scaleY
        self.angle = angle
        self.slantX = slantX; self.slantY = slantY
    }

    /// Matrix in Glyphs 2 order: a, b, c, d, tx, ty (x' = a·x + c·y + tx).
    public var matrix: [Double] {
        if angle == 0 && slantX == 0 && slantY == 0 {
            return [scaleX, 0, 0, scaleY, x, y]
        }
        let r = angle * .pi / 180
        let cosR = cos(r), sinR = sin(r)
        let kx = tan(slantX * .pi / 180), ky = tan(slantY * .pi / 180)
        // M = K(slant) · R(angle) · S(scale), as column vectors.
        let m00 = scaleX * cosR + kx * scaleX * sinR
        let m01 = -scaleY * sinR + kx * scaleY * cosR
        let m10 = ky * scaleX * cosR + scaleX * sinR
        let m11 = -ky * scaleY * sinR + scaleY * cosR
        return [m00, m10, m01, m11, x, y]
    }

    /// Splits a matrix into Glyphs 3 fields, preferring no slant, then a
    /// horizontal slant only. Returns nil for matrices it cannot express.
    public init?(matrix t: [Double]) {
        guard t.count == 6, t.allSatisfy(\.isFinite) else { return nil }
        let a = t[0], b = t[1], c = t[2], d = t[3]
        // Horizontal slant kx makes the columns of K⁻¹·M orthogonal:
        // b·d·kx² − (a·d + b·c)·kx + (a·c + b·d) = 0. kx = 0 is tried first.
        var slants: [Double] = [0]
        let qa = b * d, qb = -(a * d + b * c), qc = a * c + b * d
        if abs(qa) < 1e-12 {
            if abs(qb) > 1e-12 { slants.append(-qc / qb) }
        } else {
            let disc = qb * qb - 4 * qa * qc
            if disc >= 0 {
                let root = disc.squareRoot()
                slants += [(-qb + root) / (2 * qa), (-qb - root) / (2 * qa)]
                    .sorted { abs($0) < abs($1) }
            }
        }
        for kx in slants {
            let n00 = a - kx * b, n01 = c - kx * d, n10 = b, n11 = d
            let sx = hypot(n00, n10)
            guard sx > 1e-9 else { continue }
            let r = atan2(n10, n00)
            var fields = Glyphs3Transform(x: t[4], y: t[5], scaleX: sx,
                                          scaleY: -sin(r) * n01 + cos(r) * n11,
                                          angle: r * 180 / .pi,
                                          slantX: atan(kx) * 180 / .pi)
            if abs(abs(fields.angle) - 180) < 1e-9 && fields.scaleY < 0 {
                // A mirror reads better as scale (-1, 1) than as a 180° turn.
                fields.angle = 0
                fields.scaleX = -fields.scaleX
                fields.scaleY = -fields.scaleY
            }
            fields.snapToZero()
            // A norm can lose one ulp even for a simple rotated scale (e.g.
            // 0.5 at 10°). Invert the larger coefficient and accept the result
            // only if it reproduces both entries of that column exactly.
            if kx == 0 {
                let radians = fields.angle * .pi / 180
                let cosR = cos(radians), sinR = sin(radians)
                func scale(_ x: Double, _ y: Double, fallback: Double) -> Double {
                    let s = abs(cosR) >= abs(sinR) ? x / cosR : y / sinR
                    return s * cosR == x && s * sinR == y ? s : fallback
                }
                fields.scaleX = scale(a, b, fallback: fields.scaleX)
                fields.scaleY = scale(d, -c, fallback: fields.scaleY)
            }
            let m = fields.matrix
            let magnitude = max(1, t[0..<4].map(abs).max()!)
            if zip(m[0..<4], t[0..<4]).allSatisfy({ abs($0 - $1) <= 1e-9 * magnitude }) {
                self = fields
                return
            }
        }
        // A collapsed first axis leaves only the direction and length of the second.
        if a == 0 && b == 0 {
            self.init(x: t[4], y: t[5], scaleX: 0, scaleY: hypot(c, d),
                      angle: c == 0 && d == 0 ? 0 : atan2(-c, d) * 180 / .pi)
            return
        }
        // K·S gives columns (sx, ky·sx), (kx·sy, sy). A quarter turn
        // exchanges the pivots. Use the better-conditioned pair.
        let diagonal = min(abs(a), abs(d))
        let offDiagonal = min(abs(b), abs(c))
        if diagonal >= offDiagonal && diagonal > 0 {
            self.init(x: t[4], y: t[5], scaleX: a, scaleY: d,
                      slantX: atan(c / d) * 180 / .pi, slantY: atan(b / a) * 180 / .pi)
            return
        }
        if offDiagonal > 0 {
            self.init(x: t[4], y: t[5], scaleX: b, scaleY: -c, angle: 90,
                      slantX: atan(a / b) * 180 / .pi, slantY: atan(d / c) * 180 / .pi)
            return
        }
        return nil
    }

    private mutating func snapToZero() {
        func snap(_ v: inout Double) { if abs(v) < 1e-9 { v = 0 } }
        snap(&angle); snap(&slantX); snap(&slantY)
    }
}

/// Font-wide metric types in Glyphs 3 (`metrics` list), matched to each
/// master's `metricValues` by index.
enum Glyphs3Metrics {
    static let ascender = "ascender"
    static let capHeight = "cap height"
    static let xHeight = "x-height"
    static let baseline = "baseline"
    static let descender = "descender"

    /// The order this app writes.
    static let written = [ascender, capHeight, xHeight, baseline, descender]
    /// The metrics `FontMaster` stores.
    static let modeled = [ascender, capHeight, xHeight, descender]

    /// Index of `type` in a font's metric list, preferring an unfiltered entry.
    static func index(of type: String, in metrics: [(type: String, filtered: Bool)]) -> Int? {
        let indices = metrics.indices.filter { metrics[$0].type == type }
        return indices.first { !metrics[$0].filtered } ?? indices.first
    }

    static func value(of master: FontMaster, type: String) -> Double {
        switch type {
        case ascender: return master.ascender
        case capHeight: return master.capHeight
        case xHeight: return master.xHeight
        case descender: return master.descender
        default: return 0
        }
    }
}
