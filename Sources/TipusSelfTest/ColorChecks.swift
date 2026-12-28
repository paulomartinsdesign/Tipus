import Foundation
import CoreText
import TipusCore

/// Color palette layers to COLR v0 / CPAL v0, as glyphsLib + ufo2ft build them
/// (Fixtures/Color/ColorPalettes.glyphs; same tables as fontmake's output).
func runColorPaletteChecks() {
    section("Fonte colorida (COLR/CPAL)")
    guard let font = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("Color/ColorPalettes.glyphs")),
          let master = font.masters.first, let a = font.glyph(named: "A"), let b = font.glyph(named: "B") else {
        return check(false, "fixture")
    }
    check(font.colorPalettes.count == 2 && font.colorPalettes[0][1] == PaletteColor(red: 0, green: 0, blue: 255, alpha: 128)
          && font.colorPalettes[1][1] == PaletteColor(red: 200, green: 200, blue: 200),
          "paletas do parâmetro Color Palettes (\"r,g,b,a\" e cinza \"g,a\")")
    let la = font.colorLayerGlyphs(of: a, masterID: master.id), lb = font.colorLayerGlyphs(of: b, masterID: master.id)
    check(la.map(\.name) == ["A.color0", "A.color1"] && la.map(\.paletteIndex) == [0, 1]
          && lb.map(\.name) == ["B.color0", "B.color1", "B.color2"] && lb.map(\.paletteIndex) == [0, 1, 0xFFFF],
          "camadas de paleta não vazias, numeradas em ordem; \"*\" = cor do texto (0xFFFF)")
    let b0 = font.quadraticContours(of: lb[0].layer, masterID: master.id, paletteIndex: 0)
    check(b0.count == 1 && b0[0].map(\.x).max() == 550, "componente numa camada de paleta usa a camada de mesma paleta do glifo base")

    guard let data = try? TTFExporter.data(for: font) else { return check(false, "exportar TTF") }
    func table(_ tag: String) -> Data? {
        let count = Int(data[4]) << 8 | Int(data[5])
        for i in 0..<count {
            let r = 12 + i * 16
            if String(bytes: data[r..<r + 4], encoding: .ascii) == tag {
                let offset = data[r + 8..<r + 12].reduce(0) { $0 << 8 | Int($1) }
                let length = data[r + 12..<r + 16].reduce(0) { $0 << 8 | Int($1) }
                return data.subdata(in: offset..<offset + length)
            }
        }
        return nil
    }
    func u16(_ d: Data, _ at: Int) -> Int { Int(d[d.startIndex + at]) << 8 | Int(d[d.startIndex + at + 1]) }
    let colr = table("COLR"), cpal = table("CPAL")
    check(colr.map { u16($0, 0) == 0 && u16($0, 2) == 2 && u16($0, 12) == 5 } == true
          && cpal.map { u16($0, 2) == 2 && u16($0, 4) == 2 } == true,
          "TTF nativo com COLR v0 (2 glifos, 5 camadas) e CPAL (2 paletas de 2 cores)")
    let descriptor = CTFontManagerCreateFontDescriptorFromData(data as CFData)
    check(descriptor != nil, "CoreText abre a fonte colorida")
    let plain = try? TTFExporter.data(for: SampleFont.make())
    check(plain.map { String(data: $0, encoding: .isoLatin1)?.contains("COLR") == false } == true,
          "fonte sem paletas não ganha COLR/CPAL")
}

/// WOFF 1.0 written natively; flavors chosen in the export settings.
func runWOFFChecks() {
    section("WOFF")
    guard let ttf = try? TTFExporter.data(for: SampleFont.make()), let woff = try? WOFFWriter.woff(fromSfnt: ttf) else {
        return check(false, "gerar WOFF")
    }
    func u32(_ d: Data, _ at: Int) -> Int { d[at..<at + 4].reduce(0) { $0 << 8 | Int($1) } }
    func u16(_ d: Data, _ at: Int) -> Int { Int(d[at]) << 8 | Int(d[at + 1]) }
    check(String(data: woff[0..<4], encoding: .ascii) == "wOFF" && u32(woff, 4) == u32(ttf, 0)
          && u32(woff, 8) == woff.count && u16(woff, 12) == u16(ttf, 4) && u32(woff, 16) == ttf.count,
          "cabeçalho WOFF: assinatura, flavor, tamanho, nº de tabelas, tamanho do sfnt")
    check(woff.count < ttf.count, "tabelas comprimidas (WOFF \(woff.count) < TTF \(ttf.count) bytes)")
    // Each table decompresses back to the TTF's bytes (zlib header + raw deflate + Adler-32).
    var same = true
    for i in 0..<u16(ttf, 4) {
        let r = 44 + i * 20
        let offset = u32(woff, r + 4), comp = u32(woff, r + 8), orig = u32(woff, r + 12)
        var table = woff.subdata(in: offset..<offset + comp)
        if comp < orig {
            table = (try? (table.dropFirst(2).dropLast(4) as NSData).decompressed(using: .zlib) as Data) ?? Data()
        }
        let tag = woff.subdata(in: r..<r + 4)
        let t = (0..<u16(ttf, 4)).first { ttf.subdata(in: 12 + $0 * 16..<16 + $0 * 16) == tag }.map { 12 + $0 * 16 }
        let original = t.map { ttf.subdata(in: u32(ttf, $0 + 8)..<u32(ttf, $0 + 8) + u32(ttf, $0 + 12)) }
        if table != original { same = false }
    }
    check(same, "cada tabela do WOFF descomprime para os bytes do TTF")
    let xml = Data(#"<metadata version="1.0"><license><text xml:lang="pt">Edição &amp; uso</text></license></metadata>"#.utf8)
    if let web = try? WOFFWriter.woff(fromSfnt: ttf, metadata: xml) {
        let offset = u32(web, 24), length = u32(web, 28)
        let aligned = offset == woff.count && offset.isMultiple(of: 4) && offset + length == web.count
        let decoded = aligned && length >= 6
            ? try? (web.subdata(in: offset + 2..<web.count - 4) as NSData).decompressed(using: .zlib) as Data
            : nil
        check(aligned && decoded == xml && u32(web, 8) == web.count && u32(web, 32) == xml.count
              && u32(web, 16) == ttf.count, "WOFF alinha e comprime o XML e preserva seus bytes UTF-8")
    } else { check(false, "WOFF com metadados") }
    check(u32(woff, 24) == 0 && u32(woff, 28) == 0 && u32(woff, 32) == 0,
          "fontes sem metadados mantêm os três campos zerados")
    check(ExportSettings(stored: ExportSettings(flavors: [.woff, .woff2]).stored).flavors == [.woff, .woff2]
          && ExportSettings(stored: [:]).flavors == [.plain] && ExportSettings(flavors: []).problem != nil,
          "tipos de arquivo salvos na configuração (padrão: sem compressão; nenhum = problema)")
}

/// Remove Overlap and Autohint export options.
func runExportOptionChecks() {
    section("Opções de exportação (sobreposição, autohint)")
    let args = FontmakeExporter.arguments(source: URL(fileURLWithPath: "/f.glyphs"), format: .ttf,
                                          outputDir: URL(fileURLWithPath: "/out"), interpolate: false,
                                          keepDirection: false, pathops: true,
                                          options: ExportOptions(removeOverlap: false, autohint: true))
    let defaults = FontmakeExporter.arguments(source: URL(fileURLWithPath: "/f.glyphs"), format: .otf,
                                              outputDir: URL(fileURLWithPath: "/out"), interpolate: false,
                                              keepDirection: false, pathops: true,
                                              options: ExportOptions(autohint: true))
    check(args.contains("--keep-overlaps") && !args.contains("--overlaps-backend") && args.contains("-a")
          && defaults.contains("--overlaps-backend") && !defaults.contains("-a"),
          "fontmake: --keep-overlaps sem remoção, -a com autohint (só TrueType)")
    check(ExportSettings(stored: ExportSettings(options: ExportOptions(removeOverlap: false, autohint: true)).stored).options
          == ExportOptions(removeOverlap: false, autohint: true) && ExportSettings(stored: [:]).options == ExportOptions(),
          "opções salvas na configuração (padrão: remover sobreposição, sem autohint)")
    guard #available(macOS 14, *) else { return }
    var font = FontDocument()
    font.masters = [FontMaster(id: "m", name: "Regular")]
    var bar = Glyph(name: "bar", layers: [Layer(layerId: "m", width: 600)])
    bar.layers[0].paths = [.rectangle(x0: 0, y0: 300, x1: 600, y1: 400)]
    var t = Glyph(name: "T", layers: [Layer(layerId: "m", width: 600)])
    // The stem drawn clockwise, the bar (a component) counter-clockwise: they overlap.
    t.layers[0].paths = [OutlinePath.rectangle(x0: 250, y0: 0, x1: 350, y1: 700).reversed()]
    t.layers[0].components = [Component(ref: "bar")]
    font.glyphs = [bar, t]
    var flat = font
    flat.removeOverlapsForExport(masterID: "m")
    let layer = flat.glyphs[1].layers[0]
    check(layer.components.isEmpty && layer.paths.count == 1 && abs(abs(layer.paths[0].signedArea) - (100 * 700 + 600 * 100 - 100 * 100)) < 0.01,
          "componente decomposto e unido à haste, mesmo desenhado na direção oposta (área da união)")
}

/// Palettes written back to the "Color Palettes" parameter.
func runPaletteEditChecks() {
    section("Editar paletas")
    guard var font = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("Color/ColorPalettes.glyphs")) else {
        return check(false, "fixture")
    }
    var palettes = font.colorPalettes
    palettes[1][0] = PaletteColor(red: 10, green: 20, blue: 30, alpha: 40)
    palettes.append([PaletteColor(red: 255, green: 255, blue: 255), PaletteColor(red: 1, green: 2, blue: 3)])
    font.setColorPalettes(palettes)
    let reread = try? GlyphsFile.parse(data: Data(GlyphsFile.serialize(font).utf8))
    check(reread?.colorPalettes == palettes, "paletas editadas sobrevivem a salvar (\"r,g,b,a\")")
    font.setColorPalettes([])
    check(font.colorPalettes.isEmpty && !(font.extra["customParameters"]?.array ?? []).contains { $0.dict?["name"]?.text == "Color Palettes" },
          "sem paletas o parâmetro sai")
}

/// Font Info → Font: descriptive properties (Glyphs 3 `properties`).
func runFontPropertyChecks() {
    section("Propriedades da fonte")
    guard var font = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("Quantico/Quantico-Regular.glyphs")) else {
        return check(false, "fixture")
    }
    check(font.property(.designers) == "Matt Desmond" && font.property(.copyrights)?.hasPrefix("Copyright (c) 2011") == true,
          "lê designer e copyright das properties (dflt)")
    font.setProperty(.designers, "Fulana")
    font.setProperty(.designerURL, "https://exemplo.org")
    font.setProperty(.copyrights, nil)
    let reread = try? GlyphsFile.parse(data: Data(GlyphsFile.serialize(font).utf8))
    check(reread?.property(.designers) == "Fulana" && reread?.property(.designerURL) == "https://exemplo.org"
          && reread?.property(.copyrights) == nil,
          "editar, criar (não localizada: value) e remover sobrevivem a salvar")
    let designerName = ExportInfo(font: reread ?? font, master: (reread ?? font).masters[0]).descriptiveNames[9]
    check(designerName == "Fulana", "o nome 9 (designer) do export usa o valor novo")
    var localized = font
    localized.extra["properties"] = .array([.dict(["key": .string("designers"), "values": .array([
        .dict(["language": .string("dflt"), "value": .string("A")]),
        .dict(["language": .string("DEU"), "value": .string("B")]),
    ])])])
    localized.setProperty(.designers, "C")
    let values = localized.extra["properties"]?.array?.first?.dict?["values"]?.array ?? []
    check(localized.property(.designers) == "C" && values.count == 2 && values[1].dict?["value"]?.text == "B",
          "outras línguas de uma propriedade localizada ficam")
}

/// Generic custom parameter editing (Font Info → Parameters).
func runCustomParameterChecks() {
    section("Parâmetros personalizados")
    guard var font = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("Color/ColorPalettes.glyphs")) else {
        return check(false, "fixture")
    }
    let palettes = font.customParameters.first { $0.name == "Color Palettes" }
    let text = palettes?.value.editingText ?? ""
    check(text.hasPrefix("((") && PlistValue(editingText: text) == palettes?.value,
          "valor em OpenStep numa linha e de volta (\(text.prefix(40))…)")
    check(PlistValue(editingText: "12") == .number("12") && PlistValue(editingText: "abc") == .string("abc")
          && PlistValue(editingText: "(a, b") == .string("(a, b"),
          "número, texto, e texto quando a notação não fecha")
    var params = font.customParameters
    params.append(CustomParameter(name: "Use Typo Metrics", value: .number("1")))
    params.append(CustomParameter(name: "codePageRanges", value: PlistValue(editingText: "(1252, 1250)"), disabled: true))
    font.customParameters = params
    let reread = try? GlyphsFile.parse(data: Data(GlyphsFile.serialize(font).utf8))
    check(reread?.customParameters == params && reread?.colorPalettes.count == 2,
          "parâmetros novos (um desligado) sobrevivem a salvar; os antigos ficam")
}

/// Master vertical metrics edited in Font Info are saved with the file.
func runMasterMetricsEditChecks() {
    section("Métricas dos masters")
    guard var font = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans3.glyphs")) else {
        return check(false, "fixture")
    }
    font.masters[0].ascender = 812
    font.masters[0].capHeight = 701
    font.masters[1].xHeight = 517
    font.masters[2].descender = -213
    let reread = try? GlyphsFile.parse(data: Data(GlyphsFile.serialize(font).utf8))
    check(reread?.masters[0].ascender == 812 && reread?.masters[0].capHeight == 701
          && reread?.masters[1].xHeight == 517 && reread?.masters[2].descender == -213,
          "ascendente, maiúsculas, altura-x e descendente editados sobrevivem a salvar")
    let info = ExportInfo(font: reread ?? font, master: (reread ?? font).masters[0])
    check(info.ascender == 812, "o export usa o ascendente novo (hhea/OS/2)")
}

/// Custom parameters of masters and instances.
func runMasterInstanceParameterChecks() {
    section("Parâmetros de master e instância")
    guard var font = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans3.glyphs")) else {
        return check(false, "fixture")
    }
    let before = font.masters[0].customParameters
    font.masters[0].customParameters = before + [CustomParameter(name: "underlinePosition", value: .number("-120"))]
    font.instances[0].customParameters.append(CustomParameter(name: "weightClass", value: .number("250")))
    let reread = try? GlyphsFile.parse(data: Data(GlyphsFile.serialize(font).utf8))
    check(reread?.masters[0].customParameters.last == CustomParameter(name: "underlinePosition", value: .number("-120"))
          && reread?.masters[0].customParameters.count == before.count + 1
          && reread?.instances[0].customParameters.contains { $0.name == "weightClass" && $0.value.text == "250" } == true,
          "parâmetros novos de master e instância sobrevivem a salvar")
}

/// Italic angle per master (Glyphs 3 "italic angle" metric).
func runItalicAngleChecks() {
    section("Ângulo itálico")
    guard var font = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans3.glyphs")) else {
        return check(false, "fixture")
    }
    font.setItalicAngle(12, master: 0)
    let reread = try? GlyphsFile.parse(data: Data(GlyphsFile.serialize(font).utf8))
    check(reread?.italicAngle(ofMaster: 0) == 12 && reread?.italicAngle(ofMaster: 1) == 0,
          "ângulo de um master sobrevive a salvar; os outros ficam 0")
    let info = reread.map { ExportInfo(font: $0, master: $0.masters[0]) }
    check(info?.italicAngle == -12 && (info?.caretSlopeRun ?? 0) > 0, "post.italicAngle (−12) e inclinação do cursor no export")
    var cleared = reread ?? font
    cleared.setItalicAngle(0, master: 0)
    check(cleared.italicAngle(ofMaster: 0) == 0, "voltar a 0")
}

/// Alignment zones ("over" of the Glyphs 3 metric values).
func runAlignmentZoneChecks() {
    section("Zonas de alinhamento")
    var draft = SampleFont.make()
    var second = draft.masters[0]
    second.id = "other"
    draft.masters.append(second)
    draft.setDesignMetric(master: 0, slot: 0, position: 825, overshoot: 20)
    draft.setDesignMetric(master: 0, slot: 1, overshoot: 30)
    draft.setDesignMetric(master: 0, slot: 3, position: 5, overshoot: -15)
    draft.setItalicAngle(11, master: 0)
    draft.addNamedValue(.metric, name: "Teste")
    draft.addNamedValue(.metric, name: "Versalete")
    draft.setDesignMetric(master: 1, slot: 7, position: 425, overshoot: -7)
    draft.removeNamedValue(.metric, at: 6)
    draft.addNamedValue(.number, name: "Margem")
    draft.setNamedNumber(47, master: 1, slot: 0)
    draft.setUsesCustomNames(true)
    draft.extra["note"] = .string("Ajuste de curvas\nMétricas")
    let unchanged = draft
    draft.setDesignMetric(master: 0, slot: 1, overshoot: .infinity)
    draft.removeNamedValue(.metric, at: 1)
    check(draft == unchanged, "valores inválidos e exclusão de métrica padrão são ignorados")
    check(draft.alignmentZones(of: draft.masters[0]).map { [$0.position, $0.size] } == [[825,20],[700,30],[5,-15]],
          "as zonas de exportação acompanham a posição e o sinal do overshoot")
    if let read = try? GlyphsFile.parse(data: Data(GlyphsFile.serialize(draft).utf8)) {
        let rows = read.drawingMetrics(of: read.masters[0])
        check(rows.map(\.overshoot) == [20,30,0,-15,0,0] && rows[3].position == 5 && rows[0].position == 825,
              "reabrir mantém a linha de base e os overshoots da primeira mestra")
        let last = read.drawingMetrics(of: read.masters[1]).last
        check(last?.name == "Versalete" && last?.position == 425 && last?.overshoot == -7 && read.italicAngle(ofMaster: 0) == 11,
              "remoção realinha as métricas das mestras e preserva o ângulo")
        check(read.masters[1].extra["numberValues"]?.array?.first?.text == "47" && read.usesCustomNames &&
              read.extra["note"]?.text == draft.extra["note"]?.text, "valores numéricos, nomes personalizados e notas persistem")
    } else { check(false, "reabrir as métricas de teste") }
    guard var font = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans3.glyphs")) else {
        return check(false, "fixture")
    }
    check(font.alignmentZone(ofMaster: 0, metric: "ascender") == 10 && font.alignmentZone(ofMaster: 0, metric: "baseline") == -10,
          "zonas lidas do arquivo (+10 no ascendente, −10 na linha de base)")
    font.setAlignmentZone(12, master: 0, metric: "x-height")
    font.setAlignmentZone(0, master: 0, metric: "ascender")
    let reread = try? GlyphsFile.parse(data: Data(GlyphsFile.serialize(font).utf8))
    check(reread?.alignmentZone(ofMaster: 0, metric: "x-height") == 12 && reread?.alignmentZone(ofMaster: 0, metric: "ascender") == 0
          && reread?.masters[0].ascender == font.masters[0].ascender,
          "zona nova e zona removida sobrevivem a salvar; a posição da métrica fica")
    // For checking with glyphsLib: zones and an italic angle written by Tipus.
    font.setItalicAngle(9, master: 1)
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("tipus-zones.glyphs")
    try? GlyphsFile.serialize(font).write(to: url, atomically: true, encoding: .utf8)
}

/// Stems and their values per master.
func runStemChecks() {
    section("Hastes")
    guard var font = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans3.glyphs")) else {
        return check(false, "fixture")
    }
    let count = font.stems.count
    check(count > 0 && font.stems[0] == StemDefinition(name: "hStem0", horizontal: true)
          && font.stemValues(ofMaster: 0).count == count,
          "hastes lidas (\(count)), uma por valor do master")
    var values = font.stemValues(ofMaster: 0)
    values[0] = 21
    font.setStemValues(values, master: 0)
    font.addStem(name: "vStemNew", horizontal: false)
    let reread = try? GlyphsFile.parse(data: Data(GlyphsFile.serialize(font).utf8))
    check(reread?.stemValues(ofMaster: 0).first == 21 && reread?.stems.count == count + 1
          && reread?.stems.last == StemDefinition(name: "vStemNew", horizontal: false)
          && reread?.stemValues(ofMaster: 2).count == count + 1 && reread?.stemValues(ofMaster: 2).last == 0,
          "valor editado e haste nova (0 nos masters) sobrevivem a salvar")
    if count >= 2 {
        let before = (0..<font.masters.count).map(font.stemValues(ofMaster:))
        var edited = font
        edited.renameStem(at: 0, to: "barra")
        edited.removeStem(at: 1)
        let back = try? GlyphsFile.parse(data: Data(GlyphsFile.serialize(edited).utf8))
        check(back?.stems.first?.name == "barra" && back?.stems.first?.horizontal == true
              && back?.stems.count == count && back?.stems.contains { $0.name == font.stems[1].name } == false
              && (0..<font.masters.count).allSatisfy { m in
                  var expected = before[m]; expected.remove(at: 1)
                  return back?.stemValues(ofMaster: m) == expected },
              "renomear mantém os valores; remover tira a haste e o valor dela em todos os masters")
    }

    check(Set(CustomParameter.knownNames).count == CustomParameter.knownNames.count
          && ["Axis Location", "Axis Mappings", "Color Palettes", "TTFAutohint options", "Filter", "Rename Glyphs"]
              .allSatisfy(CustomParameter.knownNames.contains),
          "lista de nomes de parâmetros sem repetição, com os que o exportador lê")
    let typo = CustomParameter.suggestions(for: "typo")
    check(typo.prefix(3) == ["typoAscender", "typoDescender", "typoLineGap"] && typo.contains("Use Typo Metrics")
          && CustomParameter.suggestions(for: "").count == CustomParameter.knownNames.count,
          "sugestões: começa com o texto primeiro, depois contém")
}
