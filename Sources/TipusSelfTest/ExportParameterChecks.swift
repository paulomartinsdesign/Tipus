import Foundation
import TipusCore

/// Custom parameters and italic angle in the native exporter (step 5).
func runExportParameterChecks() {
    section("Parâmetros de export")
    guard var font = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans3.glyphs")) else {
        check(false, "fixture"); return
    }
    func param(_ name: String, _ value: PlistValue) -> PlistValue { .dict(["name": .string(name), "value": value]) }
    let n = { (v: Int) in PlistValue.number(String(v)) }
    font.extra["customParameters"] = .array([
        param("typoAscender", n(900)), param("typoDescender", n(-250)), param("typoLineGap", n(100)),
        param("hheaAscender", n(950)), param("hheaDescender", n(-260)), param("hheaLineGap", n(20)),
        param("winAscent", n(1000)), param("winDescent", n(300)), param("Use Typo Metrics", n(1)),
        param("underlinePosition", n(-120)), param("underlineThickness", n(40)), param("fsType", .array([])),
    ])
    // Italic angle 12° as a Glyphs 3 metric on every master.
    var metrics = font.extra["metrics"]?.array ?? []
    metrics.append(.dict(["type": .string("italic angle")]))
    font.extra["metrics"] = .array(metrics)
    for m in font.masters.indices {
        var values = font.masters[m].extra["metricValues"]?.array ?? []
        while values.count < metrics.count - 1 { values.append(.dict([:])) }
        values.append(.dict(["pos": n(12)]))
        font.masters[m].extra["metricValues"] = .array(values)
    }
    let info = ExportInfo(font: font, master: font.masters[0])
    check(info.typoAscender == 900 && info.typoDescender == -250 && info.typoLineGap == 100 && info.hheaAscender == 950
            && info.hheaLineGap == 20 && info.winAscent == 1000 && info.winDescent == 300 && info.useTypoMetrics
            && info.underlinePosition == -120 && info.underlineThickness == 40 && info.fsType == 0
            && info.italicAngle == -12 && info.caretSlopeRun == 213,
          "custom parameters da fonte e ângulo de itálico chegam ao ExportInfo")
    if let bold = font.instances.first(where: { $0.name == "Bold" }),
       let (instance, _) = try? font.instanceFont(bold) {
        let i = ExportInfo(font: instance, master: instance.masters[0])
        check(i.weightClass == 700 && i.italicAngle == -12 && i.typoAscender == 900,
              "instância: weightClass próprio, ângulo interpolado, parâmetros da fonte")
    }

    if var bold = font.instances.first(where: { $0.name == "Bold" }) {
        bold.styleTranslations = [("FRA", "Gras"), ("PTG-BR", "Negrito")]
        check(bold.styleTranslations.map(\.value) == ["Gras", "Negrito"], "instância guarda traduções de estilo no formato Glyphs")
        for linked in [false, true] {
            bold.extra["isBold"] = .number(linked ? "1" : "0")
            guard let (single, _) = try? font.instanceFont(bold) else {
                check(false, "interpolação da instância com nomes localizados")
                continue
            }
            let names = ExportInfo(font: single, master: single.masters[0]).nameRecords
            let typographic = names.first { $0.id == 17 && $0.language == 0x0416 }
            let legacy = names.first { $0.id == 2 && $0.language == 0x040c }
            check(typographic?.text == "Negrito" && legacy?.text == (linked ? "Gras" : nil),
                  "tradução do nome tipográfico respeita vínculo Bold = \(linked)")
        }
    }
    // Descriptive and localized names: properties (Glyphs 3), then Glyphs 2 keys.
    var named = font
    func values(_ pairs: [(String, String)]) -> PlistValue {
        .array(pairs.map { .dict(["language": .string($0.0), "value": .string($0.1)]) })
    }
    named.extra["properties"] = .array([
        .dict(["key": .string("designers"), "values": values([("dflt", "Ana"), ("DEU", "Anna")])]),
        .dict(["key": .string("familyNames"), "values": values([("ENG", "Sans"), ("PTG-BR", "Sem")])]),
        .dict(["key": .string("licenseURL"), "value": .string("https://example.org/ofl")]),
    ])
    named.extra["copyright"] = .string("(c) Ana")
    let records = ExportInfo(font: named, master: named.masters[0]).nameRecords
    func record(_ id: UInt16, _ language: UInt16) -> String? { records.first { $0.id == id && $0.language == language }?.text }
    check(record(9, 0x0409) == "Ana" && record(9, 0x0407) == "Anna" && record(1, 0x0416) == "Sem"
          && record(14, 0x0409) == "https://example.org/ofl" && record(0, 0x0409) == "(c) Ana"
          && records.map { "\($0.language)-\($0.id)" } == records.sorted { ($0.language, $0.id) < ($1.language, $1.id) }.map { "\($0.language)-\($0.id)" },
          "tabela name: designer, copyright, licenseURL e nomes traduzidos, em ordem")

    // OS/2 panose and ranges, gasp.
    var os2 = font
    os2.extra["customParameters"] = .array([
        param("panose", .array([2, 11, 5, 3, 3, 4, 3, 2, 2, 4].map(n))),
        param("unicodeRanges", .array([0, 1, 31].map(n))),
        param("codePageRanges", .array([n(1252), n(1250), .string("bit 29")])),
        param("gasp Table", .dict(["8": n(2), "65535": n(15)])),
    ])
    let os2Info = ExportInfo(font: os2, master: os2.masters[0])
    check(os2Info.panose == [2, 11, 5, 3, 3, 4, 3, 2, 2, 4] && os2Info.unicodeRangeBits == [0, 1, 31]
          && os2Info.codePageBits == [0, 1, 29] && os2Info.gasp.map(\.maxPPEM) == [8, 65535] && os2Info.gasp.last?.behavior == 15,
          "OS/2: panose, unicodeRanges, codePageRanges (código e \"bit N\") e gasp Table")

    // sFamilyClass, meta table and a name outside the BMP (encoding 10).
    var extras = font
    extras.extra["customParameters"] = .array([
        param("openTypeOS2FamilyClass", .array([n(8), n(1)])),
        param("meta Table", .array([.dict(["tag": .string("dlng"), "data": .string("Latn, Cyrl")]),
                                    .dict(["tag": .string("slng"), "data": .string("Latn")])])),
    ])
    extras.extra["properties"] = .array([.dict(["key": .string("designers"), "value": .string("Ana \u{1D400}")])])
    let extraInfo = ExportInfo(font: extras, master: extras.masters[0])
    check(extraInfo.familyClass == 0x0801 && extraInfo.meta.map(\.tag) == ["dlng", "slng"]
          && extraInfo.meta.first.map { String(decoding: $0.data, as: UTF8.self) } == "Latn,Cyrl"
          && extraInfo.nameRecords.contains { $0.id == 9 && $0.encoding == 10 },
          "sFamilyClass, tabela meta e nome fora do BMP com encoding 10")

    // "Name Table Entry": Windows by default, Macintosh with its own defaults, AFDKO numbers.
    var entries = font
    entries.extra["customParameters"] = .array([
        param("Name Table Entry", .string("1 1; Mac Sans")), param("Name Table Entry", .string("9 3 1 0x407; Ana DE")),
        param("Name Table Entry", .string("011; https://vendor.example")),
    ])
    let entryRecords = ExportInfo(font: entries, master: entries.masters[0]).nameRecords
    check(entryRecords.contains(NameRecord(id: 1, platform: 1, encoding: 0, language: 0, text: "Mac Sans"))
          && entryRecords.contains(NameRecord(id: 9, language: 0x0407, text: "Ana DE"))
          && entryRecords.contains(NameRecord(id: 9, text: "https://vendor.example"))
          && entryRecords.first?.platform == 1,
          "Name Table Entry: plataforma Mac, idioma em hexa, nameID em octal, ordem da tabela")

    // Instance parameters that edit features and encoding.
    var withParams = font
    var ip = withParams.instances[0].extra["customParameters"]?.array ?? []
    ip += [param("Reencode Glyphs", .array([.string("a=E000"), .string("h=0061"), .string("Adieresis=")])),
           param("Replace Feature", .string("smcp; sub a by h;")), param("Remove Features", .array([.string("c2sc")])),
           param("Remove Classes", .array([.string("Uppercase")]))]
    withParams.instances[0].extra["customParameters"] = .array(ip)
    if let (single, _) = try? withParams.instanceFont(withParams.instances[0]) {
        check(single.glyph(named: "a")?.unicodes == [] && single.glyph(named: "h")?.unicodes.first == 0x61
              && single.glyph(named: "Adieresis")?.unicodes == []
              && single.features.first { $0.tag == "smcp" }?.code == "sub a by h;"
              && !single.features.contains { $0.tag == "c2sc" } && single.features.contains { $0.tag == "aalt" },
              "instância: Reencode Glyphs (como o glyphsLib), Replace Feature e Remove Features")
    }

    var allClass = font
    allClass.glyphs[0].export = false
    allClass.addAllClass()
    let allCode = allClass.classes.first { $0.name == "All" }?.code ?? ""
    check(allClass.classes.first?.automatic == true && !allCode.split(separator: " ").contains(Substring(allClass.glyphs[0].name))
          && allCode.split(separator: " ").count == allClass.glyphs.filter(\.export).count,
          "classe automática All: todos os glifos exportados")

    let out = formatOutputURL.appendingPathComponent("params.glyphs")
    try? GlyphsFile.write(font, to: out)
    print("  fonte de teste: \(out.path)")
}

/// Glyph sets and new projects (step 2).
func runNewProjectChecks() {
    section("Novo projeto")
    let quick = FontDocument.newDocument()
    let quickCodes = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789,-. ".unicodeScalars.map(\.value)
    check(quick.glyphs.compactMap(\.unicode) == quickCodes && quick.glyphs.allSatisfy {
        $0.layers.count == 1 && $0.layers[0].paths.isEmpty && $0.layers[0].anchors.isEmpty
            && $0.layers[0].width == ($0.name == "space" ? 250 : 600)
    }, "Arquivo → Novo cria os 66 glifos em ordem ASCII por grupo")
    check(quick.alignmentZone(ofMaster: 0, metric: "baseline") == -16
          && quick.alignmentZone(ofMaster: 0, metric: "cap height") == 16
          && quick.masters.first?.name == "Regular" && quick.unitsPerEm == 1000,
          "novo documento rápido mantém o master, o em e as zonas de alinhamento")

    let basic = GlyphSets.set(id: "latin-basic")!, latin1 = GlyphSets.set(id: "latin-1")!
    check(basic.codes.count == 95 && latin1.codes.count == 95 && !latin1.codes.contains(0xAD), "conjuntos: ASCII 95, Latim-1 95 (sem o hífen invisível)")
    let font = FontDocument.newProject(familyName: "Teste", unitsPerEm: 2048, sets: [basic, latin1])
    let names = Set(font.glyphs.map(\.name))
    let adieresis = font.glyph(named: "Adieresis")
    check(font.glyphs.count == 190,
          "novo projeto com \(font.glyphs.count) glifos")
    check(font.unitsPerEm == 2048 && font.masters[0].ascender == 1638 && names.isSuperset(of: ["A", "a", "zero", "space", "Adieresis", "germandbls"])
            && font.glyph(named: "A")?.unicode == 0x41 && adieresis?.unicode == 0xC4 && font.glyphs.allSatisfy { $0.layers.count == 1 },
          "métricas proporcionais ao em, nomes e Unicode pelos dados de glifo")
    let saved = GlyphsFile.serialize(font)
    check((try? GlyphsFile.parse(data: Data(saved.utf8))).map { GlyphsFile.serialize($0) == saved } == true,
          "novo projeto salva e reabre igual")
    let cyrillic = GlyphSets.set(id: "cyrillic-basic")!, ukrainian = GlyphSets.set(id: "cyrillic-ukrainian")!
    let baseFont = FontDocument.newProject(familyName: "Base", sets: [cyrillic])
    check(baseFont.glyphs.count == 62 && cyrillic.glyphCount == 62
          && baseFont.glyphs.prefix(4).map(\.name) == ["A-cy", "Be-cy", "Ve-cy", "Ge-cy"]
          && baseFont.glyphs.suffix(2).map(\.name) == ["space", "brevecomb-cy"]
          && baseFont.glyph(named: "brevecomb-cy")?.unicode == nil && baseFont.glyph(named: "E-cy") == nil,
          "cirílico básico cria as 30 letras em cada caixa, o espaço e a marca sem Unicode")
    let ukFont = FontDocument.newProject(familyName: "Ucraniano", sets: [ukrainian])
    let ukNames = ukFont.glyphs.map(\.name)
    check(ukFont.glyphs.count == 71 && ukrainian.glyphCount == 71
          && Set(ukNames).subtracting(baseFont.glyphs.map(\.name)) ==
              ["Geupturn-cy", "geupturn-cy", "E-cy", "e-cy", "I-cy", "i-cy", "Yi-cy", "yi-cy", "apostrophemod"]
          && ukFont.glyph(named: "apostrophemod")?.unicode == 0x02BC
          && ukFont.glyphs.allSatisfy { glyph in
              let specialWidths: [String: Double] = ["space": 250, "brevecomb-cy": 300, "apostrophemod": 300]
              guard glyph.layers.count == 1, let layer = glyph.layers.first else { return false }
              return layer.width == (specialWidths[glyph.name] ?? 600) && layer.paths.isEmpty
                  && layer.components.isEmpty && layer.anchors.isEmpty
          }, "ucraniano acrescenta nove glifos e conserva os avanços e as camadas vazias")
    let belarusianRussian = GlyphSets.set(id: "cyrillic-belarusian-russian")!
    let ru = FontDocument.newProject(familyName: "Russo", sets: [belarusianRussian])
    let eastern = FontDocument.newProject(familyName: "Conjunta", sets: [ukrainian, belarusianRussian])
    check(ru.glyphs.count == 74 && ru.glyph(named: "Ushort-cy")?.unicode == 0x040E
          && ru.glyph(named: "apostrophemod") == nil && eastern.glyphs.count == 81
          && eastern.glyphs.count == GlyphSets.glyphCount(for: [belarusianRussian, ukrainian]),
          "bielorrusso e russo têm 74 glifos e a união com ucraniano tem 81")
    let combined = [ukrainian, cyrillic, GlyphSets.set(id: "cyrillic")!, basic]
    let mixed = FontDocument.newProject(familyName: "Mista", unitsPerEm: 2000, sets: combined)
    let mixedCodes = mixed.glyphs.compactMap(\.unicode)
    check(mixed.glyphs.count == GlyphSets.glyphCount(for: combined) && Set(mixedCodes).count == mixedCodes.count
          && Array(mixed.glyphs.prefix(71).map(\.name)) == ukNames
          && mixed.glyph(named: "brevecomb-cy")?.layers.first?.width == 600 && mixed.glyph(named: "A") != nil,
          "misturar idiomas e blocos mantém os nomes, conta a marca uma vez e dimensiona os avanços")
    let cyrillicCounts = ["bulgarian": 89, "bulgarian-italic": 82, "bulgarian-historical": 66,
                          "serbian-macedonian": 82, "serbian-macedonian-italic": 85, "adobe-extended": 250, "extended": 298]
    for (suffix, count) in cyrillicCounts.sorted(by: { $0.key < $1.key }) {
        let sets = [GlyphSets.set(id: "cyrillic-" + suffix)].compactMap { $0 }
        let generated = FontDocument.newProject(familyName: suffix, sets: sets)
        check(sets.first?.glyphCount == count && GlyphSets.glyphCount(for: sets) == count && generated.glyphs.count == count,
              "contagem de glifos para o conjunto cirílico " + suffix)
    }
    let allCyrillic = GlyphSets.all.filter { $0.id.hasPrefix("cyrillic-") }
    let full = FontDocument.newProject(familyName: "Cirílico", sets: allCyrillic)
    let localized = full.glyphs.filter { $0.name.contains(".locl") }
    let repeated = Array(allCyrillic.reversed()) + allCyrillic
    let repeatedFont = FontDocument.newProject(familyName: "Cirílico", sets: repeated)
    check(allCyrillic.count == 10 && full.glyphs.count == 328 && GlyphSets.glyphCount(for: repeated) == 328
          && full.glyphs.map(\.name) == repeatedFont.glyphs.map(\.name)
          && localized.count == 27 && localized.allSatisfy { $0.unicode == nil && $0.layers.first?.width == 600 },
          "combina as dez opções em qualquer ordem e preserva cada forma localizada sem Unicode")
    let fullData = Data(GlyphsFile.serialize(full).utf8)
    check((try? GlyphsFile.parse(data: fullData))?.glyphs == full.glyphs, "as variantes cirílicas sobrevivem à gravação e reabertura")
    let greekPresets = GlyphSets.all.filter { $0.id.hasPrefix("greek-") }
    let expectedGreekCounts = ["greek-basic": 74, "greek-archaic": 122, "greek-polytonic": 323, "greek-coptic": 208]
    check(Dictionary(uniqueKeysWithValues: greekPresets.map { ($0.id, $0.glyphCount) }) == expectedGreekCounts,
          "o assistente oferece os quatro repertórios gregos verificados")
    let polytonic = GlyphSets.set(id: "greek-polytonic")!
    let poly = FontDocument.newProject(familyName: "Politônico", unitsPerEm: 2000, sets: [polytonic])
    check(poly.glyphs.count == 323 && poly.glyphs.filter { $0.unicode == nil }.count == 16
          && poly.glyph(named: "psili.case")?.layers.first?.width == 600
          && poly.glyph(named: "mu")?.unicode == 0x03BC && poly.glyph(named: "Delta")?.unicode == 0x0394,
          "o politônico conserva marcas sem Unicode, avanços proporcionais e nomes gregos")
    let alphabets = greekPresets + allCyrillic
    let alphabetFont = FontDocument.newProject(familyName: "Escritas", sets: alphabets)
    let alphabetNames = alphabetFont.glyphs.map(\.name)
    check(alphabetNames.count == 832 && Set(alphabetNames).count == 832 && GlyphSets.glyphCount(for: alphabets) == 832
          && alphabetNames.first == "Iegrave-cy" && alphabetNames.filter { $0 == "space" }.count == 1
          && (try? GlyphsFile.parse(data: Data(GlyphsFile.serialize(alphabetFont).utf8)))?.glyphs == alphabetFont.glyphs,
          "grego e cirílico completos compartilham o espaço e preservam a ordem em .glyphs")
    let legacyMix = [polytonic, latin1, GlyphSets.set(id: "greek")!]
    let legacyFont = FontDocument.newProject(familyName: "Mista", sets: legacyMix)
    check(legacyFont.glyph(named: "uni00B5")?.unicode == 0x00B5 && legacyFont.glyph(named: "mu")?.unicode == 0x03BC
          && legacyFont.glyphs.count == GlyphSets.glyphCount(for: legacyMix),
          "combinar grego e latim preserva o sinal de micro e o mi grego com nomes únicos")
    let ukData = Data(GlyphsFile.serialize(ukFont).utf8)
    check((try? GlyphsFile.parse(data: ukData))?.glyphs == ukFont.glyphs, "o conjunto ucraniano preserva ordem, Unicode e camadas em .glyphs")
    let scripts = ["arabic", "hebrew", "adlam"].compactMap(GlyphSets.set(id:))
    let multilingual = FontDocument.newProject(familyName: "Escritas", sets: scripts)
    let expected = Set(scripts.flatMap(\.codes)).union([0x20])
    let points = Set(multilingual.glyphs.compactMap(\.unicode))
    check(scripts.count == 3 && points == expected && multilingual.glyphs.count == expected.count
          && points.isSuperset(of: [0x627, 0x5D0, 0x1E900]) && !points.contains(0x61C),
          "blocos árabe, hebraico e adlam geram glifos únicos, inclusive fora do plano básico, e omitem controles")
    let extra = ["brahmi", "cham", "chinese", "korean", "elymaic", "emoji"].compactMap(GlyphSets.set(id:))
    let extended = FontDocument.newProject(familyName: "Galeria", sets: extra)
    let extraCodes = Set(extended.glyphs.compactMap(\.unicode))
    check(extraCodes.isSuperset(of: [0x11013, 0xAA00, 0x5B57, 0xD55C, 0x10FE0, 0x1F600])
          && extraCodes.count == extended.glyphs.count && extraCodes.count == GlyphSets.glyphCount(for: extra),
          "a galeria prepara Brahmi, Cham, chinês, coreano, Elymaic e emojis sem duplicatas")
    let encoded = GlyphsFile.serialize(multilingual)
    let reopened = try? GlyphsFile.parse(data: Data(encoded.utf8))
    check(reopened?.glyphs == multilingual.glyphs, "glifos dos novos sistemas de escrita sobrevivem ao salvar e reabrir")

}

/// Kerning from the editor's text (step 1).
func runEditorKerningChecks() {
    section("Kerning no editor")
    var font = FontDocument(masters: [FontMaster(id: "m", name: "Regular")])
    var a = Glyph(name: "A"), v = Glyph(name: "V"), o = Glyph(name: "O")
    a.rightKerningGroup = "A"; v.leftKerningGroup = "V"
    for g in [a, v, o] { var g = g; g.layers = [Layer(layerId: "m")]; font.glyphs.append(g) }
    font.adjustKerning(master: "m", left: "A", right: "V", by: -10)
    font.adjustKerning(master: "m", left: "A", right: "V", by: -10)
    let group = font.kerning["m"]?["@MMK_L_A"]?["@MMK_R_V"]
    font.adjustKerning(master: "m", left: "A", right: "V", by: -5, exception: true)
    let exception = font.kerning["m"]?["A"]?["V"]
    font.adjustKerning(master: "m", left: "A", right: "V", by: 1)
    let afterException = (font.kerning["m"]?["A"]?["V"], font.kerning["m"]?["@MMK_L_A"]?["@MMK_R_V"])
    font.adjustKerning(master: "m", left: "A", right: "O", by: 10)
    font.adjustKerning(master: "m", left: "A", right: "O", by: -10)
    let zeroRemoved = font.kerning["m"]?["@MMK_L_A"]?["O"] == nil
    font.removeKerning(master: "m", left: "A", right: "V")
    let fallsBack = font.kerning(master: "m", left: "A", right: "V")?.value
    check(group == -20 && exception == -25 && afterException == (-24, -20) && zeroRemoved && fallsBack == -20,
          "⌥←/→ entre grupos, exceção com ⌘ continua exceção, zero apaga, apagar a exceção volta ao grupo")
}

func runOutdatedMetricsChecks() {
    guard let font = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans3.glyphs")) else { return }
    var edited = font
    let n = edited.glyphIndex(named: "n")!
    var a = edited.glyphs[edited.glyphIndex(named: "a")!]
    a.metricsKeys.left = "=n"
    edited.glyphs[edited.glyphIndex(named: "a")!] = a
    edited.setLeftSidebearing(edited.sidebearings(of: edited.glyphs[n].layers[0]).left + 30, glyph: n, layer: 0)
    let outdated = edited.outdatedMetricsKeys()
    var fixed = edited
    fixed.applyAllMetricsKeys()
    check(outdated.contains { $0.hasPrefix("a (") } && fixed.outdatedMetricsKeys().isEmpty,
          "metrics key desatualizada é detectada e some depois de atualizar (\(outdated.count) layers)")
    let master = edited.glyphs[n].layers[0].layerId
    let marked = edited.outdatedMetricsGlyphs(masterID: master)
    check(marked.contains(edited.glyphIndex(named: "a")!) && fixed.outdatedMetricsGlyphs(masterID: master).isEmpty
          && font.outdatedMetricsGlyphs(masterID: master).isEmpty,
          "visão geral: glifos com métricas desatualizadas no master marcados")
}

/// Measurement tool crossings (step 4).
func runMeasureChecks() {
    var font = FontDocument(masters: [FontMaster(id: "m", name: "Regular")])
    var box = Glyph(name: "box")
    var layer = Layer(layerId: "m")
    layer.paths = [.rectangle(x0: 0, y0: 0, x1: 100, y1: 100), OutlinePath.rectangle(x0: 30, y0: 30, x1: 70, y1: 70).reversed()]
    box.layers = [layer]
    var composite = Glyph(name: "boxes")
    var outer = Layer(layerId: "m")
    outer.components = [Component(ref: "box"), Component(ref: "box", transform: [1, 0, 0, 1, 200, 0])]
    composite.layers = [outer]
    font.glyphs = [box, composite]
    let xs = font.measureCrossings(layer: layer, from: CGPointLike(x: -10, y: 50), to: CGPointLike(x: 110, y: 50)).map(\.x)
    let viaComponents = font.measureCrossings(layer: outer, from: CGPointLike(x: -10, y: 50), to: CGPointLike(x: 400, y: 50)).map(\.x)
    let round = font.measureCrossings(layer: { var l = Layer(layerId: "m"); l.paths = [.ellipse(x0: 0, y0: 0, x1: 100, y1: 100)]; return l }(),
                                      from: CGPointLike(x: 50, y: -20), to: CGPointLike(x: 50, y: 120)).map(\.y)
    func near(_ a: [Double], _ b: [Double]) -> Bool { a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) < 1e-6 } }
    check(near(xs, [0, 30, 70, 100]) && near(viaComponents, [0, 30, 70, 100, 200, 230, 270, 300])
            && round.count == 2 && abs(round[0]) < 1e-6 && abs(round[1] - 100) < 1e-6,
          "medição: cruzamentos com contornos, contraformas, componentes e curvas")
}
