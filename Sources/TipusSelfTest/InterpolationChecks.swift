import Foundation
import TipusCore

private func near(_ a: [Double], _ b: [Double], _ eps: Double = 1e-4) -> Bool {
    a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) <= eps }
}

private func fixture(_ path: String) -> FontDocument? {
    try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent(path))
}

/// Axes, variation model, brace/bracket layers, compatibility and instances (P2).
func runInterpolationChecks() {
    section("Interpolação (P2)")

    check(normalizeValue(400, min: 100, default: 400, max: 900) == 0
            && normalizeValue(100, min: 100, default: 400, max: 900) == -1
            && normalizeValue(650, min: 100, default: 400, max: 900) == 0.5
            && normalizeValue(2000, min: 100, default: 400, max: 900) == 1,
          "normalização de eixo (−1…1, sem extrapolar)")

    // Reference values from fontTools.varLib.models.VariationModel.getMasterScalars.
    if let model = try? VariationModel(locations: [[0, 0], [1, 0], [-1, 0], [0, 1], [1, 1], [0.5, 0]]) {
        check(near(model.masterScalars(at: [0.25, 0]), [0.5, 0, 0, 0, 0, 0.5])
                && near(model.masterScalars(at: [0.75, 0.5]), [-0.125, 0.125, 0, 0.125, 0.375, 0.5])
                && near(model.masterScalars(at: [-0.3, 0.2]), [0.5, 0, 0.3, 0.2, 0, 0]),
              "VariationModel igual ao fontTools (3 locais, 6 masters)")
    } else {
        check(false, "VariationModel não montou")
    }
    check((try? VariationModel(locations: [[1], [0.5]])) == nil, "VariationModel exige master na origem")

    guard let brace = fixture("glyphsLib/BraceTestFontV3.glyphs"),
          let bracket = fixture("glyphsLib/BracketTestFont_v3.glyphs"),
          let unit = fixture("glyphsLib/GlyphsUnitTestSans3.glyphs") else {
        check(false, "fixtures de interpolação não carregaram")
        return
    }
    check(brace.axes.map(\.tag) == ["wdth", "wght"] && brace.masters.map(\.axesValues)
            == [[100, 100], [100, 1000], [50, 100], [50, 1000]], "eixos e localizações dos masters (Glyphs 3)")
    check(unit.axes.map(\.tag) == ["wght"] && unit.instances.count == 8, "UnitTestSans: eixo wght e 8 instâncias")

    // Brace layer "{75}" lists one axis; the other comes from its master (Bold).
    if let b = brace.glyph(named: "b"), let layer = try? brace.interpolatedLayer(of: b, at: [75, 500]) {
        let xs = layer.paths.flatMap(\.nodes).map(\.x)
        check(abs(layer.width - 475.9) < 0.1 && abs(xs.min()! + 60.9) < 0.1 && abs(xs.max()! - 300.9) < 0.1,
              "brace: 'b' em (75, 500) igual ao VariationModel do fontTools (largura \(Int(layer.width)))")
        check(brace.sources(of: b).count == 7, "brace: 'b' tem 4 masters + 3 layers intermediárias")
    } else {
        check(false, "brace: 'b' não interpolou")
    }

    // Bracket layers replace the master layer inside their range; the last match wins.
    if let x = bracket.glyph(named: "x"), let bold = bracket.masters.first(where: { $0.name == "Bold" }),
       let thin = try? bracket.interpolatedLayer(of: x, at: [100, 100]),
       let heavy = try? bracket.interpolatedLayer(of: x, at: bold.axesValues) {
        let master = x.layers.first { $0.layerId == bracket.masters[0].id }!
        let alt600 = x.layers.first { $0.associatedMasterId == bold.id && $0.name == "Other [600]" }!
        check(thin.paths == master.paths.map { var p = $0; p.extra = [:]; return p },
              "bracket: fora da faixa usa a layer do master")
        check(heavy.paths.flatMap(\.nodes).map(\.x) == alt600.paths.flatMap(\.nodes).map(\.x),
              "bracket: em peso 1000 usa a alternativa [600]")
    } else {
        check(false, "bracket: 'x' não interpolou")
    }

    let issues = brace.compatibilityIssues() + bracket.compatibilityIssues() + unit.compatibilityIssues()
    check(issues.isEmpty, "fixtures compatíveis (\(issues.prefix(3).map(\.description)))")
    var broken = unit
    if let i = broken.glyphIndex(named: "A"), let l = broken.glyphs[i].layers.firstIndex(where: { $0.layerId == unit.masters[1].id }) {
        broken.glyphs[i].layers[l].paths[0].nodes.removeLast()
        let found = broken.compatibilityIssues(of: broken.glyphs[i])
        check(found.count == 1 && found[0].problem.contains("nós"), "compatibilidade: nó a menos detectado (\(found.first?.description ?? "-"))")
        check((try? broken.interpolatedLayer(of: broken.glyphs[i], at: [500])) == nil,
              "interpolação recusa glifo incompatível")
    }

    if let regular = unit.instances.first(where: { $0.name == "Regular" }),
       let master = try? unit.interpolatedMaster(at: regular.axesValues),
       let (font, problems) = try? unit.instanceFont(regular) {
        check(font.masters.count == 1 && font.glyphs.allSatisfy { $0.layers.count == 1 } && problems.isEmpty,
              "instância Regular: fonte de um master, sem problemas")
        check(master.xHeight > unit.masters[0].xHeight && master.xHeight < unit.masters.last!.xHeight,
              "métricas interpoladas (x-height \(master.xHeight))")
    } else {
        check(false, "instância Regular falhou")
    }
}
