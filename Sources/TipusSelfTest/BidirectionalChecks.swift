import Foundation
import TipusCore

func runBidirectionalChecks() {
    runAnchorLayoutChecks()
    section("Composição bidirecional da área de edição")
    let master = FontMaster(id: "m", name: "Regular")
    let characters = "ABá 12אבגبت😀\u{05B0}"
    let glyphs = characters.unicodeScalars.map { scalar in
        Glyph(name: "u" + String(scalar.value, radix: 16), unicode: scalar.value,
              layers: [Layer(layerId: "m", width: scalar.value == 0x05B0 ? 0 : 500)])
    }
    var font = FontDocument(masters: [master], glyphs: glyphs)
    func mixed(_ text: String, kern: Bool = true) -> [EditLineItem] {
        font.editLine(names: font.editNames(inText: text), masterID: "m", kerning: kern, automaticDirection: true)
    }
    func visual(_ text: String) -> String {
        let ordered = mixed(text).sorted { $0.visualIndex < $1.visualIndex }
        return font.editText(forNames: ordered.map(\.name))
    }
    let sample = "Aאב12B"
    let line = mixed(sample)
    check(line.map(\.visualIndex) == [0, 4, 3, 1, 2, 5] && line.map(\.x) == [0, 2000, 1500, 500, 1000, 2500],
          "latim, hebraico e dígitos posicionados em ordem visual")
    check(font.editText(forNames: line.map(\.name)) == sample && visual(sample) == "A12באB",
          "a ordem lógica usada na edição continua intacta")
    check(visual("אבA12ג") == "גA12בא" && mixed("אבA12ג").first?.maxX == 0,
          "parágrafo RTL alinha à direita e mantém um trecho latino")
    check(visual("á بت 12") == "á 12 تب" && visual("12אב") == "בא12",
          "espaços, dígitos e primeira letra forte")
    check(visual("A😀אבB") == "A😀באB", "escalar fora do BMP ocupa um glifo e duas unidades UTF-16")
    let multiline = mixed("Aאב\n\nאבA\n")
    check(multiline.map(\.x) == [0, 1000, 500, 1500, 0, -500, -1000, -1500, -1500]
          && multiline.last?.y == -2400, "direção por parágrafo com linhas vazias e quebra final")
    let marks = "Aא\u{05B0}ב"
    check(font.editNames(inText: marks) == font.glyphNames(typing: marks) && mixed(marks).count == 4
          && font.editText(forNames: mixed(marks).map(\.name)) == marks, "sinal vocálico hebraico não desaparece ao reabrir a aba")
    font.glyphs.append(Glyph(name: "u5d0.alt", layers: [Layer(layerId: "m", width: 650)]))
    let alternate = font.editLine(names: ["u41", "u5d0.alt", FontDocument.placeholderName, "u42"],
                                  masterID: "m", placeholder: "u5d1", automaticDirection: true)
    check(alternate.map(\.visualIndex) == [0, 2, 1, 3] && alternate[1].x == 1000 && alternate[1].width == 650,
          "alternativa sem Unicode usa a direção da base e conserva o próprio avanço")
    font.setKerning(master: "m", left: "u5d1", right: "u5d0", value: -70, direction: .rightToLeft)
    font.setKerning(master: "m", left: "u5d0", right: "u5d1", value: 90)
    font.setKerning(master: "m", left: "u31", right: "u32", value: -20)
    font.setKerning(master: "m", left: "u41", right: "u5d0", value: -200)
    let kerned = mixed(sample)
    check(kerned.map(\.kerning) == [0, 0, -70, 0, -20, 0] && kerned.map(\.x) == [0, 1910, 1480, 500, 980, 2410],
          "kerning RTL e LTR no mesmo texto, sem par entre trechos")
    check(kerned.pairDirection(at: 1) == nil && kerned.pairDirection(at: 2) == .rightToLeft
          && kerned.pairDirection(at: 4) == .leftToRight && kerned.pairDirection(at: 5) == nil,
          "pares editáveis somente quando vizinhos também na tela")
    check(mixed(sample, kern: false).map(\.x) == line.map(\.x), "desativar kerning mantém a direção dos trechos")
}

private func runAnchorLayoutChecks() {
    section("Encaixe de marcas no texto")
    var a = Layer(layerId: "R", width: 600)
    a.anchors = [Anchor(name: "top", x: 245, y: 700)]
    var b = a
    b.layerId = "B"
    b.anchors = [Anchor(name: "top", x: 325, y: 720)]
    var mark = Layer(layerId: "R", width: 160)
    mark.anchors = [Anchor(name: "_top", x: 35, y: 20), Anchor(name: "top", x: 45, y: 150)]
    var heavyMark = mark
    heavyMark.layerId = "B"
    var composite = Layer(layerId: "R", width: 680)
    composite.components = [Component(ref: "A", transform: [1, 0, 0, 1, 10, 40])]
    var font = FontDocument(masters: [FontMaster(id: "R", name: "Regular"), FontMaster(id: "B", name: "Bold")],
                            glyphs: [Glyph(name: "A", unicode: 65, layers: [a, b]),
                                     Glyph(name: "A.alt", layers: [composite]),
                                     Glyph(name: "signal", unicode: 0x301, layers: [mark, heavyMark]),
                                     Glyph(name: "uni0301.alt", layers: [mark])])
    let original = font
    let names = ["A.alt", "signal", "uni0301.alt"]
    let text = font.editText(forNames: names)
    check(font.editNames(inText: text) == names, "a marca combinante depois de /nome preserva o separador")
    let items = font.editLine(names: names, masterID: "R")
    check(items[1].drawX == 220 && items[1].drawY == 720 && items[2].drawX == 230 && items[2].drawY == 850,
          "âncoras herdadas com translação e marca alternativa sem Unicode")
    check(items[1].width == 0 && items[2].width == 0 && original == font, "o encaixe não muda as larguras do arquivo")
    let heavy = font.editLine(names: [FontDocument.placeholderName, "signal"], masterID: "B", placeholder: "A")
    check(heavy[1].drawX == 290 && heavy[1].drawY == 700, "placeholder no master correto")
    let absent = font.editLine(names: ["A", "uni0301.alt"], masterID: "B")
    check(absent[1].attachmentBase == nil, "sem camada, a marca não herda âncoras de outro master")
    font.glyphs[2].extra["subCategory"] = .string("Spacing")
    let spacing = font.editLine(names: names, masterID: "R")
    check(spacing[1].attachmentBase == nil && spacing[1].width == 160
          && !font.positioningFeatureCode(layerID: "R").contains("markClass signal "),
          "subcategoria explícita é respeitada no desenho e na exportação")
    font.glyphs[2].extra = [:]
    font.glyphs[0].layers[0].anchors.append(Anchor(name: "entry", x: 580, y: 20))
    font.features = [Feature(tag: "curs", code: "")]
    check(!font.positioningFeatureCode(layerID: "R").contains("feature curs"),
          "o posicionamento gerado respeita o recurso curs do documento")
}
