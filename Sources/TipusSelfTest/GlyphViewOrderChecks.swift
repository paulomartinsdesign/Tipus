import Foundation
import TipusCore

func runGlyphViewOrderChecks() {
    section("Ordem de visualização dos glifos")
    var font = FontDocument()
    let names = ["a.alt", "b", "a", ".notdef", "b.ss01", "a.loclDEU.ss02", "z.alt"]
    font.glyphs = names.map { Glyph(name: $0) }
    let indices = Array(font.glyphs.indices)

    check(font.glyphIndicesWithAdjacentAlternates(indices) == indices,
          "sem ajuste, a ordem de entrada é preservada")
    font.extra["settings"] = .dict(["gridLength": .number("4")])
    font.setKeepsAlternatesTogether(true)
    check(font.glyphIndicesWithAdjacentAlternates(indices) == [1, 4, 2, 0, 5, 3, 6],
          "variantes seguem a base e mantêm a própria ordem, inclusive com dois sufixos")
    check(font.glyphIndicesWithAdjacentAlternates([0, 1, 3, 4, 5]) == [0, 1, 4, 3, 5],
          "a filtragem nunca reintroduz uma base oculta")
    check(font.glyphs[3].alternateBaseName == nil, ".notdef não é um alternativo")

    let roundTrip = try? GlyphsFile.parse(data: Data(GlyphsFile.serialize(font).utf8))
    check(roundTrip?.keepsAlternatesTogether == true && roundTrip?.glyphs.map(\.name) == names,
          "o ajuste sobrevive ao salvamento v3 e a ordem real da fonte é preservada")
    font.setKeepsAlternatesTogether(false)
    check(!font.keepsAlternatesTogether && font.extra["settings"]?.dict == ["gridLength": .number("4")],
          "desativar remove só a preferência de agrupamento")

    var legacy = FontDocument()
    legacy.sourceFormatVersion = 2
    legacy.setKeepsAlternatesTogether(true)
    let converted = try? GlyphsFile.parse(data: Data(GlyphsFile.serialize(legacy).utf8))
    check(converted?.sourceFormatVersion == 3 && converted?.keepsAlternatesTogether == true,
          "a conversão de v2 para v3 leva o ajuste para settings")
}
