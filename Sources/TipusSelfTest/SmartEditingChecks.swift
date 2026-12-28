import Foundation
import TipusCore

/// Editing smart glyph axes, layer poles and component values (P4).
func runSmartEditingChecks() {
    section("Smart components editáveis (P4)")
    func expect(_ name: String, _ ok: Bool) { check(ok, name) }
    guard var font = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans3.glyphs")),
          let smart = font.glyphs.firstIndex(where: { !$0.smartAxes.isEmpty }) else {
        return expect("fixture com smart glyph", false)
    }
    let name = font.glyphs[smart].name
    let axes = font.glyphs[smart].smartAxes
    guard let (g, l, c) = font.glyphs.indices.lazy.flatMap({ g in
        font.glyphs[g].layers.indices.flatMap { l in
            font.glyphs[g].layers[l].components.indices.compactMap { c in
                font.glyphs[g].layers[l].components[c].ref == name && font.glyphs[g].layers[l].isMasterLayer ? (g, l, c) : nil }
        }
    }).first else { return expect("componente do smart glyph", false) }
    expect("layer acha seus smart components", font.smartComponentIndices(in: font.glyphs[g].layers[l]).contains(c))

    let axis = axes[0]
    func paths() -> [OutlinePath] { font.decomposingSmartComponents(in: font.glyphs[g].layers[l]).paths }
    font.glyphs[g].layers[l].components[c].setPieceValue(axis.bottom, for: axis.name)
    let atBottom = paths()
    font.glyphs[g].layers[l].components[c].setPieceValue(axis.top, for: axis.name)
    let atTop = paths()
    expect("mudar o valor do eixo muda o contorno", atBottom != atTop)
    expect("valor gravado no componente", font.glyphs[g].layers[l].components[c].pieceValues[axis.name] == axis.top)

    // Axes renamed and ranges changed, poles moved; all survive save and reopen.
    var renamed = axes
    renamed[0].name = "Largura"
    renamed[0].top = axis.top * 2
    font.glyphs[smart].setSmartAxes(renamed)
    let poleLayer = font.glyphs[smart].layers.firstIndex { !$0.partSelection.isEmpty } ?? 0
    font.glyphs[smart].layers[poleLayer].setPartSelection(["Largura": 2])
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("smart-\(UUID().uuidString).glyphs")
    defer { try? FileManager.default.removeItem(at: url) }
    let reopened = (try? GlyphsFile.write(font, to: url)).flatMap { try? GlyphsFile.parse(url: url) }
    expect("eixos editados sobrevivem a salvar", reopened?.glyphs[smart].smartAxes == renamed)
    expect("polo da layer sobrevive a salvar", reopened?.glyphs[smart].layers[poleLayer].partSelection == ["Largura": 2])
    expect("valor do componente sobrevive a salvar",
           reopened?.glyphs[g].layers[l].components[c].pieceValues[axis.name] == axis.top)

    var plain = font.glyphs[smart]
    plain.setSmartAxes([])
    var component = font.glyphs[g].layers[l].components[c]
    for key in component.pieceValues.keys { component.setPieceValue(nil, for: key) }
    expect("sem eixos o glifo deixa de ser smart, sem valores o componente fica sem piece",
           plain.smartAxes.isEmpty && plain.extra["partsSettings"] == nil && component.extra["piece"] == nil)
}
