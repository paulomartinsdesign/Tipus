import Foundation
import TipusCore

/// Editing axes and creating brace/bracket layers (P2 UI support).
func runFontEditingChecks() {
    section("Edição de eixos e layers brace/bracket")

    var sample = SampleFont.make()
    sample.addAxis(Axis(name: "Width", tag: "wdth"), value: 100)
    check(sample.axes.map(\.tag) == ["wght", "wdth"] && sample.masters[0].axesValues == [400, 100]
            && sample.instances[0].axesValues == [400, 100], "adicionar eixo: masters e instâncias recebem o valor")

    guard var brace = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/BraceTestFontV3.glyphs")),
          var unit = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans3.glyphs"))
    else {
        check(false, "fixtures de edição não carregaram")
        return
    }
    brace.removeAxis(at: 1)
    let b = brace.glyph(named: "b")!
    check(brace.axes.map(\.tag) == ["wdth"] && brace.masters.allSatisfy { $0.axesValues.count == 1 }
            && b.layers.compactMap { brace.braceLocation(of: $0) }.contains([90.5]),
          "remover eixo: localizações e coordenadas brace perdem o valor do eixo")

    // Brace layer between two masters, moved 10 units: interpolating at its
    // location gives exactly its outline.
    let light = unit.masters[0], regular = unit.masters[1]
    let middle = [(light.axesValues[0] + regular.axesValues[0]) / 2]
    let braceID = unit.addBraceLayer(glyph: "A", masterID: light.id, coordinates: middle)!
    let gi = unit.glyphIndex(named: "A")!
    let li = unit.glyphs[gi].layers.firstIndex { $0.layerId == braceID }!
    for p in unit.glyphs[gi].layers[li].paths.indices {
        for n in unit.glyphs[gi].layers[li].paths[p].nodes.indices { unit.glyphs[gi].layers[li].paths[p].nodes[n].x += 10 }
    }
    let atBrace = try? unit.interpolatedLayer(of: unit.glyphs[gi], at: middle)
    check(atBrace?.paths.flatMap(\.nodes).map(\.x) == unit.glyphs[gi].layers[li].paths.flatMap(\.nodes).map(\.x),
          "nova layer brace: interpolação passa por ela")
    let middleText = middle[0] == middle[0].rounded() ? "\(Int(middle[0]))" : "\(middle[0])"
    check(unit.displayName(of: unit.glyphs[gi].layers[li]) == "{\(middleText)}", "nome da layer brace ({\(middleText)})")

    // Bracket on every master above a threshold.
    let threshold = regular.axesValues[0]
    for m in unit.masters { unit.addBracketLayer(glyph: "A", masterID: m.id, rules: [BracketRule(min: threshold)]) }
    let bracketIDs = unit.glyphs[gi].layers.filter { unit.bracketRules(of: $0) != nil }.map(\.layerId)
    for (l, layer) in unit.glyphs[gi].layers.enumerated() where bracketIDs.contains(layer.layerId) {
        unit.glyphs[gi].layers[l].width += 50
    }
    func masterWidth(_ m: FontMaster) -> Double? { unit.glyphs[gi].layers.first { $0.layerId == m.id }?.width }
    let bold = unit.masters.last!
    let below = try? unit.interpolatedLayer(of: unit.glyphs[gi], at: light.axesValues)
    let above = try? unit.interpolatedLayer(of: unit.glyphs[gi], at: bold.axesValues)
    check(bracketIDs.count == unit.masters.count && below?.width == masterWidth(light)
            && above?.width == masterWidth(bold).map { $0 + 50 },
          "novas layers bracket: valem só acima do limite")

    // Saved and read back, the new layers keep their attributes.
    if let again = try? GlyphsFile.parse(data: Data(GlyphsFile.serialize(unit).utf8)),
       let a = again.glyph(named: "A") {
        check(a.layers.compactMap { again.braceLocation(of: $0) } == [middle]
                && a.layers.filter { again.bracketRules(of: $0) == [BracketRule(min: threshold)] }.count == unit.masters.count,
              "brace/bracket novos sobrevivem a salvar e abrir")
    } else {
        check(false, "fonte com layers novas não reabriu")
    }

    // Glyphs 2 names become Glyphs 3 attributes, so saving keeps them.
    let v2 = """
    {
    familyName = V2;
    fontMaster = ({id = m1; weightValue = 100;}, {id = m2; weightValue = 900;});
    glyphs = ({glyphname = a; layers = (
        {layerId = m1; width = 500;}, {layerId = m2; width = 600;},
        {layerId = x1; associatedMasterId = m1; name = "Mid {400}"; width = 550;},
        {layerId = x2; associatedMasterId = m1; name = "Alt [300]"; width = 520;}
    );});
    }
    """
    if let font = try? GlyphsFile.parse(data: Data(v2.utf8)),
       let saved = try? GlyphsFile.parse(data: Data(GlyphsFile.serialize(font).utf8)),
       let a = saved.glyph(named: "a") {
        check(a.layers.compactMap { saved.braceLocation(of: $0) } == [[400]]
                && a.layers.compactMap { saved.bracketRules(of: $0) } == [[BracketRule(min: 300)]],
              "Glyphs 2: {400} e [300] viram attr e sobrevivem ao salvar")
    } else {
        check(false, "Glyphs 2 com brace/bracket não abriu")
    }
}
