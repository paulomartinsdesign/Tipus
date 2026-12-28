import Foundation
import TipusCore

/// Offset curve, round corners, roughen, hatch outline and Filter parameters (P7).
func runFilterChecks() {
    section("Filtros (P7)")
    let font = FontDocument()
    func layer(_ paths: [OutlinePath]) -> Layer {
        var l = Layer(layerId: "m")
        l.paths = paths
        return l
    }
    func bounds(_ l: Layer) -> [Double] {
        guard let b = font.outlineBounds(of: l) else { return [] }
        return [b.minX, b.minY, b.maxX, b.maxY]
    }
    func near(_ a: [Double], _ b: [Double], _ tolerance: Double) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) <= tolerance }
    }
    /// Points along the outline (curves sampled), for areas and distances.
    func polygon(_ path: OutlinePath) -> [CGPointLike] {
        let n = path.nodes
        guard let first = n.firstIndex(where: { $0.type.isOnCurve }) else { return [] }
        let nodes = Array(n[first...] + n[..<first])
        var points = [nodes[0].point]
        var handles: [CGPointLike] = []
        for node in nodes.dropFirst() + (path.closed ? [nodes[0]] : []) {
            guard node.type.isOnCurve else { handles.append(node.point); continue }
            let p0 = points.last!
            if handles.count == 2 {
                for i in 1...32 {
                    let t = Double(i) / 32, u = 1 - t
                    points.append(CGPointLike(
                        x: u * u * u * p0.x + 3 * u * u * t * handles[0].x + 3 * u * t * t * handles[1].x + t * t * t * node.x,
                        y: u * u * u * p0.y + 3 * u * u * t * handles[0].y + 3 * u * t * t * handles[1].y + t * t * t * node.y))
                }
            } else {
                points.append(node.point)
            }
            handles.removeAll()
        }
        return points
    }
    func area(_ l: Layer) -> Double {
        l.paths.reduce(0) { sum, path in
            let p = polygon(path)
            return sum + p.indices.reduce(0.0) { s, i in
                let a = p[i], b = p[(i + 1) % p.count]
                return s + (a.x * b.y - b.x * a.y) / 2
            }
        }
    }
    let square = OutlinePath.rectangle(x0: 0, y0: 0, x1: 100, y1: 100)

    var grown = layer([square])
    grown.offsetCurve(x: 10, y: 10)
    check(near(bounds(grown), [-10, -10, 110, 110], 1e-6) && abs(area(grown) - 14400) < 1e-6
            && grown.paths.count == 1 && grown.paths[0].nodes.count == 4,
          "offset +10 de um quadrado: cantos em esquadria, 120×120, 4 nós")
    var shrunk = layer([square])
    shrunk.offsetCurve(x: -10, y: -10)
    check(near(bounds(shrunk), [10, 10, 90, 90], 1e-6) && abs(area(shrunk) - 6400) < 1e-6, "offset −10 encolhe para 80×80")
    var elliptic = layer([square])
    elliptic.offsetCurve(x: 20, y: 10)
    check(near(bounds(elliptic), [-20, -10, 120, 110], 1e-6), "offset horizontal 20 e vertical 10")

    var ring = layer([.ellipse(x0: 0, y0: 0, x1: 200, y1: 200)])
    ring.offsetCurve(x: 10, y: 10)
    let distances = ring.paths.flatMap(polygon).map { hypot($0.x - 100, $0.y - 100) }
    check(near(bounds(ring), [-10, -10, 210, 210], 0.05) && distances.allSatisfy { abs($0 - 110) < 0.3 },
          "offset de um círculo r100 fica a 110 do centro (desvio \(String(format: "%.3f", distances.map { abs($0 - 110) }.max() ?? 0)))")

    var counter = layer([square, OutlinePath.rectangle(x0: 30, y0: 30, x1: 70, y1: 70).reversed()])
    counter.offsetCurve(x: 5, y: 5)
    check(abs(area(counter) - (110 * 110 - 30 * 30)) < 1e-6, "offset engorda o contorno e estreita a contraforma")

    var line = layer([OutlinePath(closed: false, nodes: [Node(x: 0, y: 0, type: .line), Node(x: 100, y: 0, type: .line)])])
    line.offsetCurve(x: 10, y: 10)
    check(near(bounds(line), [0, -10, 100, 10], 1e-6) && abs(area(line) - 2000) < 1e-6 && line.paths[0].closed,
          "path aberto vira traço de 20 com terminais retos")
    var stroke = layer([square])
    stroke.offsetCurve(x: 5, y: 5, makeStroke: true)
    check(stroke.paths.count == 2 && near(bounds(stroke), [-5, -5, 105, 105], 1e-6) && abs(area(stroke) - (110 * 110 - 90 * 90)) < 1e-6,
          "Make Stroke num quadrado: contorno e contraforma, 10 de largura")
    var outside = layer([square])
    outside.offsetCurve(x: 5, y: 5, makeStroke: true, position: 1)
    check(near(bounds(outside), [-10, -10, 110, 110], 1e-6) && abs(area(outside) - (120 * 120 - 100 * 100)) < 1e-6,
          "posição 100%: traço todo do lado de fora")

    var round = layer([square])
    round.roundCorners(radius: 20)
    let arcPoints = polygon(round.paths[0]).filter { $0.x < 20 && $0.y < 20 }
    let expectedArea = 10000 - 4 * (400 - Double.pi * 100)
    check(round.paths[0].onCurveNodes.count == 8 && near(bounds(round), [0, 0, 100, 100], 1e-9)
            && arcPoints.allSatisfy { abs(hypot($0.x - 20, $0.y - 20) - 20) < 0.06 }
            && abs(area(round) - expectedArea) < 0.5
            && round.paths[0].onCurveNodes.allSatisfy(\.smooth),
          "cantos arredondados r20: 8 nós suaves, arcos quase circulares")
    var tight = layer([OutlinePath.rectangle(x0: 0, y0: 0, x1: 30, y1: 100)])
    tight.roundCorners(radius: 50)
    check(near(bounds(tight), [0, 0, 30, 100], 1e-9) && tight.paths[0].nodes.allSatisfy { $0.x >= -1e-9 && $0.x <= 30 + 1e-9 },
          "raio maior que o lado fica limitado à metade do lado")
    var circleRound = layer([.ellipse(x0: 0, y0: 0, x1: 100, y1: 100)])
    let before = circleRound
    circleRound.roundCorners(radius: 10)
    check(circleRound.paths[0].nodes.count == before.paths[0].nodes.count, "curvas suaves não ganham cantos")

    var rough1 = layer([square]), rough2 = layer([square])
    rough1.roughen(segmentLength: 10, horizontal: 3, vertical: 2, seed: 7)
    rough2.roughen(segmentLength: 10, horizontal: 3, vertical: 2, seed: 7)
    let roughNodes = rough1.paths[0].nodes
    check(rough1 == rough2 && roughNodes.count == 40
            && roughNodes.allSatisfy { n in
                let dx = min(abs(n.x), abs(n.x - 100)), dy = min(abs(n.y), abs(n.y - 100))
                return (dx <= 3 + 1e-9 && n.y >= -2 - 1e-9 && n.y <= 102 + 1e-9) || (dy <= 2 + 1e-9 && n.x >= -3 - 1e-9 && n.x <= 103 + 1e-9)
            },
          "Roughenizer: 40 pedaços de 10, deslocamento ≤ 3/2, mesma semente dá o mesmo resultado")

    var hatch = layer([square, OutlinePath.rectangle(x0: 40, y0: 40, x1: 60, y1: 60).reversed()])
    hatch.hatchOutline(origin: CGPointLike(x: 0, y: 5), stepWidth: 10, angle: 0)
    let lines = hatch.paths.map { $0.nodes.map { [$0.x, $0.y] } }
    check(hatch.paths.count == 12 && hatch.paths.allSatisfy { !$0.closed }
            && lines.contains([[0, 45], [40, 45]]) && lines.contains([[60, 45], [100, 45]]) && lines.contains([[0, 95], [100, 95]]),
          "hachura horizontal a cada 10, interrompida pela contraforma")
    var diagonal = layer([square])
    diagonal.hatchOutline(stepWidth: 10, angle: 45, offset: 2)
    check(!diagonal.paths.isEmpty && diagonal.paths.allSatisfy { $0.closed && $0.nodes.count == 4 }
            && near(bounds(diagonal), [-1.42, -1.42, 101.42, 101.42], 0.01),
          "hachura a 45° com offset vira traços fechados")

    let spec = FilterSpec("OffsetCurve;10;5;1;0.5;exclude:a, b")
    check(spec?.name == "OffsetCurve" && spec?.arguments == [10, 5, 1, 0.5] && spec?.applies(to: "a") == false
            && spec?.applies(to: "c") == true && FilterSpec("RoundCorner;20;include:o")?.applies(to: "a") == false,
          "parâmetro Filter: argumentos e include/exclude")
    var doc = FontDocument()
    var glyph = Glyph(name: "o")
    glyph.layers = [layer([square])]
    var skip = Glyph(name: "x")
    skip.layers = [layer([square])]
    doc.glyphs = [glyph, skip]
    var instance = Instance(name: "Round")
    instance.extra["customParameters"] = .array([
        .dict(["name": .string("Filter"), "value": .string("RoundCorner;20;exclude:x")]),
        .dict(["name": .string("Filter"), "value": .string("Unknown;1")]),
    ])
    let unsupported = doc.apply(filters: FontDocument.filters(of: instance))
    check(unsupported == ["Unknown"] && doc.glyphs[0].layers[0].paths[0].onCurveNodes.count == 8
            && doc.glyphs[1].layers[0].paths[0].nodes.count == 4,
          "custom parameter Filter da instância roda no export nativo")

    // Every glyph of a real font: offset grows the bounds by the offset (or
    // less, where overlaps merge), round corners never leave the bounds.
    if let real = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("Quantico/Quantico-Regular.glyphs")) {
        var offsetBad: [String] = [], roundBad: [String] = []
        for glyph in real.glyphs {
            guard let original = glyph.layers.first, !original.paths.isEmpty,
                  let b0 = real.outlineBounds(of: layer(original.paths)) else { continue }
            var grown = layer(original.paths)
            grown.offsetCurve(x: 5, y: 5)
            if let b = real.outlineBounds(of: grown) {
                let d = [b0.minX - b.minX, b0.minY - b.minY, b.maxX - b0.maxX, b.maxY - b0.maxY]
                if !d.allSatisfy({ $0 > 4.5 && $0 < 5.5 + 15 }) { offsetBad.append(glyph.name) }
            } else { offsetBad.append(glyph.name) }
            var rounded = layer(original.paths)
            rounded.roundCorners(radius: 15)
            if let b = real.outlineBounds(of: rounded) {
                if b.minX < b0.minX - 0.5 || b.minY < b0.minY - 0.5 || b.maxX > b0.maxX + 0.5 || b.maxY > b0.maxY + 0.5 { roundBad.append(glyph.name) }
            } else { roundBad.append(glyph.name) }
        }
        check(offsetBad.isEmpty, "Quantico: offset +5 em todos os glifos aumenta a caixa em ~5" + (offsetBad.isEmpty ? "" : " (\(offsetBad.prefix(8)))"))
        check(roundBad.isEmpty, "Quantico: cantos r15 em todos os glifos ficam dentro da caixa" + (roundBad.isEmpty ? "" : " (\(roundBad.prefix(8)))"))
    }
}
