import Foundation
import TipusCore

/// Layer backgrounds (Handbook, Background; file format v3 `background`).
func runBackgroundChecks() {
    section("Fundo da camada")
    guard let font = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans3.glyphs")),
          let a = font.glyph(named: "A"), let layer = a.layers.first else {
        return check(false, "fixture")
    }
    check(layer.background?.paths.first?.nodes.count == 8 && layer.extra["background"] == nil,
          "fundo do A lido como contornos (8 nós), fora dos extras")
    let reread = try? GlyphsFile.parse(data: Data(GlyphsFile.serialize(font).utf8))
    check(reread?.glyph(named: "A")?.layers.first?.background == layer.background, "fundo sobrevive a salvar")

    var edited = layer
    edited.selectionToBackground()
    check(edited.background?.paths == layer.paths && edited.paths == layer.paths,
          "Seleção para o fundo sem seleção: o fundo vira cópia da frente")
    var one = layer
    one.selectionToBackground(paths: [0])
    var added = layer
    added.selectionToBackground(paths: [0], add: true)
    check(one.background?.paths == [layer.paths[0]]
          && added.background?.paths == (layer.background?.paths ?? []) + [layer.paths[0]],
          "só os caminhos selecionados; com ⌥ somam ao fundo existente")
    var swapped = layer
    swapped.swapWithBackground()
    check(swapped.paths == layer.background?.paths && swapped.background?.paths == layer.paths
          && swapped.background?.anchors == layer.anchors && swapped.anchors == (layer.background?.anchors ?? []),
          "trocar com o fundo: frente e fundo mudam de lugar")
    var cleared = layer
    cleared.clearBackground()
    check(cleared.background?.isEmpty == true && cleared.paths == layer.paths, "limpar o fundo esvazia só o fundo")
    var back = layer.backgroundLayer
    back.paths[0].nodes[0].x += 10
    var stored = layer
    stored.setBackground(from: back)
    check(stored.background?.paths[0].nodes[0].x == (layer.background?.paths[0].nodes[0].x ?? 0) + 10
          && stored.paths == layer.paths,
          "editar o fundo como camada e guardar de volta")
}

/// Marks drawn on a layer that does not interpolate with the others (P2).
func runCompatibilityMarkChecks() {
    section("Marcas de incompatibilidade")
    var font = FontDocument()
    font.masters = [FontMaster(id: "a", name: "Light"), FontMaster(id: "b", name: "Bold")]
    var glyph = Glyph(name: "o", layers: [Layer(layerId: "a"), Layer(layerId: "b")])
    glyph.layers[0].paths = [.rectangle(x0: 0, y0: 0, x1: 100, y1: 100)]
    glyph.layers[1].paths = [.rectangle(x0: 0, y0: 0, x1: 120, y1: 100), .rectangle(x0: 10, y0: 10, x1: 20, y1: 20)]
    glyph.layers[1].paths[0].nodes[2].type = .curve
    font.glyphs = [glyph]
    let bold = font.compatibilityMarks(of: glyph, layerID: "b")
    let light = font.compatibilityMarks(of: glyph, layerID: "a")
    check(bold.paths == [1] && bold.nodes == [NodeIndex(path: 0, node: 2)],
          "camada diferente: caminho a mais inteiro, nó de outro tipo")
    check(light.nodes == [NodeIndex(path: 0, node: 2)] && light.paths.isEmpty,
          "na camada de referência, compara com a primeira que difere")
    var same = font
    same.glyphs[0].layers[1].paths = [.rectangle(x0: 0, y0: 0, x1: 120, y1: 100)]
    check(same.compatibilityMarks(of: same.glyphs[0], layerID: "b").paths.isEmpty
          && same.compatibilityMarks(of: same.glyphs[0], layerID: "a").nodes.isEmpty,
          "camadas compatíveis: nada marcado")
}

/// DesignSpace axes left out as glyphsLib does (P2): compared with glyphsLib
/// on copies of GlyphsUnitTestSans3 with an extra axis.
func runDesignspaceAxisChecks() {
    section("Eixos do DesignSpace")
    guard let base = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans3.glyphs")) else {
        return check(false, "fixture")
    }
    func adding(_ axis: Axis, value: Double) -> FontDocument {
        var font = base
        font.axes.append(axis)
        for i in font.masters.indices { font.masters[i].axesValues.append(value) }
        for i in font.instances.indices { font.instances[i].axesValues.append(value) }
        return font
    }
    let width = adding(Axis(name: "Width", tag: "wdth"), value: 100)
    let extra = adding(Axis(name: "Extra", tag: "XTRA"), value: 0)
    check(width.designspaceIncludesAxis(0) && !width.designspaceIncludesAxis(1),
          "Weight + Width padrão: Width parado em 100 sai")
    check(extra.designspaceIncludesAxis(1), "eixo que não é o par padrão fica mesmo parado")
    var mapped = width
    mapped.setAxisMappings(["wght": [(user: 300, design: 17), (user: 400, design: 100), (user: 700, design: 220)]])
    check(mapped.designspaceIncludesAxis(0) && !mapped.designspaceIncludesAxis(1),
          "com Axis Mappings, eixo sem mapeamento sai")
}
