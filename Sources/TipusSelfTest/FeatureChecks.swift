import Foundation
import TipusCore

/// OpenType features: automatic generation, feature file, generated kern/mark,
/// compilation with feaLib (P5).
func runFeatureChecks() {
    checkLegacyFeatureNames()
    section("Features OpenType (P5)")
    guard var unit = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans3.glyphs"))
    else {
        check(false, "UnitTestSans3 não carregou")
        return
    }
    check(unit.featurePrefixes.map(\.name) == ["Languagesystems"] && unit.features.first?.automatic == true
            && unit.features.map(\.tag) == ["aalt", "c2sc", "smcp"], "prefixos, features e flag automática lidos")
    let fileAalt = unit.features[0].code
    unit.updateAutomaticFeatures()
    check(unit.features.map(\.tag) == ["aalt", "c2sc", "smcp"]
            && unit.features[0].code.trimmingCharacters(in: .whitespacesAndNewlines)
                == fileAalt.trimmingCharacters(in: .whitespacesAndNewlines),
          "atualizar automáticas mantém as manuais e refaz aalt igual ao arquivo")

    // Generation from names on the sample font.
    var sample = SampleFont.make()
    _ = sample.addGlyphs(["a.sc", "b.sc", "f_i", "one.osf", "zero.zero", "i.loclTRK", "A.case"])
    sample.updateAutomaticFeatures()
    let code = Dictionary(uniqueKeysWithValues: sample.features.map { ($0.tag, $0.code) })
    check(code["smcp"] == "sub a by a.sc;\nsub b by b.sc;" && code["c2sc"] == "sub A by a.sc;\nsub B by b.sc;",
          "smcp e c2sc a partir de .sc")
    check(code["liga"] == "sub f i by f_i;" && code["onum"] == "sub one by one.osf;" && code["zero"] == "sub zero by zero.zero;"
            && code["case"] == "sub A by A.case;", "liga, onum, zero e case")
    check(code["locl"]?.contains("language TRK;\nsub i by i.loclTRK;") == true
            && sample.featurePrefixes.first?.code.contains("languagesystem latn TRK;") == true,
          "locl com languagesystem gerado")
    check(sample.features.first?.tag == "aalt" && code["aalt"]?.contains("feature smcp;") == true, "aalt primeiro, com as alternativas")

    let file = sample.featureFile()
    let liga = file.sections.first { $0.name == "liga" }!
    check(file.text.components(separatedBy: "\n")[liga.firstLine - 1] == "sub f i by f_i;"
            && file.text.contains("feature liga {"), "arquivo FEA montado, seções com linha certa")

    // Generated positioning: comb marks and kerning on the unit test font.
    for (name, code) in [("dieresiscomb", 0x0308), ("macroncomb", 0x0304)] {
        var mark = unit.glyph(named: "dieresis")!
        mark.name = name
        mark.unicode = UInt32(code)
        unit.glyphs.append(mark)
    }
    let regular = unit.masters[1].id
    unit.setKerning(master: regular, left: "A", right: "a", value: -40)
    let positioning = unit.positioningFeatureCode(layerID: regular)
    check(positioning.contains("markClass dieresiscomb <anchor 201 480> @MC_top;")
            && positioning.contains("pos base A <anchor 329 700> mark @MC_top;")
            && positioning.contains("pos mark dieresiscomb <anchor 201 700> mark @MC_top;")
            && !positioning.contains("markClass dieresis "), "mark/mkmk: só glifos de categoria Mark viram marca")
    check(positioning.contains("@MMK_L_A = [A") && positioning.contains("pos @MMK_L_A @MMK_R_a -40;"), "kern entre grupos")

    guard let python = FeatureCompiler.findPython() else {
        print("      Python com fontTools não encontrado; compilação pulada")
        return
    }
    check((try? FeatureCompiler.check(font: sample, python: python)) == .some(nil), "features geradas compilam no feaLib")
    var broken = sample
    if let i = broken.features.firstIndex(where: { $0.tag == "liga" }) {
        broken.features[i].code += "\nsub f by nada;"
    }
    let error = (try? FeatureCompiler.check(font: broken, python: python)) ?? nil
    check(error?.section?.name == "liga" && error?.line == 2, "erro apontado na feature e linha (\(error?.localizedDescription ?? "-"))")

    if let ttf = try? TTFExporter.data(for: unit, masterID: regular),
       let compiled = try? FeatureCompiler.addFeatures(
           to: ttf, fea: unit.featureFile(extra: positioning).text, sections: unit.featureFile(extra: positioning).sections,
           python: python) {
        let tags = ["GSUB", "GPOS", "GDEF"].filter { compiled.range(of: Data($0.utf8)) != nil }
        check(tags == ["GSUB", "GPOS", "GDEF"], "TTF nativo recebe GSUB, GPOS e GDEF")
    } else {
        check(false, "features não entraram no TTF")
    }
}

/// ccmp (dotless i/j before top marks) and ordn (figures + ª º №), generated
/// when the glyphs the Handbook names are there, and compiled with feaLib.
func runCcmpOrdnChecks() {
    section("Features automáticas ccmp e ordn")
    var font = FontDocument()
    font.masters = [FontMaster(id: "m", name: "Regular")]
    let figures = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine"]
    let codes: [(String, UInt32)] = [("i", 0x69), ("idotless", 0x131), ("j", 0x6A), ("acutecomb", 0x301), ("N", 0x4E),
                                     ("o", 0x6F), ("a", 0x61), ("O", 0x4F), ("period", 0x2E), ("ordfeminine", 0xAA),
                                     ("ordmasculine", 0xBA), ("numero", 0x2116)]
        + figures.enumerated().map { ($0.element, UInt32(0x30 + $0.offset)) }
    for (name, code) in codes {
        var glyph = Glyph(name: name, unicode: code, layers: [Layer(layerId: "m", width: 500)])
        glyph.layers[0].paths = [.rectangle(x0: 50, y0: 0, x1: 450, y1: 500)]
        if name == "acutecomb" { glyph.layers[0].anchors = [Anchor(name: "_top", x: 250, y: 500)] }
        font.glyphs.append(glyph)
    }
    font.updateAutomaticFeatures()
    let ccmp = font.features.first { $0.tag == "ccmp" }?.code ?? ""
    let ordn = font.features.first { $0.tag == "ordn" }?.code ?? ""
    check(ccmp.contains("@CombiningTopAccents = [acutecomb];") && ccmp.contains("sub i' @CombiningTopAccents by idotless;")
          && !ccmp.contains("sub j'"),
          "ccmp: i sem pingo antes de acento de cima (j sem forma sem pingo fica fora)")
    check(ordn.contains("[a]' by ordfeminine;") && ordn.contains("[O o]' by ordmasculine;")
          && ordn.contains("sub N o period by numero;"),
          "ordn: a/o depois de algarismo e N o . → №")
    var missing = font
    missing.glyphs.removeAll { $0.name == "numero" }
    missing.updateAutomaticFeatures()
    check(!missing.features.contains { $0.tag == "ordn" }, "sem numero não há ordn")

    // Export refreshes automatic features only (Glyphs updates them when exporting).
    var stale = font
    if let i = stale.features.firstIndex(where: { $0.tag == "ccmp" }) { stale.features[i].code = "# velho" }
    stale.features.removeAll { $0.tag == "ordn" }
    var manual = Feature(tag: "liga", code: "sub f i by fi;")
    manual.automatic = false
    stale.features.append(manual)
    let exported = stale.refreshingAutomaticFeatures()
    check(exported.features.first { $0.tag == "ccmp" }?.code == ccmp
          && exported.features.first { $0.tag == "liga" }?.code == "sub f i by fi;"
          && !exported.features.contains { $0.tag == "ordn" },
          "export: features automáticas ganham código novo, manuais ficam, as que faltam não são criadas")
    var allManual = FontDocument()
    allManual.features = [Feature(tag: "kern", code: "pos a b -10;")]
    check(allManual.refreshingAutomaticFeatures() == allManual, "sem nada automático, o export usa as features como estão")
    guard let python = FeatureCompiler.findPython() else { return }
    check((try? FeatureCompiler.check(font: font, python: python)) == .some(nil), "ccmp e ordn compilam no feaLib")
}

private func checkLegacyFeatureNames() {
    section("Nomes de conjuntos estilísticos e notas de fontes legadas")
    let old = #"""
    { familyName = Test; fontMaster = ({id = M;}); glyphs = ();
      features = ({ name = ss01; code = "sub a by b;"; notes = "Name: Café"; },
                  { name = ss02; code = "sub b by a;"; notes = "featureNames {
                     name \"Default\";
                     name 3 1 0x416 \"Flor\\0022\";
                  };"; },
                  { name = ss03; code = ""; notes = "featureNames { name 1 0 0 \"Mac\"; };"; },
                  { name = liga; code = ""; notes = "Name: Editorial"; },
                  { name = ss04; code = "featureNames { name \"Manual\"; };"; notes = "Name: Old"; });
      classes = ({name = cls; code = "a b"; notes = "Classe";});
      featurePrefixes = ({name = Pre; code = ""; notes = "Prefixo";});
    }
    """#
    do {
        var font = try GlyphsFile.parse(data: Data(old.utf8))
        let file = font.featureFile()
        check(font.features[0].nameTranslations.first?.value == "Café"
              && font.features[1].nameTranslations.last?.language == "PTG-BR"
              && font.features[1].nameTranslations.last?.value == "Flor\"",
              "notas v2 geram o nome padrão e o nome traduzido com escape AFDKO")
        let section = file.sections.first { $0.name == "ss02" }
        check(section.map { file.text.components(separatedBy: "\n")[$0.firstLine-1] == "sub b by a;" } == true
              && file.text.contains("name 3 1 0x0416") && !file.text.contains("Editorial"),
              "nomes gerados entram no FEA sem deslocar as linhas de diagnóstico do código")
        check(font.features[2].code.contains("name 1 0 0") && font.features[3].nameTranslations.isEmpty
              && font.features[4].nameTranslations.isEmpty && !file.text.contains("Old"),
              "nome Macintosh é mantido no código e um bloco explícito tem precedência")
        font.features[0].nameTranslations = []
        font.features[1].nameTranslations = [("dflt", "New"), ("PTG-BR", "Novo")]
        let copy = try GlyphsFile.parse(data: Data(GlyphsFile.serialize(font).utf8))
        check(copy.features[0].nameTranslations.isEmpty && copy.features[1].nameTranslations.last?.value == "Novo"
              && copy.features[0].extra["notes"]?.text == "Name: Café"
              && copy.classes[0].extra["notes"]?.text == "Classe" && copy.featurePrefixes[0].extra["notes"]?.text == "Prefixo",
              "editar ou remover traduções antes de salvar mantém as notas dos três tipos de item")
    } catch {
        check(false, "conversão dos nomes de features: \(error)")
    }
}
