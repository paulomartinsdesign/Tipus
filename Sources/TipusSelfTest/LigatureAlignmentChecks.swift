import TipusCore

func runLigatureAlignmentChecks() {
    section("Alinhamento de ligaduras compostas")
    var font = SampleFont.make()
    guard let master = font.primaryMaster else { return check(false, "master da ligadura") }
    let id = master.id
    let topA = Anchor(name: "top", x: 170, y: 620)
    let topV = Anchor(name: "top", x: 240, y: 640)
    var a = Layer(layerId: id, width: 500)
    a.anchors = [topA]
    var v = Layer(layerId: id, width: 550)
    v.anchors = [topV]
    var acute = Layer(layerId: id, width: 0)
    acute.anchors = [Anchor(name: "_top", x: 30, y: 50), Anchor(name: "top", x: 55, y: 185)]
    font.glyphs = [Glyph(name: "A", layers: [a]), Glyph(name: "V", layers: [v]),
                   Glyph(name: "acutecomb", layers: [acute])]
    font.setKerning(master: id, left: "A", right: "V", value: -85)
    _ = font.makeComposite(named: "A_V")
    guard let ligatureIndex = font.glyphIndex(named: "A_V"),
          let generated = font.glyphs[ligatureIndex].layer(for: id) else {
        return check(false, "gerar A_V automaticamente")
    }
    func offsets(_ layer: Layer) -> [[Double]] {
        layer.components.map { Array($0.transform.suffix(2)) }
    }
    check(offsets(generated) == [[0, 0], [415, 0]] && generated.width == 965,
          "A_V gerada respeita o kerning de -85 e avança 965 unidades")

    var marked = generated
    marked.components = [Component(ref: "A"), Component(ref: "acutecomb"), Component(ref: "V"),
                         Component(ref: "acutecomb"), Component(ref: "acutecomb")]
    marked.components[4].extra["anchor"] = .string("top_1")
    check(font.alignComponents(in: &marked) && marked.width == 965
          && offsets(marked) == [[0, 0], [140, 570], [415, 0], [625, 590], [165, 705]],
          "marcas intercaladas seguem a base atual e top_1 empilha na primeira")
    check(!font.alignComponents(in: &marked), "realinhar uma segunda vez preserva a posição")

    var edited = font
    edited.glyphs[0].layers[0].width += 40
    let changed = edited.realignComposites(using: ["A"], previous: font)
    check(changed == ["A_V"] && edited.glyphs[ligatureIndex].layers[0].width == 1005
          && offsets(edited.glyphs[ligatureIndex].layers[0])[1] == [455, 0],
          "mudar a largura da base move o componente seguinte e atualiza o avanço")

    var kerned = font
    kerned.setKerning(master: id, left: "A", right: "V", value: -65)
    check(kerned.realignComposites(using: [], previous: font) == ["A_V"]
          && offsets(kerned.glyphs[ligatureIndex].layers[0])[1] == [435, 0]
          && kerned.glyphs[ligatureIndex].layers[0].width == 985,
          "mudar apenas o kerning realinha a ligadura e atualiza a largura")
    var placed = font
    placed.glyphs[ligatureIndex].layers[0].components[1].transform[4] = 425
    var kernedPlaced = placed
    kernedPlaced.setKerning(master: id, left: "A", right: "V", value: -65)
    check(kernedPlaced.realignComposites(using: [], previous: placed).isEmpty
          && offsets(kernedPlaced.glyphs[ligatureIndex].layers[0])[1] == [425, 0],
          "mudar o kerning conserva compostos que já tinham posição manual")
    var rtl = font
    rtl.setKerning(master: id, left: "A", right: "V", value: -50, direction: .rightToLeft)
    check(rtl.realignComposites(using: [], previous: font).isEmpty && rtl.glyphs == font.glyphs,
          "mudar o kerning RTL mantém as ligaduras LTR nas mesmas posições")

    var joined = font
    joined.glyphs[0].layers[0].anchors.append(Anchor(name: "#exit", x: 410, y: 310))
    joined.glyphs[1].layers[0].anchors += [Anchor(name: "#entry", x: 20, y: 240),
                                           Anchor(name: "#exit", x: 400, y: 300)]
    joined.glyphs[2].layers[0].anchors.append(Anchor(name: "#exit", x: 15, y: 45))
    _ = joined.makeComposite(named: "A_V_V")
    guard let chain = joined.glyph(named: "A_V_V")?.layer(for: id) else {
        return check(false, "geração da ligadura cursiva")
    }
    check(offsets(chain) == [[0, 0], [390, 70], [770, 130]] && chain.width == 1320,
          "três bases unem saída e entrada em ambos os eixos, inclusive com kerning definido")
    let recipes = joined.addGlyphs(["A+V+V=m", "m=m.alt", "A+V=m", "A+missing=bad",
                                     "A++V=emptyPart", "A=bad=name", "="])
    check(recipes.composites == ["m", "m.alt"] && recipes.skipped == ["m"]
          && recipes.problems.count == 3 && joined.glyph(named: "equal") != nil
          && joined.glyph(named: "bad") == nil && joined.glyph(named: "emptyPart") == nil,
          "receitas respeitam a ordem, preservam destinos existentes e rejeitam partes inválidas")
    let recipeLayer = joined.glyph(named: "m")?.layer(for: id)
    check(recipeLayer?.components.map(\.ref) == ["A", "V", "V"]
          && recipeLayer?.width == 1320 && recipeLayer.map(offsets) == offsets(chain)
          && joined.glyph(named: "m.alt")?.layer(for: id)?.width == 1320,
          "receita com nome próprio usa as junções cursivas e pode servir de base à próxima")
    var incompleteMaster = joined
    incompleteMaster.masters.append(FontMaster(id: "MissingLayer", name: "Bold"))
    let rejected = incompleteMaster.addGlyphs(["A+V=incomplete"])
    check(rejected.added.isEmpty && rejected.problems.first?.contains("Bold") == true
          && incompleteMaster.glyph(named: "incomplete") == nil,
          "uma parte ausente em outro master não cria um composto parcial")
    var withMark = chain
    withMark.components.insert(Component(ref: "acutecomb"), at: 2)
    _ = joined.alignComponents(in: &withMark)
    check(offsets(withMark) == [[0, 0], [390, 70], [600, 660], [770, 130]],
          "marca acompanha a base deslocada e sua saída não interfere na junção seguinte")
    let inherited = joined.propagatedAnchors(of: Glyph(name: "A_V_V"), layer: withMark)
    check(inherited.first { $0.name == "#exit" } == Anchor(name: "#exit", x: 1170, y: 430)
          && !inherited.contains { $0.name.hasPrefix("#entry") },
          "o composto expõe a saída da última base para encaixar em outro composto")
    joined.glyphs[1].layers[0].anchors.removeAll { $0.name == "#exit" }
    var incomplete = chain
    _ = joined.alignComponents(in: &incomplete)
    check(offsets(incomplete)[2] == [940, 0] && incomplete.width == 1490,
          "base sem saída encerra a cadeia e a próxima usa seu avanço normal")

    var manual = generated
    manual.components[1].automaticAlignment = false
    let before = manual
    check(!edited.alignComponents(in: &manual) && manual == before,
          "componente que tem alinhamento desligado conserva a posição manual")
}
