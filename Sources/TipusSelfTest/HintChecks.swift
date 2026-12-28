import Foundation
import TipusCore

/// Manual PostScript hints (GlyphsSDK format v3 spec, `hint`: Stem with
/// origin/target, TopGhost/BottomGhost with target down/up).
func runHintChecks() {
    section("Hints PostScript manuais")
    guard let font = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans3.glyphs")),
          let a = font.glyph(named: "A"),
          let regular = font.masters.first(where: { $0.name == "Regular" }),
          let layer = a.layer(for: regular.id) else {
        return check(false, "fixture")
    }
    let hints = layer.postScriptHints.map(\.hint)
    check(hints.count == 2 && hints.allSatisfy { $0.kind == .stem && $0.horizontal },
          "A Regular do UnitTestSans3: 2 hastes horizontais lidas")
    let spans = hints.compactMap { layer.hintSpan($0) }
    check(spans.count == 2 && spans.allSatisfy { $0.high > $0.low } && spans.contains { $0.high >= 690 },
          "cada haste cobre o intervalo entre os seus dois nós (uma no ápice)")

    if let v2 = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans.glyphs")),
       let i = v2.glyph(named: "I") {
        let ghosts = i.layers.flatMap { $0.postScriptHints.map(\.hint) }.filter { $0.kind == .bottomGhost }
        check(!ghosts.isEmpty && ghosts.allSatisfy(\.horizontal), "formato 2: hint fantasma de baixo do I lido (origin \"{0, 0}\")")
    } else {
        check(false, "fixture v2")
    }

    var edited = layer
    edited.removePostScriptHints()
    check(edited.postScriptHints.isEmpty, "remover sem seleção tira todas as hastes")
    // Vertical stem across the left leg, given right node first: origin is the left one.
    let leg = layer.paths.indices.first { p in layer.paths[p].nodes.count > 4 } ?? 0
    let nodes = layer.paths[leg].nodes.indices.filter { layer.paths[leg].nodes[$0].y == 0 }
    if nodes.count >= 2 {
        let (n1, n2) = (nodes[0], nodes[1])
        let leftFirst = layer.paths[leg].nodes[n1].x < layer.paths[leg].nodes[n2].x
        check(edited.addStemHint(horizontal: false, from: (leg, leftFirst ? n2 : n1), to: (leg, leftFirst ? n1 : n2))
              && !edited.addStemHint(horizontal: false, from: (leg, n1), to: (leg, n2)),
              "haste vertical entre dois nós; a mesma haste não se repete")
        let stem = edited.postScriptHints.first?.hint
        check(stem.map { !$0.horizontal && $0.origin == (leg, leftFirst ? n1 : n2) } == true,
              "origem da haste é o nó mais à esquerda")
        check(edited.addGhostHint(at: (leg, n1)) && edited.postScriptHints.last?.hint.kind == .bottomGhost,
              "um nó embaixo vira hint fantasma de baixo")
    } else {
        check(false, "nós da base do A")
    }
    let top = layer.paths.indices.flatMap { p in layer.paths[p].nodes.indices.map { (p, $0) } }
        .max { layer.paths[$0.0].nodes[$0.1].y < layer.paths[$1.0].nodes[$1.1].y }!
    check(edited.addGhostHint(at: top) && edited.postScriptHints.last?.hint.kind == .topGhost
          && edited.hintSpan(edited.postScriptHints.last!.hint).map { $0.high - $0.low } == 20,
          "um nó no alto vira hint fantasma de cima, 20 unidades para dentro")

    // Saved like the fixture: type, horizontal, origin/target index paths, ghost target string.
    var saved = font
    if let g = saved.glyphIndex(named: "A"), let l = saved.glyphs[g].layers.firstIndex(where: { $0.layerId == regular.id }) {
        saved.glyphs[g].layers[l] = edited
    }
    let text = GlyphsFile.serialize(saved)
    let reread = try? GlyphsFile.parse(data: Data(text.utf8))
    let back = reread?.glyph(named: "A")?.layer(for: regular.id)?.postScriptHints.map(\.hint) ?? []
    check(back == edited.postScriptHints.map(\.hint) && text.contains("type = TopGhost;") && text.contains("target = down;"),
          "hastes e fantasmas sobrevivem a salvar, no formato do arquivo")

    // Deleting a node drops the hints on it; the others follow their nodes.
    var withStem = layer
    let before = withStem
    if let first = withStem.postScriptHints.first?.hint {
        withStem.paths[first.origin.path].nodes.remove(at: first.origin.node)
        withStem.keepCornerHints(after: before)
        check(withStem.postScriptHints.count == 1, "apagar um nó de uma haste tira a haste; a outra fica")
    }
}

/// Components selected and edited in the Edit view.
func runComponentEditingChecks() {
    section("Componentes no editor")
    guard let font = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans3.glyphs")),
          let glyph = font.glyph(named: "Adieresis"), var layer = glyph.layers.first, layer.components.count == 2 else {
        return check(false, "fixture")
    }
    var aligned = layer
    check(font.alignComponents(in: &aligned) || aligned == layer, "Adieresis começa alinhado automaticamente")
    let before = layer.components[1].transform
    layer.moveComponents([1], dx: 10, dy: -5)
    check(layer.components[1].transform[4] == before[4] + 10 && layer.components[1].transform[5] == before[5] - 5
          && layer.components[1].extra["alignment"]?.text == "-1" && layer.components[0].transform == glyph.layers[0].components[0].transform,
          "mover desloca só o componente escolhido e desliga o alinhamento automático dele")
    var realigned = layer
    check(!font.alignComponents(in: &realigned), "componente movido não volta para a âncora")

    var mixed = Layer(layerId: "m")
    mixed.paths = [.rectangle(x0: 0, y0: 0, x1: 10, y1: 10), .rectangle(x0: 20, y0: 0, x1: 30, y1: 10)]
    mixed.components = [Component(ref: "a"), Component(ref: "b"), Component(ref: "c")]
    mixed.shapeOrder = "CPCPC"
    mixed.removeComponents([0, 2])
    check(mixed.components.map(\.ref) == ["b"] && mixed.shapeOrder == "PCP", "apagar componentes mantém a ordem das outras formas")

    let inside = Layer.components(in: (0, 0, 100, 100),
                                  bounds: [(10, 10, 50, 50), (80, 80, 120, 90), nil])
    check(inside == [0], "seleção por retângulo pega só o componente inteiro dentro dele")

    var c = Component(ref: "dieresis", transform: [1, 0, 0, 1, 110, 230])
    var f = c.fields
    f.scaleX = 0.5
    f.angle = 90
    c.fields = f
    check(abs(c.fields.scaleX - 0.5) < 1e-9 && abs(c.fields.angle - 90) < 1e-9 && c.fields.x == 110 && c.fields.y == 230,
          "posição, escala e rotação do inspetor voltam iguais da matriz")
    c.automaticAlignment = false
    check(c.extra["alignment"]?.text == "-1" && !c.automaticAlignment, "desligar o alinhamento grava alignment = -1")
    c.automaticAlignment = true
    check(c.extra["alignment"] == nil, "ligar de novo tira a chave")
    check(font.canUseComponent("dieresis", in: "Adieresis") && !font.canUseComponent("Adieresis", in: "A")
          && !font.canUseComponent("Adieresis", in: "Adieresis") && !font.canUseComponent("nada", in: "A"),
          "trocar o glifo base: recusa glifo inexistente e referência circular")

    let adieresis = font.glyph(named: "Adieresis")!.layers[0]
    let dieresisPaths = font.glyph(named: "dieresis")!.layers.first { $0.layerId == adieresis.layerId }!.paths
    let one = font.decomposingComponents([1], in: adieresis)
    check(one.components.map(\.ref) == ["A"] && one.paths.count == dieresisPaths.count
          && one.paths.first?.nodes.first.map { n in n.x == dieresisPaths[0].nodes[0].x + adieresis.components[1].transform[4] } == true,
          "decompor o trema: vira caminhos na posição do componente, o A continua componente")
    let all = font.decomposingComponents(nil, in: adieresis)
    check(all.components.isEmpty && all.paths.count == font.decomposedPaths(of: adieresis).count,
          "decompor tudo: só caminhos, iguais aos do desenho")
    check(font.componentCandidates(for: "A").contains("dieresis") && !font.componentCandidates(for: "A").contains("Adieresis"),
          "candidatos a componente excluem quem já usa o glifo")
}

/// Anchors added, moved, renamed and removed in the Edit view.
func runAnchorEditingChecks() {
    section("Âncoras no editor")
    var layer = Layer(layerId: "m")
    layer.anchors = [Anchor(name: "top", x: 250, y: 700), Anchor(name: "bottom", x: 250, y: 0)]
    check(layer.freeAnchorName("top") == "top.1" && layer.freeAnchorName("ogonek") == "ogonek",
          "nome livre: repetido ganha .1")
    let i = layer.addAnchor(name: "top", x: 10, y: 20)
    check(i == 2 && layer.anchors[2].name == "top.1", "adicionar com nome já usado não duplica")
    layer.moveAnchors([0, 2], dx: 5, dy: -5)
    check(layer.anchors[0].x == 255 && layer.anchors[0].y == 695 && layer.anchors[1].x == 250 && layer.anchors[2].y == 15,
          "mover só as âncoras selecionadas")
    check(!layer.renameAnchor(at: 2, to: "bottom") && !layer.renameAnchor(at: 2, to: "  ")
          && layer.renameAnchor(at: 2, to: "_top") && layer.anchors[2].name == "_top",
          "renomear recusa nome repetido ou vazio")
    layer.removeAnchors([0, 2])
    check(layer.anchors.map(\.name) == ["bottom"], "apagar as âncoras selecionadas")
}

/// Copy, cut and paste of shapes in the Edit view.
func runShapeClipChecks() {
    section("Copiar e colar contornos")
    var layer = Layer(layerId: "m")
    layer.paths = [.rectangle(x0: 0, y0: 0, x1: 10, y1: 10), .rectangle(x0: 20, y0: 0, x1: 30, y1: 10)]
    layer.components = [Component(ref: "acutecomb", transform: [1, 0, 0, 1, 5, 500])]
    layer.anchors = [Anchor(name: "top", x: 5, y: 700)]
    layer.shapeOrder = "PCP"
    let clip = layer.clip(pathsWithSelection: [1], components: [0], anchors: [0])
    check(clip.paths == [layer.paths[1]] && clip.components.count == 1 && clip.anchors.map(\.name) == ["top"],
          "copiar: caminhos com nó selecionado, componentes e âncoras selecionados")
    check(layer.clip(pathsWithSelection: [], components: [], anchors: []).paths.count == 2, "sem seleção copia a camada toda")
    let back = clip.data().flatMap(LayerClip.from)
    check(back == clip, "o recorte vai e volta pela área de transferência (JSON)")
    var pasted = layer
    let added = pasted.paste(clip)
    check(added.paths == 2..<3 && added.components == 1..<2 && pasted.anchors.map(\.name) == ["top", "top.1"]
          && pasted.shapeOrder == "PCPPC",
          "colar acrescenta as formas no fim, com nome de âncora único e ordem de formas válida")
    var cut = layer
    cut.removePaths([0])
    check(cut.paths == [layer.paths[1]] && cut.shapeOrder == "CP", "recortar tira os caminhos inteiros")
}

/// Local and global guides.
func runGuideChecks() {
    section("Guias")
    guard let font = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans3.glyphs")) else {
        return check(false, "fixture")
    }
    check(font.masters[0].guides.first == Guide(x: -113, y: 574) && font.masters[1].guides.contains { $0.locked },
          "guias globais dos masters lidas (posição, travada)")
    var layer = Layer(layerId: "m")
    let i = layer.addGuide(Guide.through((0, 0), (100, 100)))
    check(i == 0 && layer.guides[0] == Guide(x: 50, y: 50, angle: 45), "guia por dois nós: ponto do meio e ângulo")
    check(abs(layer.guides[0].distance(toX: 100, y: 0) - 100 / 2.squareRoot()) < 1e-9, "distância de um ponto à guia")
    layer.addGuide(Guide(x: 0, y: 300, locked: true))
    layer.moveGuides([0, 1], dx: 10, dy: 0)
    check(layer.guides[0].x == 60 && layer.guides[1].x == 0, "mover guias; travadas ficam")
    var guided = layer
    guided.paths = [OutlinePath(closed: false, nodes: [Node(x: 1, y: 2, type: .line)])]
    guided.applyTransform([0, 1, -1, 0, 20, 10], guides: [0, 1])
    check(guided.guides == [Guide(x: -30, y: 70, angle: 135), layer.guides[1]]
          && guided.paths[0].nodes[0].x == 1 && guided.paths[0].nodes[0].y == 2,
          "girar somente a guia move sua origem e sua direção, preservando o desenho e a guia travada")
    guided.applyTransform([2, 0, 0, 1, 0, 0], guides: [0])
    check(abs(guided.guides[0].angle - 153.434949) < 1e-6 && guided.guides[0].x == -60,
          "escala não uniforme muda a inclinação de uma guia")
    var collapsed = layer
    collapsed.applyTransform([0, 0, 0, 0, 4, 5], guides: [0])
    check(collapsed.guides[0] == Guide(x: 4, y: 5, angle: 45), "escala zero preserva a última direção definida")
    let saved = try? GlyphsFile.parse(data: Data(GlyphsFile.serialize({ var f = font; f.glyphs[0].layers[0] = { var l = f.glyphs[0].layers[0]; l.addGuide(Guide(x: 5, y: 6, angle: 90)); return l }(); return f }()).utf8))
    check(saved?.glyphs[0].layers[0].guides.last == Guide(x: 5, y: 6, angle: 90), "guia local nova sobrevive a salvar")
    layer.removeGuides([0])
    check(layer.guides.count == 1 && layer.guides[0].locked, "apagar a guia selecionada")
    layer.setGuidesLocked([0], locked: false)
    check(!layer.guides[0].locked && layer.extra["guides"]?.array?.first?.dict?["locked"] == nil, "destravar tira a chave locked")
    layer.setGuidesLocked([0], locked: true)
    check(layer.guides[0].locked, "travar de novo")
    var moved = font
    let ai = moved.glyphIndex(named: "A")!
    let li = moved.glyphs[ai].layers.firstIndex { $0.layerId == moved.masters[0].id }!
    let globalsBefore = moved.masters[0].guides.count
    let localGuide = moved.glyphs[ai].layers[li].guides.first!
    moved.makeGuideGlobal(glyph: ai, layer: li, guide: 0)
    check(moved.glyphs[ai].layers[li].guides.isEmpty && moved.masters[0].guides.count == globalsBefore + 1
          && moved.masters[0].guides.last == localGuide, "guia local vira global do master")
    moved.makeGuideLocal(master: 0, guide: globalsBefore, glyph: ai, layer: li)
    check(moved.masters[0].guides.count == globalsBefore && moved.glyphs[ai].layers[li].guides == [localGuide],
          "e volta a ser local")
    moved.removeGlobalGuide(master: 0, guide: 0)
    check(moved.masters[0].guides.count == globalsBefore - 1, "apagar guia global")
    var v2 = Layer(layerId: "m")
    v2.extra["guideLines"] = .array([.dict(["position": .string("{10, 20}"), "angle": .number("90")])])
    v2.moveGuides([0], dx: 5, dy: 0)
    check(v2.guides == [Guide(x: 15, y: 20, angle: 90)] && v2.extra["guideLines"]?.array?.first?.dict?["position"]?.text == "{15, 20}",
          "formato 2: guideLines com position \"{x, y}\"")
}

/// Dragging and nudging nodes: handles follow, smooth nodes stay smooth.
func runNodeMovingChecks() {
    section("Mover nós")
    // Closed path: line node 0, curve 1 (smooth) between handles, back to 0.
    func path() -> OutlinePath {
        OutlinePath(closed: true, nodes: [
            Node(x: 0, y: 0, type: .line),
            Node(x: 100, y: 0, type: .line),
            Node(x: 150, y: 0, type: .offcurve), Node(x: 200, y: 50, type: .offcurve),
            Node(x: 200, y: 100, type: .curve, smooth: true),
            Node(x: 200, y: 150, type: .offcurve), Node(x: 150, y: 200, type: .offcurve),
            Node(x: 100, y: 200, type: .curve),
        ])
    }
    var layer = Layer(layerId: "m")
    layer.paths = [path()]
    layer.moveNodes([(0, 4)], dx: 10, dy: 0)
    let n = layer.paths[0].nodes
    check(n[4].x == 210 && n[3].x == 210 && n[5].x == 210 && n[2].x == 150, "nó on-curve leva as duas alças vizinhas")
    layer.paths = [path()]
    layer.moveNodes([(0, 3)], dx: -20, dy: 0)
    let m = layer.paths[0].nodes
    // Handle 3 now at (180, 50): direction from (200,100) is (-20,-50); other handle keeps length 50.
    let len = hypot(-20.0, -50.0)
    check(abs(m[5].x - (200 + 20 / len * 50)) < 1e-9 && abs(m[5].y - (100 + 50 / len * 50)) < 1e-9 && m[4].x == 200,
          "alça de nó suave gira a do outro lado (mesmo comprimento)")
    layer.paths = [path()]
    layer.paths[0].nodes[1].smooth = true
    layer.moveNodes([(0, 2)], dx: 0, dy: 30)
    check(layer.paths[0].nodes[2].y == 0 && layer.paths[0].nodes[2].x == 150,
          "alça ao lado de reta em nó suave fica na direção da reta")
    layer.paths = [path()]
    layer.moveNodes((0..<8).map { (0, $0) }, dx: 5, dy: 5)
    check(zip(layer.paths[0].nodes, path().nodes).allSatisfy { $0.x == $1.x + 5 && $0.y == $1.y + 5 },
          "caminho inteiro selecionado anda igual, sem mover alça duas vezes")

    var font = FontDocument()
    check(font.gridStep == 1 && font.snappedToGrid(12.4) == 12 && font.snappedToGrid(-0.6) == -1, "grade padrão de 1 unidade")
    font.extra["settings"] = .dict(["gridLength": .number("10"), "gridSubDivision": .number("2")])
    check(font.gridStep == 5 && font.snappedToGrid(12.4) == 10 && font.snappedToGrid(13) == 15, "formato 3: grade 10 dividida em 2")
    font.extra["settings"] = .dict(["gridLength": .number("0")])
    check(font.gridStep == 0 && font.snappedToGrid(12.4) == 12.4, "grade 0: sem arredondar")
    var v2 = FontDocument()
    v2.extra["gridLength"] = .number("4")
    check(v2.gridStep == 4, "formato 2: gridLength na raiz")
    var g3 = FontDocument()
    g3.sourceFormatVersion = 3
    g3.setGrid(length: 20, subdivisions: 4)
    let back3 = try? GlyphsFile.parse(data: Data(GlyphsFile.serialize(g3).utf8))
    check(back3?.gridSettings.length == 20 && back3?.gridSettings.subdivisions == 4 && back3?.gridStep == 5,
          "grade nova em settings sobrevive a salvar")
    g3.setGrid(length: 1, subdivisions: 1)
    check(g3.extra["settings"] == nil, "grade padrão não fica gravada")
    var g2 = FontDocument()
    g2.sourceFormatVersion = 2
    g2.setGrid(length: 10, subdivisions: 1)
    check(g2.extra["gridLength"]?.text == "10" && g2.extra["settings"] == nil, "arquivo do formato 2: chave na raiz")

    var still = Layer(layerId: "m")
    still.paths = [path()]
    still.moveNodes([(0, 4)], dx: 10, dy: 0, handles: false)
    check(still.paths[0].nodes[4].x == 210 && still.paths[0].nodes[3].x == 200 && still.paths[0].nodes[5].x == 200,
          "com ⌥ o nó anda sem as alças")
    var handle = Layer(layerId: "m")
    handle.paths = [path()]
    // Handle 5 at (200,150) belongs to node 4 at (200,100): direction straight up.
    handle.nudgeHandlesKeepingDirection([(0, 5)], dx: 10, dy: 10)
    check(handle.paths[0].nodes[5].x == 200 && handle.paths[0].nodes[5].y == 160 && handle.paths[0].nodes[4].y == 100,
          "⌥ setas na alça: anda só na direção dela")
    var square = OutlinePath.rectangle(x0: 0, y0: 0, x1: 90, y1: 60)
    let hit = square.nearestLineSegment(toX: 45, y: 62)
    check(hit != nil && abs(hit!.distance - 2) < 1e-9, "reta mais próxima de um ponto e a distância até ela")
    let before = square.nodes.count
    check(square.convertLineToCurve(endingAt: hit!.end) && square.nodes.count == before + 2
          && square.nodes[hit!.end + 2].type == .curve && square.nodes[hit!.end].type == .offcurve
          && square.nodes[hit!.end + 1].type == .offcurve,
          "⌥ clique: a reta vira curva com alças a 1/3 e 2/3")
    check(!square.convertLineToCurve(endingAt: hit!.end + 2), "um segmento que já é curva não muda")
}

/// Glifo → Duplicar glifo.
func runDuplicateGlyphChecks() {
    section("Duplicar glifo")
    guard var font = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans3.glyphs")),
          let a = font.glyphIndex(named: "a") else { return check(false, "fixture") }
    let copy = font.duplicateGlyph(at: a)
    check(copy == a + 1 && font.glyphs[copy].name == "a.001" && font.glyphs[copy].unicode == nil
          && font.glyphs[copy].layers == font.glyphs[a].layers && font.glyphs[a].unicode == 0x61,
          "cópia logo depois, \"a.001\", mesmas camadas, sem Unicode")
    check(font.duplicateName(for: "a") == "a.002", "a próxima cópia é .002")
}

/// Inspector transformations on the selection or the whole layer.
func runTransformSelectionChecks() {
    section("Transformar a seleção")
    var layer = Layer(layerId: "m")
    layer.paths = [.rectangle(x0: 0, y0: 0, x1: 100, y1: 50), .rectangle(x0: 200, y0: 0, x1: 300, y1: 50)]
    layer.components = [Component(ref: "acutecomb", transform: [1, 0, 0, 1, 10, 500])]
    layer.anchors = [Anchor(name: "top", x: 50, y: 700)]
    let area = layer.paths[0].signedArea
    var flipped = layer
    flipped.applyTransform([-1, 0, 0, 1, 300, 0])
    check(flipped.paths[0].signedArea == area && flipped.paths[1].nodes.map(\.x).min() == 0
          && flipped.components[0].transform == [-1, 0, 0, 1, 290, 500] && flipped.anchors[0].x == 250,
          "espelhar a camada inteira mantém a direção dos contornos e leva componentes e âncoras")
    var part = layer
    part.applyTransform([1, 0, 0, 1, 0, 30], nodes: (0..<4).map { (1, $0) }, components: [], anchors: [])
    check(part.paths[1].nodes.allSatisfy { $0.y >= 30 } && part.paths[0] == layer.paths[0]
          && part.components == layer.components && part.anchors == layer.anchors,
          "com seleção só o que está selecionado se transforma")
    var mark = layer
    mark.applyTransform([2, 0, 0, 2, 0, 0], nodes: [], components: [0], anchors: [])
    check(mark.components[0].transform == [2, 0, 0, 2, 20, 1000] && mark.components[0].extra["alignment"]?.text == "-1"
          && mark.paths == layer.paths,
          "componente selecionado: a transformação se soma à dele e sai do alinhamento automático")

    let box = SelectionBox.around(points: [(10, 20), (110, 70)], boxes: [SelectionBox(minX: 0, minY: 30, maxX: 50, maxY: 100)])
    check(box == SelectionBox(minX: 0, minY: 20, maxX: 110, maxY: 100) && SelectionBox.around(points: []) == nil,
          "caixa da seleção junta pontos e caixas de componentes")
    let m = box!.transform(to: SelectionBox(minX: 10, minY: 20, maxX: 230, maxY: 100))
    check(m == [2, 0, 0, 1, 10, 0], "digitar X e L: escala a partir do canto e move")
    let point = SelectionBox(minX: 5, minY: 5, maxX: 5, maxY: 5)
    check(point.transform(to: SelectionBox(minX: 8, minY: 1, maxX: 8, maxY: 1)) == [1, 0, 0, 1, 3, -4], "um ponto só se move")
}

/// Caminho → Tornar primeiro nó.
func runMakeNodeFirstChecks() {
    section("Primeiro nó")
    var layer = Layer(layerId: "m")
    layer.paths = [.rectangle(x0: 0, y0: 0, x1: 100, y1: 50)]
    check(layer.paths[0].startNodeIndex == 3, "num caminho fechado o nó inicial é o último da lista")
    let target = layer.paths[0].nodes[1]
    layer.addStemHint(horizontal: true, from: (0, 1), to: (0, 2))
    check(layer.makeNodeFirst(path: 0, node: 1) && layer.paths[0].nodes.last == target
          && layer.paths[0].nodes.count == 4, "o nó escolhido vira o inicial, mesma sequência")
    let stem = layer.postScriptHints.first?.hint
    check(stem.map { $0.origin == (0, 3) && $0.target! == (0, 0) } == true, "hastes do caminho acompanham a rotação")
    var open = Layer(layerId: "m")
    open.paths = [OutlinePath(closed: false, nodes: [Node(x: 0, y: 0, type: .line), Node(x: 10, y: 0, type: .line)])]
    check(!open.makeNodeFirst(path: 0, node: 1) && open.paths[0].startNodeIndex == 0, "caminho aberto não muda")
}

/// Transformations → align buttons.
func runAlignChecks() {
    section("Alinhar a seleção")
    var layer = Layer(layerId: "m")
    layer.paths = [OutlinePath(closed: false, nodes: [
        Node(x: 0, y: 0, type: .line), Node(x: 50, y: 100, type: .line),
        Node(x: 60, y: 100, type: .offcurve), Node(x: 80, y: 90, type: .offcurve), Node(x: 90, y: 40, type: .curve),
    ])]
    layer.anchors = [Anchor(name: "top", x: 30, y: 200)]
    var left = layer
    left.align(.left, nodes: [(0, 1), (0, 4)], components: [], anchors: [0], componentBounds: [:])
    check(left.paths[0].nodes[1].x == 30 && left.paths[0].nodes[4].x == 30 && left.paths[0].nodes[3].x == 20
          && left.anchors[0].x == 30 && left.paths[0].nodes[0].x == 0,
          "à esquerda: nós (com as alças) e âncora no x mínimo; o resto fica")
    var top = layer
    top.components = [Component(ref: "x", transform: [1, 0, 0, 1, 0, 0])]
    top.align(.top, nodes: [(0, 4)], components: [0], anchors: [],
              componentBounds: [0: SelectionBox(minX: 0, minY: 0, maxX: 10, maxY: 150)])
    check(top.paths[0].nodes[4].y == 150 && top.components[0].transform[5] == 0, "ao topo: componente pela sua caixa")
    var middle = layer
    middle.align(.centerY, nodes: [(0, 0), (0, 1)], components: [], anchors: [], componentBounds: [:])
    check(middle.paths[0].nodes[0].y == 50 && middle.paths[0].nodes[1].y == 50, "centro vertical")
    var automatic = layer
    check(automatic.alignSelectedPoints(nodes: [(0, 1), (0, 4)], anchors: [])
          && automatic.paths[0].nodes[1].x == 70 && automatic.paths[0].nodes[4].x == 70
          && automatic.paths[0].nodes[3].x == 60 && automatic.paths[0].nodes[1].y == 100,
          "atalho usa o menor eixo e desloca as alças de nós selecionados")
    let box = SelectionBox(minX: -30, minY: -40, maxX: 90, maxY: 200)
    let expected = [(-30.0, 200.0), (30, 200), (90, 200), (-30, 80), (30, 80), (90, 80),
                    (-30, -40), (30, -40), (90, -40)]
    check(SelectionBox.Origin.allCases.map { box.point(at: $0) }.elementsEqual(expected, by: ==),
          "os nove pivôs usam coordenadas da fonte, incluindo extremos negativos")
    let pivot = CGPoint(x: 50, y: 30), start = CGPoint(x: 70, y: 30)
    let turn = CanvasTransform.rotate.matrix(pivot: pivot, start: start, end: CGPoint(x: 52, y: 50), constrained: true)
    let expectedTurn: [Double] = [0, 1, -1, 0, 80, -20]
    check(turn?.count == 6 && zip(turn ?? [], expectedTurn).allSatisfy { abs($0 - $1) < 1e-9 },
          "arrastar com Shift gira 90 graus em torno do pivô livre")
    let scaled = CanvasTransform.scale.matrix(pivot: pivot, start: start, end: CGPoint(x: 90, y: 30), constrained: true)
    check(scaled == [2, 0, 0, 2, -50, -30], "escala proporcional mantém o pivô e dobra os dois eixos")
    check(CanvasTransform.scale.matrix(pivot: pivot, start: pivot, end: start, constrained: false) == nil,
          "arrasto iniciado no pivô não gera uma transformação indefinida")
    var freeAligned = layer
    check(freeAligned.alignSelectedPoints(nodes: [(0, 1), (0, 4)], anchors: [], freeOrigin: CGPoint(x: -10, y: 5))
          && freeAligned.paths[0].nodes[1].x == -10 && freeAligned.paths[0].nodes[4].x == -10,
          "alinhamento usa a coordenada do pivô livre no eixo menor")
    var right = layer
    check(right.alignSelectedPoints(nodes: [(0, 1), (0, 4)], anchors: [], origin: .bottomRight)
          && right.paths[0].nodes[1].x == 90 && right.paths[0].nodes[4].x == 90,
          "pivô direito fixa o x máximo ao alinhar verticalmente")
    var bottom = layer
    check(bottom.alignSelectedPoints(nodes: [(0, 0), (0, 4)], anchors: [], origin: .bottomLeft)
          && bottom.paths[0].nodes[0].y == 0 && bottom.paths[0].nodes[4].y == 0,
          "pivô inferior fixa o y mínimo ao alinhar horizontalmente")
    var handles = layer
    check(handles.alignSelectedPoints(nodes: [(0, 1), (0, 2), (0, 4)], anchors: [])
          && handles.paths[0].nodes[2].x == 70,
          "uma alça selecionada também chega ao eixo comum")
    var italic = layer
    check(italic.alignSelectedPoints(nodes: [(0, 0), (0, 1)], anchors: [0], italicAngle: -45)
          && abs(italic.anchors[0].x - 175) < 1e-9 && italic.anchors[0].y == 200
          && italic.paths == layer.paths,
          "âncora centralizada entre dois nós considera a inclinação do master")
    var font = SampleFont.make()
    let master = font.masters[0].id
    var base = Layer(layerId: master, width: 500)
    base.anchors = [Anchor(name: "origin", x: 30, y: 60)]
    font.glyphs = [Glyph(name: "part", layers: [base])]
    var mixed = Layer(layerId: master)
    mixed.paths = [OutlinePath(closed: false, nodes: [Node(x: 340, y: 500, type: .line)])]
    mixed.components = [Component(ref: "part", transform: [1, 0, 0, 1, 540, 120])]
    let contour = mixed.paths
    check(font.alignComponent(0, toNode: 0, inPath: 0, layer: &mixed)
          && mixed.components[0].transform == [1, 0, 0, 1, 310, 440] && mixed.paths == contour,
          "origem do componente chega ao nó fixo, como no Glyphs 3")
    mixed.components[0].transform = [0, 2, -3, 0, 15, 35]
    check(font.alignComponent(0, toNode: 0, inPath: 0, layer: &mixed)
          && mixed.components[0].transform == [0, 2, -3, 0, 520, 440],
          "a origem local acompanha rotação e escala")
    font.glyphs[0].layers[0].anchors = []
    font.setItalicAngle(12, master: 0)
    check(font.alignComponent(0, toNode: 0, inPath: 0, layer: &mixed)
          && mixed.components[0].transform == [0, 2, -3, 0, 340, 500],
          "sem âncora, o ponto zero coincide com o nó mesmo no master itálico")
    mixed.components[0].extra["locked"] = .number("1")
    let locked = mixed
    check(!font.alignComponent(0, toNode: 0, inPath: 0, layer: &mixed) && mixed == locked,
          "bloqueio protege o componente contra realinhamento")
    var spread = Layer(layerId: "m")
    spread.paths = [OutlinePath(closed: false, nodes: [0, 10, 70, 100].map { Node(x: Double($0), y: 0, type: .line) })]
    spread.distribute(horizontal: true, nodes: (0..<4).map { (0, $0) }, components: [], anchors: [], componentBounds: [:])
    check(spread.paths[0].nodes.map(\.x) == [0, 100.0 / 3, 200.0 / 3, 100], "distribuir: espaços iguais entre o primeiro e o último")
    let target = layer.snapped(x: 87, y: 497, moving: ["0,1"], metricsY: [0, 500], tolerance: 4)
    check(target.x == 90 && target.y == 500, "arrasto encaixa no x de outro nó e na altura-x")
    let free = layer.snapped(x: 52, y: 497, moving: ["0,1"], metricsY: [0, 500], tolerance: 1)
    check(free.x == 52 && free.y == 497, "longe dos alvos, fica onde está")
    let own = layer.snapped(x: 1, y: 1, moving: ["0,0"], metricsY: [], tolerance: 4)
    check(own.x == 1, "o próprio nó arrastado não é alvo")
    let guided = layer.snapped(x: 203, y: 297, moving: [], metricsY: [], tolerance: 4,
                               guides: [Guide(x: 0, y: 300), Guide(x: 205, y: 0, angle: 90), Guide(x: 0, y: 0, angle: 30)])
    check(guided.x == 205 && guided.y == 300, "encaixa em guias horizontais e verticais")
    var traced = layer
    traced.background = LayerBackground(paths: [OutlinePath.rectangle(x0: 333, y0: 444, x1: 400, y1: 480)])
    let toBackground = traced.snapped(x: 335, y: 441, moving: [], metricsY: [], tolerance: 4)
    check(toBackground.x == 333 && toBackground.y == 444, "encaixa nos nós do fundo")
    check(traced.alignSelectedPoints(nodes: [(0, 1)], anchors: [])
          && traced.paths[0].nodes[1].x == 333 && traced.paths[0].nodes[1].y == 444
          && traced.paths[0].nodes[2].x == 343 && traced.paths[0].nodes[2].y == 444,
          "nó isolado e sua alça se movem até o nó mais próximo do fundo")
    let anchored = layer.snapped(x: 31, y: 198, moving: [], metricsY: [], tolerance: 4)
    check(anchored.x == 30 && anchored.y == 200, "encaixa em âncoras")
}

/// Pen tool: click for corners, drag for smooth curves.
func runPenChecks() {
    section("Caneta")
    var path = OutlinePath(closed: false, nodes: [Node(x: 0, y: 0, type: .line)])
    path.penAppend(x: 300, y: 0, outgoing: nil)
    path.penPullHandles(toX: 300, y: 120)        // drag up from the second node
    check(path.nodes.count == 4 && path.nodes[1].type == .offcurve && path.nodes[1].x == 100
          && path.nodes[2].x == 300 && path.nodes[2].y == -120 && path.nodes[3].type == .curve && path.nodes[3].smooth,
          "arrastar: o nó vira curva suave, alça de entrada espelhada")
    path.penPullHandles(toX: 300, y: 150)
    check(path.nodes.count == 4 && path.nodes[2].y == -150, "continuar arrastando só ajusta a alça")
    path.penAppend(x: 600, y: 0, outgoing: (300, 150))
    check(path.nodes.count == 7 && path.nodes[4].y == 150 && path.nodes[5].x == 600 && path.nodes[6].type == .curve,
          "clique depois de arrastar: segmento curvo a partir da alça puxada")
    path.penClose(outgoing: nil)
    check(path.closed && path.nodes.last?.x == 0 && path.nodes.last?.type == .line, "fechar: o primeiro nó desenhado fica como inicial")
    var curvy = OutlinePath(closed: false, nodes: [Node(x: 0, y: 0, type: .line), Node(x: 100, y: 0, type: .line)])
    curvy.penClose(outgoing: (100, 80))
    check(curvy.closed && curvy.nodes.count == 4 && curvy.nodes.last?.type == .curve && curvy.nodes[2].x == 0,
          "fechar depois de arrastar: segmento de fechamento curvo")
}

/// Deleting nodes keeps the outline valid.
func runDeleteNodeChecks() {
    section("Apagar nós")
    func valid(_ p: OutlinePath) -> Bool {
        // No run of more than two handles, and every curve node has two handles before it.
        let n = p.nodes.count
        for i in p.nodes.indices where p.nodes[i].type == .curve {
            let a = p.nodes[(i - 1 + n) % n], b = p.nodes[(i - 2 + n) % n]
            if a.type != .offcurve || b.type != .offcurve { return false }
            if p.nodes[(i - 3 + n) % n].type == .offcurve { return false }
        }
        return true
    }
    let circle = OutlinePath.ellipse(x0: 0, y0: 0, x1: 100, y1: 100)
    let onCurve = circle.nodes.indices.first { circle.nodes[$0].type.isOnCurve }!
    let fewer = circle.deletingNodes([onCurve])
    check(fewer.nodes.filter { $0.type.isOnCurve }.count == 3 && fewer.nodes.count == 9 && valid(fewer),
          "apagar nó entre curvas: sai com as suas alças, o caminho continua válido")
    let handle = circle.nodes.indices.first { circle.nodes[$0].type == .offcurve }!
    let straight = circle.deletingNodes([handle])
    check(straight.nodes.count == 10 && straight.nodes.filter { $0.type == .line }.count == 1 && valid(straight),
          "apagar uma alça: o segmento vira reta")
    // Line → node → curve: deleting the node leaves one handle, turned into two.
    let mixed = OutlinePath(closed: true, nodes: [
        Node(x: 0, y: 0, type: .line), Node(x: 100, y: 0, type: .line),
        Node(x: 150, y: 0, type: .offcurve), Node(x: 200, y: 50, type: .offcurve), Node(x: 200, y: 100, type: .curve),
        Node(x: 0, y: 100, type: .line),
    ])
    let joined = mixed.deletingNodes([1])
    check(valid(joined) && joined.nodes.count == 5 && joined.nodes[3].type == .curve
          && abs(joined.nodes[1].x - 400.0 / 3) < 1e-9,
          "uma alça só sobrando vira a curva equivalente com duas alças")

    var corner = OutlinePath(closed: false, nodes: [
        Node(x: 0, y: 0, type: .line), Node(x: 0, y: 50, type: .offcurve), Node(x: 50, y: 100, type: .offcurve),
        Node(x: 100, y: 100, type: .curve), Node(x: 100, y: 160, type: .offcurve), Node(x: 150, y: 200, type: .offcurve),
        Node(x: 200, y: 200, type: .curve),
    ])
    corner.makeSmooth(at: 3)
    let h0 = corner.nodes[2], h1 = corner.nodes[4], c = corner.nodes[3]
    let cross = (h0.x - c.x) * (h1.y - c.y) - (h0.y - c.y) * (h1.x - c.x)
    check(c.smooth && abs(cross) < 1e-9 && abs(hypot(h0.x - c.x, h0.y - c.y) - 50) < 1e-9
          && abs(hypot(h1.x - c.x, h1.y - c.y) - 60) < 1e-9,
          "tornar suave: as duas alças ficam em linha, com os mesmos comprimentos")
    var lineSide = OutlinePath(closed: false, nodes: [
        Node(x: 0, y: 0, type: .line), Node(x: 100, y: 0, type: .line),
        Node(x: 130, y: 40, type: .offcurve), Node(x: 200, y: 80, type: .offcurve), Node(x: 200, y: 100, type: .curve),
    ])
    lineSide.makeSmooth(at: 1)
    check(lineSide.nodes[2].y == 0 && lineSide.nodes[2].x == 150, "ao lado de uma reta, a alça segue a reta")

    // A handle moved independently at a curve extremum. The other arm
    // preserves the axis, whichever way the contour runs.
    var join = corner
    join.nodes[2] = Node(x: 220, y: 190, type: .offcurve)
    join.nodes[4] = Node(x: 100, y: -110, type: .offcurve)
    join.makeSmooth(at: 3)
    check(join.nodes[2] == Node(x: 100, y: 250, type: .offcurve) && join.nodes[4].y == -110,
          "suavizar recupera o extremo vertical com alças de 150 e 210")
    join.nodes[2] = Node(x: 55, y: 100, type: .offcurve)
    join.nodes[4] = Node(x: 140, y: 130, type: .offcurve)
    join.makeSmooth(at: 3)
    check(join.nodes[2].x == 55 && join.nodes[4] == Node(x: 150, y: 100, type: .offcurve),
          "suavizar preserva a tangente horizontal de entrada")
    join.nodes[2] = Node(x: 70, y: 60, type: .offcurve)
    join.nodes[4] = Node(x: 40, y: 20, type: .offcurve)
    join.makeSmooth(at: 3)
    check(join.nodes[2].x == 70 && join.nodes[4] == Node(x: 160, y: 180, type: .offcurve),
          "alças na mesma direção passam a apontar para lados opostos")
    var seam = OutlinePath(closed: true, nodes: [
        Node(x: 140, y: 130, type: .offcurve), Node(x: 180, y: 200, type: .offcurve),
        Node(x: 200, y: 200, type: .curve), Node(x: 220, y: 200, type: .offcurve),
        Node(x: 100, y: 60, type: .offcurve), Node(x: 100, y: 100, type: .curve)
    ])
    seam.makeSmooth(at: 5)
    check(seam.nodes[5].smooth && seam.nodes[0] == Node(x: 100, y: 150, type: .offcurve)
          && seam.nodes[4].y == 60, "as alças se alinham também no fechamento do caminho")
}
