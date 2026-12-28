import Foundation
import TipusCore

func runRTLEditLineChecks() {
    section("Linha de edição RTL e kerning")
    var font = SampleFont.make()
    guard let master = font.primaryMaster, let alef = font.glyphIndex(named: "A"),
          let bet = font.glyphIndex(named: "V") else { return check(false, "bases da linha RTL") }
    font.glyphs[alef].leftKerningGroup = "RightBase"
    font.glyphs[bet].rightKerningGroup = "LeftBase"
    let id = master.id
    font.setKerning(master: id, left: "V", right: "A", value: -23)
    // Glyphs 3 writes the rightmost glyph (Alef) first, including groups
    // such as @MMK_R_AlefLeft → @MMK_L_BetRight in the source file.
    font.extra["kerningRTL"] = .dict([id: .dict([
        "@MMK_R_RightBase": .dict(["@MMK_L_LeftBase": .number("-91")])
    ])])
    let group = font.kerning(master: id, left: "V", right: "A", direction: .rightToLeft)
    check(group == KerningPair(left: "@MMK_L_LeftBase", right: "@MMK_R_RightBase", value: -91)
          && group?.isLeftGroup == true && group?.isRightGroup == true,
          "o editor resolve o par de grupos RTL pelos lados físicos")
    font.setKerning(master: id, left: "V", right: "A", value: -57, exception: true, direction: .rightToLeft)
    check(font.extra["kerningRTL"]?.dict?[id]?.dict?["A"]?.dict?["V"]?.text == "-57",
          "a serialização RTL guarda primeiro o glifo à direita, como o Glyphs 3")
    font.removeKerning(master: id, left: "V", right: "A", direction: .rightToLeft)

    let line = font.editLine(names: ["A", "V", "\n", "V", FontDocument.placeholderName],
                             masterID: id, placeholder: "A", direction: .rightToLeft)
    if line.count == 5 {
        check(line.map(\.name) == ["A", "V", "\n", "V", "A"]
              && line[0].leadingX(in: .rightToLeft) == 0
              && line[1].maxX == line[0].x + 91 && line[1].kerning == -91
              && line[2].x == line[1].trailingX(in: .rightToLeft)
              && line[3].maxX == 0 && line[3].y == -font.editLineHeight
              && line[4].kerning == 0,
              "os glifos ocupam coordenadas RTL, preservando ordem lógica, quebras e placeholders")
    } else {
        check(false, "a linha RTL tem todas as cinco posições")
    }

    font.setKerningLock(master: id, left: "V", right: "A", leftSide: true, locked: false, direction: .rightToLeft)
    font.adjustKerning(master: id, left: "V", right: "A", by: -9, direction: .rightToLeft)
    check(font.kerning(master: id, left: "V", right: "A", direction: .rightToLeft)
          == KerningPair(left: "V", right: "@MMK_R_RightBase", value: -100)
          && font.kerning(master: id, left: "V", right: "A")?.value == -23,
          "exceção RTL editável e kerning LTR independente")
    font.setKerningLock(master: id, left: "V", right: "A", leftSide: true, locked: true, direction: .rightToLeft)
    check(font.kerning(master: id, left: "V", right: "A", direction: .rightToLeft) == group,
          "fechar o cadeado restaura o kerning do grupo RTL")

    font.setKerning(master: id, left: "V", right: "A", value: -109, exception: true, direction: .rightToLeft)
    try? font.renameGlyph(at: bet, to: "V.alt")
    font.renameKerningGroup("RightBase", to: "Renamed", side: .left)
    check(font.kerning(master: id, left: "V.alt", right: "A", direction: .rightToLeft)?.value == -109,
          "renomear o glifo leva junto a exceção RTL")
    font.removeKerning(master: id, left: "V.alt", right: "A", direction: .rightToLeft)
    let saved = try? GlyphsFile.parse(data: Data(GlyphsFile.serialize(font).utf8))
    check(saved?.kerning(master: id, left: "V.alt", right: "A", direction: .rightToLeft)
          == KerningPair(left: "@MMK_L_LeftBase", right: "@MMK_R_Renamed", value: -91),
          "renomear o grupo e salvar preserva o par RTL restante")

    let rtl = EditLineDirection.rightToLeft
    let ltrBefore = font.kerning
    let rows = font.kerningPairs(master: id, matching: "renamed", direction: rtl)
    if let row = rows.first {
        check(rows.count == 1 && row.left == "@MMK_L_LeftBase" && row.right == "@MMK_R_Renamed"
              && font.kerningPairText(left: row.left, right: row.right, direction: rtl) == "/A/V.alt",
              "a janela filtra pares RTL pelos lados físicos e abre a aba em ordem lógica")
        font.editKerningEntry(master: id, pair: row, value: -64, direction: rtl)
        check(font.kerning(master: id, left: "V.alt", right: "A", direction: rtl)?.value == -64,
              "editar a linha do grupo atualiza diretamente a entrada RTL")
    } else {
        check(false, "a janela encontra o par de grupos RTL")
    }
    font.setKerning(master: id, left: "V.alt", right: "A", value: -64, exception: true, direction: rtl)
    check(font.compressKerning(master: id, direction: rtl) == 1
          && font.kerningPairs(master: id, direction: rtl).count == 1,
          "compactar tira a exceção igual ao grupo RTL")
    font.setKerning(master: id, left: "V.alt", right: "A", value: 0, exception: true, direction: rtl)
    check(font.cleanUpKerning(master: id, direction: rtl) == 1 && font.kerning == ltrBefore,
          "limpar RTL retira a exceção zero sem mudar a tabela LTR")
}
