import Foundation
import CoreGraphics
import CoreText
import TipusCore

private func pts(_ xy: [(Double, Double)]) -> [CGPointLike] {
    xy.map { CGPointLike(x: $0.0, y: $0.1) }
}

private func close(_ a: [CGPointLike], _ b: [CGPointLike], _ eps: Double = 1e-9) -> Bool {
    a.count == b.count && zip(a, b).allSatisfy { abs($0.x - $1.x) <= eps && abs($0.y - $1.y) <= eps }
}

/// Largest distance from points on the cubic to the quadratic spline (sampled).
func maxDeviation(cubic c: [CGPointLike], spline s: [CGPointLike]) -> Double {
    // Expand implied on-curve points into explicit quadratic segments.
    var segments: [(CGPointLike, CGPointLike, CGPointLike)] = []
    var start = s[0]
    for i in 1..<(s.count - 1) {
        let end = i == s.count - 2 ? s[i + 1]
            : CGPointLike(x: (s[i].x + s[i + 1].x) / 2, y: (s[i].y + s[i + 1].y) / 2)
        segments.append((start, s[i], end))
        start = end
    }
    var quad: [CGPointLike] = []
    for (p0, p1, p2) in segments {
        for k in 0...200 {
            let t = Double(k) / 200, mt = 1 - t
            quad.append(CGPointLike(x: mt*mt*p0.x + 2*mt*t*p1.x + t*t*p2.x,
                                    y: mt*mt*p0.y + 2*mt*t*p1.y + t*t*p2.y))
        }
    }
    var worst = 0.0
    for k in 0...400 {
        let t = Double(k) / 400, mt = 1 - t
        let x = mt*mt*mt*c[0].x + 3*mt*mt*t*c[1].x + 3*mt*t*t*c[2].x + t*t*t*c[3].x
        let y = mt*mt*mt*c[0].y + 3*mt*mt*t*c[1].y + 3*mt*t*t*c[2].y + t*t*t*c[3].y
        let d = quad.map { hypot($0.x - x, $0.y - y) }.min()!
        worst = max(worst, d)
    }
    return worst
}

/// cu2qu port compared with values produced by fontTools.cu2qu 4.60.2.
func runCu2QuChecks() {
    do {
        let quarter = pts([(0, 0), (0, 55.228), (44.772, 100), (100, 100)])
        let q = try Cu2Qu.curveToQuadratic(quarter, maxError: 1)
        check(close(q, pts([(0, 0), (0, 41.421), (58.57899999999999, 100), (100, 100)])),
              "quarto de círculo igual ao fontTools")

        let s = pts([(0, 0), (300, 0), (-100, 400), (200, 400)])
        let sq = try Cu2Qu.curveToQuadratic(s, maxError: 1)
        check(close(sq, pts([(0, 0), (56.25, 0), (109.765625, 33.705357142857146),
                             (122.265625, 90.84821428571429), (110.15625, 162.05357142857142),
                             (89.84375, 237.94642857142858), (77.734375, 309.1517857142857),
                             (90.234375, 366.29464285714283), (143.75, 400), (200, 400)])),
              "curva em S igual ao fontTools (\(sq.count) pontos)")
        check(maxDeviation(cubic: s, spline: sq) <= 1.01, "curva em S dentro do erro máximo")

        let nearLine = pts([(0, 0), (100, 1), (200, -1), (300, 0)])
        check(close(try Cu2Qu.curveToQuadratic(nearLine, maxError: 1),
                    pts([(0, 0), (75, 0.75), (225, -0.75), (300, 0)])),
              "quase reta igual ao fontTools")

        let degenerate = pts([(10, 10), (10, 10), (10, 10), (10, 10)])
        check((try? Cu2Qu.curveToQuadratic(degenerate, maxError: 1)) != nil, "cúbica degenerada não trava")

        let multi = try Cu2Qu.curvesToQuadratic(
            [pts([(50, 50), (100, 100), (150, 100), (200, 50)]),
             pts([(75, 50), (120, 100), (150, 75), (200, 60)])], maxErrors: [1, 1])
        check(multi.count == 2 && multi[0].count == multi[1].count, "curvesToQuadratic mantém compatibilidade")
        check(close(multi[1], pts([(75, 50), (97.5, 75), (135.41666666666666, 82.08333333333333),
                                   (175, 67.5), (200, 60)])),
              "curvesToQuadratic igual ao fontTools")
    } catch {
        check(false, "cu2qu lançou erro: \(error)")
    }
}

/// Counts path elements of a glyph rendered by CoreText from exported font data.
func pathElementCounts(fontData: Data, character: UniChar) -> (quads: Int, lines: Int)? {
    guard let provider = CGDataProvider(data: fontData as CFData),
          let cgFont = CGFont(provider) else { return nil }
    let ctFont = CTFontCreateWithGraphicsFont(cgFont, 1000, nil, nil)
    var chars = [character]
    var glyphs: [CGGlyph] = [0]
    guard CTFontGetGlyphsForCharacters(ctFont, &chars, &glyphs, 1),
          let path = CTFontCreatePathForGlyph(ctFont, glyphs[0], nil) else { return nil }
    var quads = 0, lines = 0
    path.applyWithBlock { element in
        switch element.pointee.type {
        case .addQuadCurveToPoint: quads += 1
        case .addLineToPoint: lines += 1
        default: break
        }
    }
    return (quads, lines)
}
