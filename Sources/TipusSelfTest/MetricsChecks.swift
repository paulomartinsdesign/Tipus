import Foundation
import TipusCore

private func near(_ a: Double, _ b: Double, _ eps: Double = 0.01) -> Bool { abs(a - b) <= eps }

/// Sidebearings, metrics keys and kerning (P3).
func runMetricsChecks() {
    section("Métricas e kerning (P3)")
    guard let unit = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans3.glyphs")),
          let unitV2 = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans.glyphs"))
    else {
        check(false, "fixtures de métricas não carregaram")
        return
    }
    let light = unit.masters[0].id
    func layer(_ font: FontDocument, _ name: String, _ master: String) -> Layer {
        font.glyph(named: name)!.layers.first { $0.layerId == master }!
    }

    // Reference values from fontTools BoundsPen on glyphsLib's UFO (master Light).
    let reference: [(String, Double, Double)] = [("A", 45, 45), ("a", 80, 87), ("adieresis", 80, 87),
                                                 ("n", 100, 90), ("dieresis", 88, 311)]
    let wrong = reference.filter { name, lsb, rsb in
        let m = unit.sidebearings(of: layer(unit, name, light))
        return !(near(m.left, lsb) && near(m.right, rsb))
    }.map(\.0)
    check(wrong.isEmpty, "sidebearings iguais ao fontTools (curvas e componentes) \(wrong)")
    check(near(unit.outlineBounds(of: layer(unit, "a", light))!.minY, -10), "bounds pelos extremos da curva, não pelas alças")

    var edit = unit
    let gi = edit.glyphIndex(named: "A")!, li = edit.glyphs[gi].layers.firstIndex { $0.layerId == light }!
    let anchorX = edit.glyphs[gi].layers[li].anchors[0].x
    edit.setLeftSidebearing(60, glyph: gi, layer: li)
    let afterLeft = edit.sidebearings(of: edit.glyphs[gi].layers[li])
    check(near(afterLeft.left, 60) && near(afterLeft.right, 45) && near(afterLeft.width, 608)
            && near(edit.glyphs[gi].layers[li].anchors[0].x, anchorX + 15),
          "LE = 60: contorno e âncoras andam, LD fica, largura 608")
    edit.setRightSidebearing(30, glyph: gi, layer: li)
    check(near(edit.sidebearings(of: edit.glyphs[gi].layers[li]).right, 30), "LD = 30 muda só a largura")

    // Metrics keys on the sample font.
    var sample = SampleFont.make()
    let m = sample.masters[0].id
    func sb(_ name: String) -> (left: Double, right: Double, width: Double) {
        sample.sidebearings(of: sample.glyph(named: name)!.layers.first { $0.layerId == m }!)
    }
    func setKeys(_ name: String, _ keys: MetricsKeys) { sample.glyphs[sample.glyphIndex(named: name)!].metricsKeys = keys }
    setKeys("B", MetricsKeys(left: "=H", right: "=|H+10"))
    setKeys("C", MetricsKeys(left: "=B"))
    setKeys("O", MetricsKeys(left: "=|"))
    setKeys("D", MetricsKeys(left: "40", width: "=H*1.5"))
    setKeys("E", MetricsKeys(left: "=nada"))
    let failed = sample.applyAllMetricsKeys()
    let h = sb("H"), b = sb("B")
    check(near(b.left, h.left) && near(b.right, h.left + 10), "=H e =|H+10")
    check(near(sb("C").left, h.left), "cadeia C → B → H")
    check(near(sb("O").left, sb("O").right), "=| deixa os lados iguais")
    check(near(sb("D").left, 40) && near(sb("D").width, h.width * 1.5), "valor fixo 40 e largura =H*1.5")
    check(failed == ["E: =nada"], "key inválida é informada (\(failed))")

    // Kerning groups and exceptions.
    var kern = SampleFont.make()
    for (name, left, right) in [("A", "A", "A"), ("V", "V", "V"), ("W", "V", "V")] {
        let i = kern.glyphIndex(named: name)!
        kern.glyphs[i].leftKerningGroup = left
        kern.glyphs[i].rightKerningGroup = right
    }
    kern.setKerning(master: m, left: "A", right: "V", value: -50)
    check(kern.kerningPairs(master: m) == [KerningPair(left: "@MMK_L_A", right: "@MMK_R_V", value: -50)],
          "par entre grupos (@MMK_L_A, @MMK_R_V)")
    check(kern.kerning(master: m, left: "A", right: "W")?.value == -50, "W herda o kerning do grupo V")
    kern.setKerning(master: m, left: "A", right: "W", value: -80, exception: true)
    check(kern.kerning(master: m, left: "A", right: "W")?.value == -80
            && kern.kerning(master: m, left: "A", right: "V")?.value == -50, "exceção A–W vale só para W")
    kern.setKerning(master: m, left: "A", right: "W", value: nil, exception: true)
    check(kern.kerning(master: m, left: "A", right: "W")?.value == -50, "remover a exceção volta ao grupo")
    check(kern.glyphs(inGroup: "V", side: .left) == ["V", "W"], "membros do grupo esquerdo V")

    // Files: groups and keys read from both formats; kerning interpolates.
    let groups = { (f: FontDocument) in f.glyphs.map { "\($0.name):\($0.leftKerningGroup ?? "-")/\($0.rightKerningGroup ?? "-")/\($0.metricsKeys)" } }
    check(groups(unit) == groups(unitV2).filter { !$0.hasPrefix("I:") } && unit.glyph(named: "A")?.leftKerningGroup == "A",
          "grupos e metrics keys iguais em Glyphs 2 e 3")
    if let regular = unit.instances.first(where: { $0.name == "Regular" }),
       let instance = try? unit.instanceFont(regular).font,
       let masterRegular = unit.masters.first(where: { $0.axesValues == regular.axesValues }) {
        check(instance.kerning["instance"] == unit.kerning[masterRegular.id], "kerning da instância Regular = master Regular")
    } else {
        check(false, "instância Regular sem kerning")
    }
}
