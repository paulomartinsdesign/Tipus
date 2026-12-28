import Foundation
import TipusCore

/// Glyph data, smart components, anchor propagation and composites (P4).
func runGlyphDataChecks() {
    section("Dados de glifo, smart components, âncoras e compostos (P4)")

    let A = GlyphData.info(forName: "A")
    check(A.unicode == 0x41 && A.category == "Letter" && A.subCategory == "Uppercase" && A.script == "Latin",
          "A: Letter, Uppercase, Latin")
    let comb = GlyphData.info(forUnicode: 0x0308)
    check(comb.name == "dieresiscomb" && comb.category == "Mark" && comb.subCategory == "Nonspacing",
          "U+0308: dieresiscomb, Mark, Nonspacing")
    let spacing = [0xA8, 0xB4, 0x2DA, 0x384].map { GlyphData.info(forUnicode: $0) }
    check(spacing.allSatisfy { $0.category == "Mark" && $0.subCategory == "Spacing" }
          && GlyphData.info(forUnicode: 0x2C2).category == "Symbol" && GlyphData.info(forName: "dieresis").category == "Mark",
          "acentos espaçados (¨ ´ ˚ ΄) são Mark/Spacing; outros modificadores seguem Symbol")
    let de = GlyphData.info(forName: "uni0414")
    check(de.script == "Cyrillic" && de.subCategory == "Uppercase", "uni0414: Cyrillic, Uppercase")
    let sc = GlyphData.info(forName: "a.sc")
    check(sc.unicode == nil && sc.category == "Letter" && sc.script == "Latin", "a.sc: dados do a, sem Unicode")
    check(GlyphData.info(forName: "f_f_i").subCategory == "Ligature", "f_f_i: Ligature")
    check(GlyphData.name(for: 0x31) == "one" && GlyphData.name(for: 0xC4) == "Adieresis"
            && GlyphData.name(for: 0x0410) == "uni0410" && GlyphData.unicode(forName: "Adieresis") == 0xC4,
          "nomes AGLFN e uniXXXX nos dois sentidos")
    check(GlyphData.decomposition(of: 0x01D6) == [0x00FC, 0x0304], "decomposição canônica (ǖ → ü + U+0304)")

    guard var unit = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans3.glyphs"))
    else {
        check(false, "UnitTestSans3 não carregou")
        return
    }
    let light = unit.masters[0].id, regular = unit.masters[1].id
    func layer(_ name: String, _ master: String) -> Layer {
        unit.glyph(named: name)!.layers.first { $0.layerId == master }!
    }

    // Smart components: references from fontTools BoundsPen on glyphsLib's UFOs.
    let smart = [("h", light, 100.0, 100.0), ("m", light, 100, 100), ("h", regular, 77, 77), ("m", regular, 77, 77)]
    check(smart.allSatisfy { name, master, lsb, rsb in
        let s = unit.sidebearings(of: layer(name, master))
        return abs(s.left - lsb) < 0.01 && abs(s.right - rsb) < 0.01
    }, "smart components h/m: sidebearings iguais ao glyphsLib")
    check(unit.propagatedAnchors(of: unit.glyph(named: "m")!, layer: layer("m", light)).map(\.x) == [645],
          "âncora connect do m vem do smart component (645)")
    let adieresis = unit.propagatedAnchors(of: unit.glyph(named: "Adieresis")!, layer: layer("Adieresis", light))
    check(adieresis.first { $0.name == "top" }.map { ($0.x, $0.y) } ?? (0, 0) == (298, 880)
            && adieresis.contains { $0.name == "ogonek" }, "Adieresis herda âncoras: top empilhado em (298, 880)")

    // Composites: give the font combining marks copied from the spacing dieresis.
    for (name, code) in [("dieresiscomb", 0x0308), ("macroncomb", 0x0304)] {
        var mark = unit.glyph(named: "dieresis")!
        mark.name = name
        mark.unicode = UInt32(code)
        unit.glyphs.append(mark)
    }
    check(unit.compositeRecipe(for: "Adieresis").map { $0.parts } == ["A", "dieresiscomb"], "receita Adieresis = A + dieresiscomb")
    let original = unit.masters.map { m in Array(layer("Adieresis", m.id).components.last!.transform.suffix(2)) }
    let problems = unit.makeComposite(named: "Adieresis")
    let offsets = unit.masters.map { m in Array(layer("Adieresis", m.id).components.last!.transform.suffix(2)) }
    check(problems.isEmpty && offsets == original,
          "marca posicionada pelas âncoras igual ao arquivo nos 3 masters \(offsets)")
    _ = unit.makeComposite(named: "uni01DF")
    let stacked = layer("uni01DF", light).components
    let dieresisTop = unit.propagatedAnchors(of: unit.glyph(named: "dieresiscomb")!, layer: layer("dieresiscomb", light))
        .first { $0.name == "top" }!
    check(stacked.map(\.ref) == ["a", "dieresiscomb", "macroncomb"]
            && stacked[2].transform[5] == stacked[1].transform[5] + dieresisTop.y - layer("macroncomb", light).anchors.first { $0.name == "_top" }!.y,
          "ǟ: mácron empilhado sobre a diérese")

    let added = unit.addGlyphs(["Ä", "a_a", "uni0410:uni0412", "A"])
    let lig = layer("a_a", light)
    check(added.skipped == ["Adieresis", "A"] && added.added.contains("uni0411")
            && lig.components.map(\.ref) == ["a", "a"] && lig.components[1].transform[4] == layer("a", light).width,
          "Adicionar glifos: caracteres, ligatura lado a lado, faixa, existentes pulados")
}
