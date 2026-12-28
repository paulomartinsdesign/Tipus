import Foundation
import TipusCore

/// Path direction, extremes, tidying, booleans, knife and primitives (P6).
func runPathChecks() {
    section("Paths e ferramentas (P6)")
    let font = FontDocument()
    func bounds(_ paths: [OutlinePath]) -> FontDocument.Bounds? {
        var layer = Layer(layerId: "m")
        layer.paths = paths
        return font.outlineBounds(of: layer)
    }
    func area(_ paths: [OutlinePath]) -> Double { paths.reduce(0) { $0 + $1.signedArea } }
    func same(_ a: FontDocument.Bounds?, _ b: FontDocument.Bounds?) -> Bool {
        guard let a, let b else { return false }
        return [a.minX - b.minX, a.minY - b.minY, a.maxX - b.maxX, a.maxY - b.maxY].allSatisfy { abs($0) < 1e-6 }
    }

    let square = OutlinePath.rectangle(x0: 0, y0: 0, x1: 100, y1: 100)
    check(square.signedArea == 10000 && square.reversed().signedArea == -10000 && square.reversed().reversed() == square,
          "retângulo anti-horário; inverter duas vezes volta ao original")
    let circle = OutlinePath.ellipse(x0: 0, y0: 0, x1: 200, y1: 100)
    let cb = bounds([circle])!
    // Exact curve area of the Bézier ellipse is within 0.03% of π·rx·ry.
    var circleLayer = Layer(layerId: "m")
    circleLayer.paths = [circle]
    check(abs(cb.minX) < 1e-9 && abs(cb.maxX - 200) < 1e-9 && abs(cb.maxY - 100) < 1e-9
            && circle.nodes.filter { $0.type == .curve }.map { [$0.x, $0.y] } == [[200, 50], [100, 100], [0, 50], [100, 0]],
          "elipse preenche a caixa, nós nos extremos, anti-horária")
    check(circle.reversed().reversed() == circle && same(bounds([circle.reversed()]), bounds([circle])),
          "inverter curvas mantém o contorno")

    var ring = Layer(layerId: "m")
    ring.paths = [square, OutlinePath.rectangle(x0: 25, y0: 25, x1: 75, y1: 75)]
    ring.correctPathDirections()
    check(ring.paths[0].signedArea > 0 && ring.paths[1].signedArea < 0, "corrigir direção: contraforma horária")

    // A counter that leaves either side of its enclosing circle becomes
    // an outer contour again. No boolean union and no dependency on node 0.
    let outside = OutlinePath.ellipse(x0: 0, y0: 0, x1: 400, y1: 400)
    let inside = OutlinePath.ellipse(x0: 100, y0: 100, x1: 300, y1: 300)
    for dx in [-180.0, 180.0] {
        var moved = inside
        for i in moved.nodes.indices { moved.nodes[i].x += dx }
        var pair = Layer(layerId: "m")
        pair.paths = [moved.reversed(), outside.reversed()]
        pair.correctPathDirections()
        check(pair.paths == [moved, outside], "overlap corrects both directions at dx=\(dx)")
        let once = pair
        pair.correctPathDirections()
        check(once == pair, "direction correction is stable at dx=\(dx)")
    }
    var nested = Layer(layerId: "m")
    let island = OutlinePath.rectangle(x0: 175, y0: 175, x1: 225, y1: 225)
    var open = outside
    open.closed = false
    nested.paths = [island.reversed(), outside.reversed(), open, inside]
    nested.correctPathDirections()
    check(nested.paths == [island, outside, open, inside.reversed()], "island inside a counter and open path preserve geometry")
    let tangent = OutlinePath.ellipse(x0: 100, y0: 0, x1: 300, y1: 200)
    nested.paths = [outside, tangent]
    nested.correctPathDirections()
    check(nested.paths == [outside, tangent.reversed()], "inner tangent at the baseline remains a counter")
    let touching = OutlinePath.rectangle(x0: 50, y0: 20, x1: 100, y1: 60)
    nested.paths = [square, touching]
    nested.correctPathDirections()
    check(nested.paths == [square, touching.reversed()], "a counter can share a vertical edge with a stem")
    nested.paths = [square, square.reversed()]
    nested.correctPathDirections()
    check(nested.paths == [square, square], "equal overlapping contours are not mutual counters")
    let concave = OutlinePath(closed: true, nodes: [(0, 0), (300, 0), (300, 300), (200, 300),
        (200, 100), (100, 100), (100, 300), (0, 300)].map { Node(x: $0.0, y: $0.1, type: .line) })
    let bridge = OutlinePath.rectangle(x0: 50, y0: 200, x1: 250, y1: 250)
    nested.paths = [concave, bridge.reversed()]
    nested.correctPathDirections()
    check(nested.paths == [concave, bridge], "a crossing between two vertices defeats containment")

    let arch = OutlinePath(closed: false, nodes: [Node(x: 0, y: 0, type: .line), Node(x: 0, y: 100, type: .offcurve),
                                                  Node(x: 100, y: 100, type: .offcurve), Node(x: 100, y: 0, type: .curve)])
    let bend = OutlinePath(nodes: [Node(x: 100, y: 100, type: .line), Node(x: 100, y: 160, type: .offcurve),
                                    Node(x: 216, y: 300, type: .offcurve), Node(x: 300, y: 300, type: .curve)])
    var fitted = bend
    fitted.fitCurve(handles: [1], using: .percentage(75))
    check(fitted.nodes.map(\.point) == [bend.nodes[0].point, CGPointLike(x: 100, y: 250),
                                       CGPointLike(x: 150, y: 300), bend.nodes[3].point],
          "Ajustar Curva: uma alça selecionada ajusta o par a 75% sem mover as extremidades")
    var increased = bend
    increased.fitCurve(handles: [2], using: .increment(1))
    check(abs(increased.nodes[1].y - 162) < 1e-8 && abs(increased.nodes[2].x - 214) < 1e-8,
          "Ajustar Curva: incremento mantém a diferença de comprimentos relativos")
    var parallel = arch
    parallel.fitCurve(handles: [1, 2], using: .percentage(50))
    var endpoints = bend
    endpoints.fitCurve(handles: [0, 3], using: .percentage(50))
    check(parallel == arch && endpoints == bend, "Ajustar Curva ignora tangentes paralelas e seleção só de extremos")
    var wrapped = OutlinePath(closed: true, nodes: [bend.nodes[2], bend.nodes[3], bend.nodes[0], bend.nodes[1]])
    wrapped.fitCurve(handles: [0], using: .percentage(75))
    check(wrapped.nodes[0] == fitted.nodes[2] && wrapped.nodes[3] == fitted.nodes[1],
          "Ajustar Curva trata alças separadas pela origem de um contorno fechado")
    let extremes = arch.addingExtremes()
    let top = extremes.nodes.first { $0.type == .curve && abs($0.x - 50) < 1e-9 }
    check(extremes.nodes.filter(\.type.isOnCurve).count == 3 && top.map { abs($0.y - 75) < 1e-9 } == true
            && same(bounds([extremes]), bounds([arch])), "adicionar extremos: nó no topo (50, 75), contorno igual")

    var messy = square
    messy.nodes.insert(Node(x: 50, y: 0, type: .line), at: 1)
    messy.nodes.insert(Node(x: 100, y: 0, type: .line), at: 3)
    check(messy.tidied().nodes.count == 4 && messy.tidied().signedArea == 10000, "arrumar: nó repetido e colinear saem")

    if #available(macOS 14, *) {
        var overlap = Layer(layerId: "m")
        overlap.paths = [square, OutlinePath.rectangle(x0: 50, y0: 50, x1: 150, y1: 150)]
        var merged = overlap
        merged.removeOverlap()
        check(merged.paths.count == 1 && abs(area(merged.paths) - 17500) < 1e-6, "remover sobreposição: uma forma, área 17500")
        var cut = overlap
        cut.combine(.subtract, first: [0], others: [1])
        var inter = overlap
        inter.combine(.intersect, first: [0], others: [1])
        check(abs(area(cut.paths) - 7500) < 1e-6 && abs(area(inter.paths) - 2500) < 1e-6, "subtrair e interseção")

        // A bar whose four corners sit inside a U's legs still crosses the gap
        // between them: it is a shape of its own, not a counter.
        var u = Layer(layerId: "u")
        u.paths = [OutlinePath(closed: true, nodes: [(0, 0), (300, 0), (300, 300), (200, 300), (200, 100), (100, 100), (100, 300), (0, 300)]
                .map { Node(x: $0.0, y: $0.1, type: .line) }),
                   OutlinePath.rectangle(x0: 50, y0: 200, x1: 250, y1: 250)]
        u.removeOverlap()
        check(u.paths.count == 2 && abs(area(u.paths) - 75000) < 1e-6,
              "remover sobreposição: barra entre as pernas de um U soma (área 75000, \(u.paths.count) contornos)")

        // UnitTestSans3 Thin "a": one self-overlapping path; its counter must come out as a counter.
        if let font = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans3.glyphs")),
           let thin = font.instances.first(where: { $0.name == "Thin" }),
           var instance = try? font.instanceFont(thin, only: ["a"]).font {
            instance.removeOverlapsForExport(masterID: instance.masters[0].id)
            let paths = instance.glyph(named: "a")?.layers.first?.paths ?? []
            let signs = Set(paths.map { $0.signedArea > 0 })
            // Area of the control polygon: about 23 000 with the counter cut out, 115 000 if it were filled.
            check(paths.count == 2 && signs.count == 2 && abs(area(paths)) < 40000,
                  "remover sobreposição no a do Thin: contorno e contra-forma em sentidos opostos (área \(Int(area(paths))))")
        } else {
            check(false, "instância Thin do UnitTestSans3")
        }
    }

    var knife = Layer(layerId: "m")
    knife.paths = [square]
    let cuts = knife.cut(from: CGPointLike(x: 50, y: -10), to: CGPointLike(x: 50, y: 110))
    check(cuts == 1 && knife.paths.count == 2 && knife.paths.allSatisfy { abs($0.signedArea - 5000) < 1e-6 },
          "faca: quadrado vira duas metades fechadas")
    var seam = Layer(layerId: "m")
    var named = circle
    named.extra["custom"] = .string("kept")
    seam.paths = [named, square]
    seam.components = [Component(ref: "A")]
    seam.shapeOrder = "PCP"
    let misses = seam.cut(from: CGPointLike(x: 300, y: 10), to: CGPointLike(x: 320, y: 30))
    check(misses == 0 && seam.paths == [named, square], "estilete sem interseção preserva todos os contornos")
    let once = seam.cut(from: CGPointLike(x: 150, y: 50), to: CGPointLike(x: 220, y: 95))
    let openedSeam = seam.paths[0]
    check(once == 1 && !openedSeam.closed && openedSeam.nodes.first?.point == openedSeam.nodes.last?.point
        && openedSeam.nodes.first?.type == .line && openedSeam.nodes.last?.type == .curve
        && openedSeam.nodes.filter { $0.type == .offcurve }.count == 10 && openedSeam.extra == named.extra
        && seam.paths[1] == square && seam.validShapeOrder == "PCP",
        "estilete abre uma única curva e mantém as alças e os dados dos demais contornos")
    var mixed = Layer(layerId: "m")
    mixed.components = [Component(ref: "A")]
    mixed.paths = [square]
    mixed.shapeOrder = "PC"
    mixed.cut(from: CGPointLike(x: 50, y: -10), to: CGPointLike(x: 50, y: 110))
    check(mixed.validShapeOrder == "PPC", "estilete mantém os componentes na ordem de desenho")
    var round = Layer(layerId: "m")
    round.paths = [circle]
    round.cut(from: CGPointLike(x: -10, y: 50), to: CGPointLike(x: 210, y: 50))
    let halves = round.paths.map { bounds([$0]).map { [$0.minX, $0.minY, $0.maxX, $0.maxY].map { ($0 * 1e6).rounded() / 1e6 } } }
    check(round.paths.count == 2 && Set(halves.compactMap { $0 }) == [[0, 0, 200, 50], [0, 50, 200, 100]],
          "faca: elipse em metade de baixo e de cima")
}
