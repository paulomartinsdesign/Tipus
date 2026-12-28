import Foundation
import TipusCore

/// The Edit View line: the tab's text laid out with advances and kerning,
/// and text rebuilt from glyphs after typing in the canvas.
func runEditLineChecks() {
    runBidirectionalChecks()
    runVerticalEditLineChecks()
    section("Linha da área de edição")
    guard var font = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans3.glyphs")),
          let light = font.masters.first(where: { $0.name == "Light" }) else {
        return check(false, "fixture")
    }
    func width(_ name: String) -> Double { font.glyph(named: name)?.layer(for: light.id)?.width ?? -1 }
    let line = font.editLine(names: ["h", "m", "n"], masterID: light.id)
    check(line.map(\.name) == ["h", "m", "n"] && line[0].x == 0 && line[0].width == 511
          && line[1].x == width("h") && line[2].x == width("h") + width("m"),
          "glifos lado a lado pelas larguras do master (h Light = 511)")
    font.setKerning(master: light.id, left: "h", right: "m", value: -20, exception: true)
    let kerned = font.editLine(names: ["h", "m", "n"], masterID: light.id)
    check(kerned[1].kerning == -20 && kerned[1].x == width("h") - 20 && kerned[2].x == kerned[1].maxX,
          "kerning entre vizinhos desloca o glifo seguinte")
    check(font.editLine(names: ["h", "m"], masterID: light.id, kerning: false)[1].x == width("h"),
          "modo sem kerning: glifos só pelas larguras")
    check(font.editLine(names: ["h", "nada", "m"], masterID: light.id).map(\.name) == ["h", "m"],
          "nomes sem glifo ficam fora da linha")

    check(font.editText(forNames: ["h", "m", "a.sc", "A"]) == "hm/a.sc A"
          && font.editText(forNames: ["a.sc", "h"]) == "/a.sc h",
          "texto da aba refeito: caracteres onde possível, /nome com espaço antes de caractere")
    let names = ["A", "a.sc", "space", "h", "Adieresis"].filter { font.glyph(named: $0) != nil }
    check(font.glyphNames(inText: font.editText(forNames: names)) == names,
          "texto refeito volta aos mesmos glifos")
    let lines = font.editNames(inText: "hm\nA/a.sc\n\nn")
    check(lines == ["h", "m", "\n", "A", "a.sc", "\n", "\n", "n"]
          && font.editText(forNames: lines) == "hm\nA/a.sc\n\nn",
          "quebras de linha ficam no texto da aba e voltam iguais")
    let multi = font.editLine(names: lines, masterID: light.id)
    check(multi.count == lines.count && multi[3].x == 0 && multi[3].y == -font.editLineHeight
          && multi[7].y == -3 * font.editLineHeight && multi[2].isLineBreak && multi[2].x == multi[1].maxX,
          "cada linha recomeça em x 0, uma altura de linha (1,2 em) abaixo")
    let standardHeight = Double(font.unitsPerEm) * 1.2
    let heightParameter = "EditView Line Height"
    let customHeight = CustomParameter(name: heightParameter, value: .number("1750.5"))
    font.customParameters.append(customHeight)
    let reloaded = try? GlyphsFile.parse(data: Data(GlyphsFile.serialize(font).utf8))
    let customLines = reloaded?.editLine(names: lines, masterID: light.id, direction: .rightToLeft)
    check(reloaded?.editLineHeight == 1750.5 && customLines?[3].y == -1750.5
          && customLines?[7].y == -5251.5 && CustomParameter.suggestions(for: "EditView").contains(heightParameter),
          "altura em unidades da fonte personaliza as linhas e sobrevive à gravação")
    var disabledHeight = customHeight
    disabledHeight.disabled = true
    font.customParameters = [disabledHeight]
    let ignoresDisabled = font.editLineHeight == standardHeight
    font.customParameters = [CustomParameter(name: heightParameter, value: .number("-100"))]
    check(ignoresDisabled && font.editLineHeight == standardHeight,
          "altura desativada ou inválida usa a distância padrão")
    let spacing = font.editNames(inText: "n/Placeholder n/nada")
    check(spacing == ["n", "Placeholder", "n"] && font.editText(forNames: spacing) == "n/Placeholder n"
          && font.glyphNames(inText: "n/Placeholder n") == ["n", "n"],
          "placeholder fica no texto da aba (e fora das listas de glifos comuns)")
    let shown = font.editLine(names: spacing, masterID: light.id, placeholder: "m")
    check(shown.map(\.name) == ["n", "m", "n"] && shown[2].x == width("n") + width("m")
          && font.editLine(names: spacing, masterID: light.id, placeholder: "o").count == 2,
          "placeholder mostra o glifo atual com as larguras dele")
    check(font.glyphNames(typing: "hm€") == ["h", "m"] || font.glyphNames(typing: "hm€").prefix(2) == ["h", "m"],
          "caracteres digitados viram glifos pelo Unicode")
}

/// Spacing and kerning shortcuts of the text tool, on the model.
func runSpacingShortcutChecks() {
    section("Espaçamento pela área de edição")
    guard var font = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans3.glyphs")),
          let light = font.masters.first(where: { $0.name == "Light" }),
          let a = font.glyphIndex(named: "a"),
          let l = font.glyphs[a].layers.firstIndex(where: { $0.layerId == light.id }) else {
        return check(false, "fixture")
    }
    let before = font.sidebearings(of: font.glyphs[a].layers[l])
    font.adjustSidebearings(glyph: a, layer: l, left: 10, right: 0)
    let wider = font.sidebearings(of: font.glyphs[a].layers[l])
    check(abs(wider.left - (before.left + 10)) < 1e-6 && abs(wider.right - before.right) < 1e-6
          && abs(wider.width - (before.width + 10)) < 1e-6,
          "LSB +10 move o contorno e aumenta a largura; RSB fica")
    font.adjustSidebearings(glyph: a, layer: l, left: 0, right: -1)
    let tighter = font.sidebearings(of: font.glyphs[a].layers[l])
    check(abs(tighter.right - (before.right - 1)) < 1e-6 && abs(tighter.left - wider.left) < 1e-6,
          "RSB −1 só muda a largura")
    font.adjustSidebearings(glyph: a, layer: l, left: 5, right: -5)
    let shifted = font.sidebearings(of: font.glyphs[a].layers[l])
    check(abs(shifted.width - tighter.width) < 1e-6 && abs(shifted.left - (tighter.left + 5)) < 1e-6,
          "deslocar o contorno mantém a largura")
    if let space = font.glyphIndex(named: "space"), let sl = font.glyphs[space].layers.firstIndex(where: { $0.layerId == light.id }) {
        let w = font.glyphs[space].layers[sl].width
        font.adjustSidebearings(glyph: space, layer: sl, left: 10, right: 10)
        check(font.glyphs[space].layers[sl].width == w + 20, "glifo sem contorno: só a largura muda")
    }
    font.adjustKerning(master: light.id, left: "h", right: "a", by: -10)
    font.adjustKerning(master: light.id, left: "h", right: "a", by: 1)
    check(font.kerning(master: light.id, left: "h", right: "a")?.value == -9
          && font.editLine(names: ["h", "a"], masterID: light.id)[1].kerning == -9,
          "kerning por atalho entra na linha da área de edição")
}

/// Kerning window tools: filter, clean up, compress.
func runKerningToolsChecks() {
    section("Ferramentas da janela de kerning")
    var font = FontDocument()
    font.masters = [FontMaster(id: "m1", name: "Regular")]
    for (name, code) in [("T", 0x54), ("o", 0x6F), ("e", 0x65), ("a", 0x61)] {
        var g = Glyph(name: name, unicode: UInt32(code), layers: [Layer(layerId: "m1", width: 500)])
        if name != "T" { g.leftKerningGroup = "o" } else { g.rightKerningGroup = "T" }
        font.glyphs.append(g)
    }
    font.kerning["m1"] = [
        "T": ["o": -50, "e": -50, "nada": -10],
        "@MMK_L_T": ["@MMK_R_o": -40, "@MMK_R_sumiu": -5],
        "o": ["a": 0],
    ]
    check(font.kerningPairs(master: "m1", matching: "Sum").count == 1 && font.kerningPairs(master: "m1", matching: "").count == 6
          && font.kerningPairs(master: "m1", matching: "t").count == 5,
          "filtro por nome de glifo ou grupo, sem diferenciar maiúsculas")
    var cleaned = font
    check(cleaned.cleanUpKerning(master: "m1") == 3 && cleaned.kerningPairs(master: "m1").count == 3,
          "limpar remove valor 0, glifo inexistente e grupo sem glifos")
    var compressed = cleaned
    compressed.kerning["m1"]?["@MMK_L_T"] = nil
    check(compressed.compressKerning(master: "m1") == 2
          && compressed.kerning["m1"]?["@MMK_L_T"]?["@MMK_R_o"] == -50 && compressed.kerning["m1"]?["T"] == nil
          && compressed.kerning(master: "m1", left: "T", right: "a")?.value == -50,
          "compactar: exceções iguais viram par de grupos (vale para o grupo todo)")
    var kept = cleaned
    kept.kerning["m1"]?["T"]?["e"] = -40
    check(kept.compressKerning(master: "m1") == 1 && kept.kerning["m1"]?["T"]?["o"] == -50
          && kept.kerning["m1"]?["T"]?["e"] == nil && kept.kerning["m1"]?["@MMK_L_T"]?["@MMK_R_o"] == -40,
          "compactar: exceção igual ao grupo sai, diferente fica")
    check(font.kerningMembers(of: "@MMK_R_o") == ["o", "e", "a"] && font.kerningMembers(of: "@MMK_L_T") == ["T"]
          && font.kerningMembers(of: "@MMK_R_sumiu").isEmpty && font.kerningMembers(of: "e") == ["e"]
          && font.kerningMembers(of: "nada").isEmpty,
          "membros de um grupo na ordem da fonte; glifo vale por si; nome desconhecido não tem membros")
    check(font.kerningPairText(left: "@MMK_L_T", right: "@MMK_R_o") == "/T/o"
          && font.kerningPairText(left: "T", right: "e") == "/T/e"
          && font.kerningPairText(left: "T", right: "@MMK_R_sumiu") == nil,
          "abrir par em aba: primeiro glifo de cada lado; grupo vazio não abre")
}

/// Exceptions through the Info box locks (Handbook, Kerning: unlocking ö with
/// the cursor between T and ö makes an exception that still uses T's group).
func runKerningLockChecks() {
    section("Cadeados de kerning")
    var font = FontDocument()
    font.masters = [FontMaster(id: "m1", name: "Regular")]
    for name in ["T", "o", "odieresis", "x"] {
        var g = Glyph(name: name, layers: [Layer(layerId: "m1", width: 500)])
        if name == "T" { g.rightKerningGroup = "T" }
        if name.hasPrefix("o") { g.leftKerningGroup = "o" }
        font.glyphs.append(g)
    }
    font.kerning["m1"] = ["@MMK_L_T": ["@MMK_R_o": -60]]
    check(font.kerningLocks(master: "m1", left: "T", right: "odieresis") == (true, true)
          && font.kerningLocks(master: "m1", left: "x", right: "o") == (true, true),
          "par de grupos: os dois cadeados fechados (sem grupo conta como fechado)")
    var open = font
    open.setKerningLock(master: "m1", left: "T", right: "odieresis", leftSide: false, locked: false)
    check(open.kerning["m1"]?["@MMK_L_T"]?["odieresis"] == -60 && open.kerningLocks(master: "m1", left: "T", right: "odieresis") == (true, false),
          "abrir o cadeado de ö cria a exceção @T–ö com o valor em vigor")
    open.setKerningValue(master: "m1", left: "T", right: "odieresis", value: -30)
    check(open.kerning(master: "m1", left: "T", right: "odieresis")?.value == -30
          && open.kerning(master: "m1", left: "T", right: "o")?.value == -60,
          "editar o valor muda só a exceção; o resto do grupo fica")
    open.adjustKerning(master: "m1", left: "T", right: "odieresis", by: -5)
    check(open.kerning["m1"]?["@MMK_L_T"]?["odieresis"] == -35 && open.kerning["m1"]?["@MMK_L_T"]?["@MMK_R_o"] == -60,
          "atalho de kerning ajusta a exceção mista onde ela está")
    open.setKerningLock(master: "m1", left: "T", right: "odieresis", leftSide: false, locked: true)
    check(open.kerning == font.kerning, "fechar o cadeado remove a exceção e volta ao grupo")
    var both = font
    both.setKerningLock(master: "m1", left: "T", right: "odieresis", leftSide: true, locked: false)
    both.setKerningLock(master: "m1", left: "T", right: "odieresis", leftSide: false, locked: false)
    check(both.kerning["m1"]?["T"]?["odieresis"] == -60 && both.kerningLocks(master: "m1", left: "T", right: "odieresis") == (false, false),
          "dois cadeados abertos: exceção glifo a glifo")
    both.setKerningLock(master: "m1", left: "T", right: "odieresis", leftSide: true, locked: true)
    check(both.kerning["m1"]?["T"]?["odieresis"] == nil && both.kerning["m1"]?["@MMK_L_T"]?["odieresis"] == -60,
          "fechar um lado com o outro aberto passa a exceção para o grupo daquele lado")
}

/// Find glyphs to insert (Handbook, Entering Text: all space-separated terms
/// must match; a single character finds its glyph; Name/Unicode/All).
func runGlyphSearchChecks() {
    section("Buscar glifos para inserir")
    guard let font = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans3.glyphs")) else {
        return check(false, "fixture")
    }
    func names(_ q: String, _ scope: GlyphSearchScope = .all) -> [String] { font.searchGlyphs(q, scope: scope).map { font.glyphs[$0].name } }
    check(names("dier") == ["Adieresis", "adieresis", "dieresis"] && names("a dier", .name) == ["Adieresis", "adieresis"] && names("a dier").contains("dieresis"),
          "termos separados por espaço: todos precisam bater (\"a\" também acha U+00A8 em Todos)")
    check(names("00e4", .unicode) == ["adieresis"] && names("00e4", .name).isEmpty && names("ä").first == "adieresis",
          "Unicode em hexadecimal, escopo só nome, e um caractere acha o seu glifo primeiro")
    check(names("  ").isEmpty, "busca vazia não lista nada")
}

func runTextSelectionChecks() {
    section("Seleção de trecho no modo texto")
    var sel = EditTextSelection(caret: 2)
    check(sel.range == nil, "sem âncora não há trecho")
    sel.move(to: 4, extend: true)
    check(sel.range == 2..<4 && sel.anchor == 2, "⇧→ estende a partir do cursor")
    sel.move(to: 1, extend: true)
    check(sel.range == 1..<2, "estender para trás do ponto de partida inverte o trecho")
    sel.move(to: 2, extend: true)
    check(sel.range == nil && sel.anchor == nil, "voltar ao ponto de partida esvazia o trecho")
    sel = EditTextSelection(caret: 3, anchor: 1)
    sel.move(to: 5, extend: false)
    check(sel.range == nil && sel.caret == 5, "mover sem ⇧ solta o trecho")

    let names = ["H", "a", "m", "\n", "b", "u"]
    let replaced = EditTextSelection(caret: 3, anchor: 1).replacing(in: names, with: ["o"])
    check(replaced?.names == ["H", "o", "\n", "b", "u"] && replaced?.caret == 2,
          "digitar troca o trecho e o cursor fica depois do texto novo")
    let deleted = EditTextSelection(caret: 1, anchor: 5).replacing(in: names, with: [])
    check(deleted?.names == ["H", "u"] && deleted?.caret == 1, "apagar tira o trecho, inclusive a quebra de linha")
    check(EditTextSelection(caret: 6, anchor: 0).replacing(in: names, with: []) == nil
          && EditTextSelection(caret: 6, anchor: 0).replacing(in: names, with: ["\n"]) == nil,
          "o texto não pode ficar sem nenhum glifo")
    let inserted = EditTextSelection(caret: 2).replacing(in: names, with: ["x", "y"])
    check(inserted?.names == ["H", "a", "x", "y", "m", "\n", "b", "u"] && inserted?.caret == 4,
          "sem trecho, insere no cursor")
    let clamped = EditTextSelection(caret: 40, anchor: 4).clamped(to: names.count)
    check(clamped.range == 4..<6, "trecho além do fim do texto (outra aba) fica dentro dele")
}

private func runVerticalEditLineChecks() {
    section("Texto vertical no canvas")
    let source = """
    { .formatVersion = 3; familyName = Vertical; unitsPerEm = 1000;
      axes = ({name = Weight; tag = wght;});
      metrics = ({type = ascender;}, {type = descender;});
      fontMaster = (
        {id = L; name = Light; axesValues = (0); metricValues = ({pos = 800;}, {pos = -200;});},
        {id = H; name = Heavy; axesValues = (100); metricValues = ({pos = 800;}, {pos = -200;});});
      glyphs = (
        {glyphname = A; kernBottom = one; layers = (
          {layerId = L; width = 600; vertOrigin = 40; vertWidth = 1100;},
          {layerId = H; width = 600; vertOrigin = -20; vertWidth = 1300;});},
        {glyphname = B; kernTop = two; layers = (
          {layerId = L; width = 400;}, {layerId = H; width = 400;});});
      kerningVertical = { L = { "@MMK_T_one" = { "@MMK_B_two" = -81; }; };
                          H = { "@MMK_T_one" = { "@MMK_B_two" = -101; }; }; };
      instances = ({name = Medium; axesValues = (50);});
    }
    """
    guard var font = try? GlyphsFile.parse(data: Data(source.utf8)) else { return check(false, "fonte vertical") }
    let vertical = EditLineDirection.topToBottom
    font.setKerning(master: "L", left: "A", right: "B", value: -30)
    font.setKerning(master: "L", left: "A", right: "B", value: -40, direction: .rightToLeft)
    let items = font.editLine(names: ["A", "B", "\n", "\n", FontDocument.placeholderName, "\n", "B"],
                              masterID: "L", placeholder: "A", direction: vertical)
    guard items.count == 7 else { return check(false, "sete posições incluindo colunas vazias") }
    check(items[0].x == -300 && items[1].x == -200 && items[0].centerX == items[1].centerX,
          "larguras diferentes são centralizadas na mesma coluna")
    check(items[0].y == -760 && items[0].topY == 0 && items[0].bottomY == -1100,
          "origem e avanço explícitos da camada")
    check(items[1].topY == -1019 && items[1].y == -1819 && items[1].verticalAdvance == 1000,
          "kerning de grupo vertical desloca a origem herdada do master")
    check(items[2].y == -2019 && items[3].x == -1200 && items[4].centerX == -2400 && items[4].topY == 0
          && items[6].topY == 0 && items[6].kerning == 0, "colunas à esquerda, placeholder e quebra sem kerning")
    let unkerned = font.editLine(names: ["A", "B"], masterID: "L", kerning: false, direction: vertical)
    check(unkerned[1].topY == -1100, "kerning vertical desligado")
    guard let instance = font.instances.first, let mid = try? font.instanceFont(instance).font else {
        return check(false, "interpolação de pares verticais")
    }
    let preview = mid.editLine(names: ["A", "B"], masterID: "instance", direction: vertical)
    check(preview.count == 2 && preview[0].y == -790 && preview[1].topY == -1109 && preview[1].kerning == -91,
          "instância intermediária reproduz o avanço com kerning do Glyphs 3 no HarfBuzz")
    font.setKerningLock(master: "L", left: "A", right: "B", leftSide: true, locked: false, direction: vertical)
    font.adjustKerning(master: "L", left: "A", right: "B", by: 10, direction: vertical)
    let pair = font.kerning(master: "L", left: "A", right: "B", direction: vertical)
    check(pair == KerningPair(left: "A", right: "@MMK_B_two", value: -71), "exceção apenas no glifo superior")
    guard var reopened = try? GlyphsFile.parse(data: Data(GlyphsFile.serialize(font).utf8)) else {
        return check(false, "reabertura da fonte vertical")
    }
    check(reopened.kerning(master: "L", left: "A", right: "B", direction: vertical) == pair
          && reopened.kerning(master: "L", left: "A", right: "B")?.value == -30
          && reopened.kerning(master: "L", left: "A", right: "B", direction: .rightToLeft)?.value == -40,
          "três direções independentes depois de salvar e reabrir")
    reopened.removeKerning(master: "L", left: "A", right: "B", direction: vertical)
    check(reopened.cleanUpKerning(master: "L", direction: vertical) == 0
          && reopened.kerning(master: "L", left: "A", right: "B", direction: vertical)?.value == -81
          && reopened.kerningPairText(left: "@MMK_T_one", right: "@MMK_B_two", direction: vertical) == "/A/B",
          "limpeza mantém grupos verticais e abre o par na ordem da escrita")
}
