import Foundation
import TipusCore

/// Renaming, merging, removing and assigning kerning groups.
func runKerningGroupChecks() {
    section("Grupos de kerning em lote")
    func expect(_ name: String, _ ok: Bool) { check(ok, name) }
    guard let font = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans3.glyphs")),
          let master = font.masters.first?.id else {
        expect("fixture", false); return
    }
    let pairs = font.kerning[master]?["@MMK_L_A"] ?? [:]

    var renamed = font
    renamed.renameKerningGroup("A", to: "Alpha", side: .right)
    expect("renomear grupo direito: glifos e chaves de kerning mudam juntos",
           renamed.kerningGroups(side: .right)["Alpha"] == font.kerningGroups(side: .right)["A"]
           && renamed.kerning[master]?["@MMK_L_Alpha"] == pairs && renamed.kerning[master]?["@MMK_L_A"] == nil
           && renamed.glyph(named: "A")?.leftKerningGroup == "A")

    var left = font
    let firstValue = font.kerning[master]?["@MMK_L_A"]?["@MMK_R_O"]
    left.renameKerningGroup("O", to: "Round", side: .left)
    expect("renomear grupo esquerdo: chaves @MMK_R_ dentro de cada par",
           left.kerning[master]?["@MMK_L_A"]?["@MMK_R_Round"] == firstValue
           && left.kerning[master]?["@MMK_L_A"]?["@MMK_R_O"] == nil
           && left.kerningGroups(side: .left)["Round"] == font.kerningGroups(side: .left)["O"])

    var merged = font
    merged.renameKerningGroup("J", to: "T", side: .left)
    expect("mesclar: o valor que o destino já tinha fica",
           merged.kerning[master]?["@MMK_L_A"]?["@MMK_R_T"] == -100 && merged.kerning[master]?["@MMK_L_A"]?["@MMK_R_J"] == nil)

    var removed = font
    removed.renameKerningGroup("A", to: nil, side: .right)
    expect("remover grupo: some dos glifos e os pares saem",
           removed.kerningGroups(side: .right)["A"] == nil && removed.kerning[master]?["@MMK_L_A"] == nil)

    var assigned = font
    let changed = assigned.assignKerningGroup("H", side: .left, toGlyphsMatching: "n h* m")
    expect("atribuir por nome e curinga",
           changed.contains("n") && changed.contains("h") && !changed.contains("a")
           && assigned.glyph(named: "n")?.leftKerningGroup == "H" && assigned.glyph(named: "n")?.rightKerningGroup == "n")
}

/// Renaming a glyph and reading Unicode lists (Glifo → Informações do glifo…).
func runGlyphInfoChecks() {
    section("Informações do glifo")
    guard let font = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans3.glyphs")),
          let corners = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("Corners/CornerTest.glyphs")),
          let master = font.masters.first?.id else { return }
    var renamed = font
    try? renamed.renameGlyph(at: renamed.glyphIndex(named: "A")!, to: "Alpha")
    let composite = renamed.glyph(named: "Adieresis")?.layers.first?.components.map(\.ref) ?? []
    var c = corners
    try? c.renameGlyph(at: c.glyphIndex(named: "_corner.serif")!, to: "_corner.slab")
    var clash = font
    let refused = (try? clash.renameGlyph(at: clash.glyphIndex(named: "A")!, to: "a")) == nil
    check(composite.contains("Alpha") && !composite.contains("A") && renamed.glyph(named: "A") == nil
          && renamed.kerning[master]?["Alpha"] == font.kerning[master]?["A"]
          && c.glyph(named: "H")?.layers.first?.cornerComponents.allSatisfy { $0.name == "_corner.slab" } == true
          && refused,
          "renomear glifo: componentes, kerning e corners seguem; nome repetido é recusado")
    check(FontDocument.parseUnicodes("0041 U+00C0, uni0061 41") == [0x41, 0xC0, 0x61] && FontDocument.parseUnicodes("xyz") == nil
          && FontDocument.parseUnicodes("") == [],
          "Unicodes: hexa com ou sem U+/uni, repetidos somem, inválido recusado")
}
