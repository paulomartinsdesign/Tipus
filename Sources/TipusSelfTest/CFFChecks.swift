import CoreGraphics
import CoreText
import Foundation
import TipusCore

/// Native OpenType CFF export: Type 2 charstrings with the glyphs' manual
/// PostScript hints (Adobe TN #5177: stems sorted, relative; ghosts with
/// width −20/−21; hintmask when stems overlap).
func runCFFChecks() {
    section("Exportação OTF (CFF) nativa")
    let url = fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans3.glyphs")
    guard var font = try? GlyphsFile.parse(url: url),
          let regular = font.masters.first(where: { $0.name == "Regular" }),
          let otf = try? OTFExporter.data(for: font, masterID: regular.id) else {
        return check(false, "export OTF do UnitTestSans3")
    }
    check(otf.prefix(4) == Data("OTTO".utf8), "arquivo começa com 'OTTO'")
    guard let reader = CFFReader(otf) else { return check(false, "tabela CFF legível") }
    check(reader.glyphCount == font.glyphs.filter(\.export).count + (font.glyph(named: ".notdef") == nil ? 1 : 0),
          "um charstring por glifo exportado, mais o .notdef")

    let order = [".notdef"] + font.glyphs.filter { $0.export && $0.name != ".notdef" }.map(\.name)
    if let gid = order.firstIndex(of: "A") {
        let program = reader.program(gid)
        // A Regular has stems 178–269 and 610–700, relative: 178 91 341 90.
        check(Array(program.prefix(6)).dropFirst() == ["178", "91", "341", "90", "hstem"],
              "A Regular: duas hastes horizontais em ordem, relativas (\(program.prefix(6).joined(separator: " ")))")
        check(program.last == "endchar" && program.contains("rmoveto"), "charstring do A termina com endchar")
    } else {
        check(false, "A na ordem")
    }

    if let v2 = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans.glyphs")),
       let data = try? OTFExporter.data(for: v2), let r = CFFReader(data) {
        let names = [".notdef"] + v2.glyphs.filter { $0.export && $0.name != ".notdef" }.map(\.name)
        let program = names.firstIndex(of: "I").map(r.program) ?? []
        check(program.firstIndex(of: "hstem").map { Array(program[$0 - 2..<$0]) } == ["721", "-21"],
              "hint fantasma de baixo no nó y=700 do I: 721 −21 (borda em y + dy)")
    } else {
        check(false, "OTF do fixture v2")
    }

    // Overlapping stems: hstemhm, then a hintmask with the first one only.
    if let gi = font.glyphs.firstIndex(where: { $0.name == "A" }),
       let li = font.glyphs[gi].layers.firstIndex(where: { $0.layerId == regular.id }) {
        var layer = font.glyphs[gi].layers[li]
        let nodes = layer.paths.indices.flatMap { p in layer.paths[p].nodes.indices.map { (p, $0) } }
        let low = nodes.min { layer.paths[$0.0].nodes[$0.1].y < layer.paths[$1.0].nodes[$1.1].y }!
        let high = nodes.first { layer.paths[$0.0].nodes[$0.1].y == 269 }
        if let high, layer.addStemHint(horizontal: true, from: low, to: high) {
            font.glyphs[gi].layers[li] = layer
            let program = (try? OTFExporter.data(for: font, masterID: regular.id)).flatMap(CFFReader.init)
                .map { $0.program(order.firstIndex(of: "A")!) } ?? []
            check(program.contains("hstemhm") && !program.contains("hstem") && program.contains("hintmask:a0"),
                  "hastes sobrepostas: hstemhm e hintmask só com as que não se cruzam (\(program.prefix(10).joined(separator: " ")))")
            // The bar (178–269) is drawn after the legs: its stem replaces the 0–269 one there.
            let masks = program.filter { $0.hasPrefix("hintmask") }
            check(masks.count >= 2 && masks.contains("hintmask:60"),
                  "troca de hints: a haste da barra entra quando a barra é desenhada (\(masks.joined(separator: " ")))")
        } else {
            check(false, "haste extra no A")
        }
    }

    // CoreText reads the font and draws cubic curves.
    if let provider = CGDataProvider(data: otf as CFData), let cgFont = CGFont(provider) {
        let ctFont = CTFontCreateWithGraphicsFont(cgFont, 1000, nil, nil)
        var chars: [UniChar] = [0x61]
        var glyphs: [CGGlyph] = [0]
        var cubics = 0
        if CTFontGetGlyphsForCharacters(ctFont, &chars, &glyphs, 1), let path = CTFontCreatePathForGlyph(ctFont, glyphs[0], nil) {
            path.applyWithBlock { if $0.pointee.type == .addCurveToPoint { cubics += 1 } }
        }
        check(cubics > 4, "CoreText abre o OTF e o \"a\" tem curvas cúbicas (\(cubics))")
    } else {
        check(false, "CoreText abre o OTF")
    }

    let zones = font.alignmentZones(of: regular)
    check(zones.count == 5 && zones.contains { $0.position == 0 && $0.size < 0 },
          "zonas de alinhamento do Regular lidas das métricas (base com overshoot negativo)")
    let stems = font.stemValues(of: regular)
    check(!stems.horizontal.isEmpty && !stems.vertical.isEmpty, "hastes do master separadas em horizontais e verticais")

    // Instances through the native backend get .otf files.
    let out = FileManager.default.temporaryDirectory.appendingPathComponent("tipus-otf-\(UUID().uuidString)")
    if let fresh = try? GlyphsFile.parse(url: url),
       let result = try? FontExport.export(font: fresh, savedFile: nil, isModified: true, format: .otf, to: out,
                                           fontmake: nil, backend: .native) {
        check(!result.files.isEmpty && result.files.allSatisfy { $0.pathExtension == "otf" },
              "export nativo de .otf: \(result.files.count) arquivo(s) .otf")
        // Overlaps removed: the hints follow their nodes (the bar's stem to the
        // nodes left at the same heights).
        let regularFile = result.files.first { $0.lastPathComponent.hasSuffix("-Regular.otf") }
        let program = regularFile.flatMap { try? Data(contentsOf: $0) }.flatMap(CFFReader.init)
            .map { $0.program(order.firstIndex(of: "A")!) } ?? []
        check(program.firstIndex(of: "hstem").map { Array(program[$0 - 4..<$0]) } == ["178", "91", "341", "90"],
              "instância Regular sem sobreposições: hastes do A nos nós que sobraram (\(program.prefix(6).joined(separator: " ")))")
    } else {
        check(false, "export nativo de .otf")
    }
    try? FileManager.default.removeItem(at: out)
}

/// Reads charstrings from an OpenType CFF font, as tokens ("12", "hstem",
/// "hintmask:a0").
struct CFFReader {
    private let bytes: [UInt8]
    private let charStrings: [[UInt8]]
    var glyphCount: Int { charStrings.count }

    init?(_ data: Data) {
        bytes = [UInt8](data)
        let b = bytes
        func u16(_ o: Int) -> Int { Int(b[o]) << 8 | Int(b[o + 1]) }
        func u32(_ o: Int) -> Int { u16(o) << 16 | u16(o + 2) }
        guard b.count > 12 else { return nil }
        guard let record = (0..<u16(4)).map({ 12 + 16 * $0 }).first(where: { String(bytes: b[$0..<$0 + 4], encoding: .ascii) == "CFF " })
        else { return nil }
        let start = u32(record + 8)
        func index(_ p: inout Int) -> [[UInt8]] {
            let count = u16(p); p += 2
            guard count > 0 else { return [] }
            let size = Int(b[p]); p += 1
            func offset(_ i: Int) -> Int { (0..<size).reduce(0) { $0 << 8 | Int(b[p + i * size + $1]) } }
            let dataStart = p + (count + 1) * size - 1
            let items = (0..<count).map { Array(b[dataStart + offset($0)..<dataStart + offset($0 + 1)]) }
            p = dataStart + offset(count)
            return items
        }
        var p = start + Int(b[start + 2])
        _ = index(&p)
        guard let top = index(&p).first else { return nil }
        var operands: [Int] = [], charStringsOffset: Int?
        var i = 0
        while i < top.count {
            let v = Int(top[i])
            switch v {
            case 28: operands.append(Int(Int16(bitPattern: UInt16(top[i + 1]) << 8 | UInt16(top[i + 2])))); i += 3
            case 29: operands.append(Int(Int32(bitPattern: UInt32(top[i + 1]) << 24 | UInt32(top[i + 2]) << 16 | UInt32(top[i + 3]) << 8 | UInt32(top[i + 4])))); i += 5
            case 30: i += 1; while i < top.count, top[i] & 0x0F != 0x0F, top[i] >> 4 != 0x0F { i += 1 }; i += 1; operands.append(0)
            case 32...246: operands.append(v - 139); i += 1
            case 247...250: operands.append((v - 247) * 256 + Int(top[i + 1]) + 108); i += 2
            case 251...254: operands.append(-(v - 251) * 256 - Int(top[i + 1]) - 108); i += 2
            default:
                if v == 17 { charStringsOffset = operands.last }
                operands = []
                i += v == 12 ? 2 : 1
            }
        }
        guard let offset = charStringsOffset else { return nil }
        var q = start + offset
        charStrings = index(&q)
    }

    func program(_ gid: Int) -> [String] {
        guard charStrings.indices.contains(gid) else { return [] }
        let c = charStrings[gid]
        var tokens: [String] = [], stack = 0, stems = 0, i = 0
        let names: [Int: String] = [1: "hstem", 3: "vstem", 4: "vmoveto", 5: "rlineto", 6: "hlineto", 7: "vlineto",
                                    8: "rrcurveto", 14: "endchar", 18: "hstemhm", 19: "hintmask", 21: "rmoveto",
                                    22: "hmoveto", 23: "vstemhm"]
        while i < c.count {
            let v = Int(c[i])
            switch v {
            case 28: tokens.append(String(Int16(bitPattern: UInt16(c[i + 1]) << 8 | UInt16(c[i + 2])))); stack += 1; i += 3
            case 32...246: tokens.append(String(v - 139)); stack += 1; i += 1
            case 247...250: tokens.append(String((v - 247) * 256 + Int(c[i + 1]) + 108)); stack += 1; i += 2
            case 251...254: tokens.append(String(-(v - 251) * 256 - Int(c[i + 1]) - 108)); stack += 1; i += 2
            default:
                let name = names[v] ?? "op\(v)"
                if [1, 3, 18, 23, 19].contains(v) { stems += stack / 2 }
                stack = 0
                i += 1
                if v == 19 {
                    let n = (stems + 7) / 8
                    tokens.append("hintmask:" + c[i..<i + n].map { String(format: "%02x", $0) }.joined())
                    i += n
                } else {
                    tokens.append(name)
                }
            }
        }
        return tokens
    }
}

/// Embedded OpenType (W3C Member Submission 2008), version 0x00020001.
func runEOTChecks() {
    section("EOT")
    guard let ttf = try? TTFExporter.data(for: SampleFont.make()), let eot = try? EOTWriter.eot(fromSfnt: ttf) else {
        return check(false, "EOT do SampleFont")
    }
    let b = [UInt8](eot)
    func le32(_ o: Int) -> Int { Int(b[o]) | Int(b[o + 1]) << 8 | Int(b[o + 2]) << 16 | Int(b[o + 3]) << 24 }
    func le16(_ o: Int) -> Int { Int(b[o]) | Int(b[o + 1]) << 8 }
    check(le32(0) == b.count && le32(4) == ttf.count && le32(8) == 0x00020001 && le32(12) == 0,
          "cabeçalho: tamanhos, versão 0x00020001, sem compressão nem XOR")
    check(le16(34) == 0x504C, "MagicNumber 0x504C")
    var p = 80, names: [String] = []
    for _ in 0..<4 {
        let n = le16(p + 2)
        names.append(String(bytes: b[p + 4..<p + 4 + n], encoding: .utf16LittleEndian) ?? "")
        p += 4 + n
    }
    let rootSize = le16(p + 2)
    check(names[0] == SampleFont.make().familyName && !names[1].isEmpty && names[2].hasPrefix("Version"),
          "nomes em UTF-16 LE: família, estilo, versão, nome completo (\(names.joined(separator: " | ")))")
    check(rootSize == 0 && Data(b[(p + 4)...]) == ttf, "RootString vazia e a fonte inteira no fim")
}

/// Font settings from the GlyphsSDK format v3 `settings` dictionary.
func runFontSettingsChecks() {
    section("Ajustes da fonte (settings)")
    var font = SampleFont.make()
    check(font.keyboardIncrements == (1, 10, 100) && font.snapsToObjects, "padrões: setas 1/10/100, encaixe ligado")
    font.setKeyboardIncrements(normal: 2, big: 10, huge: 50)
    font.setSnapsToObjects(false)
    let settings = font.extra["settings"]?.dict ?? [:]
    check(settings["keyboardIncrement"]?.text == "2" && settings["keyboardIncrementBig"] == nil
          && settings["keyboardIncrementHuge"]?.text == "50" && settings["snapToObjects"]?.text == "0",
          "gravados em settings só os valores fora do padrão (keyboardIncrement 2, Huge 50, snapToObjects 0)")
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("tipus-settings-\(UUID().uuidString).glyphs")
    if (try? GlyphsFile.write(font, to: url)) != nil, let back = try? GlyphsFile.parse(url: url) {
        check(back.keyboardIncrements == (2, 10, 50) && !back.snapsToObjects, "salvar e abrir mantém os ajustes")
    } else {
        check(false, "salvar e abrir com ajustes")
    }
    try? FileManager.default.removeItem(at: url)
    if var unit = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans3.glyphs")),
       let layer = unit.glyph(named: "Adieresis")?.layers.first, layer.components.count == 2 {
        var moved = layer
        moved.components[1].transform = [1, 0, 0, 1, 37, 0]
        var aligned = moved
        let before = unit.alignComponents(in: &aligned)
        unit.setDisablesAutomaticAlignment(true)
        var kept = moved
        check(before && !unit.alignComponents(in: &kept) && kept == moved
              && unit.extra["settings"]?.dict?["disablesAutomaticAlignment"]?.text == "1",
              "disablesAutomaticAlignment: o trema deslocado fica onde está (sem ele, volta à âncora)")
    } else {
        check(false, "Adieresis do UnitTestSans3")
    }
    font.setKeyboardIncrements(normal: 1, big: 10, huge: 100)
    font.setSnapsToObjects(true)
    check(font.extra["settings"]?.dict?["keyboardIncrement"] == nil && font.extra["settings"]?.dict?["snapToObjects"] == nil,
          "voltar aos padrões tira as chaves")
}

/// Translations of the localized font properties (Glyphs 3 `properties`
/// with `values` per language).
func runPropertyTranslationChecks() {
    section("Traduções das propriedades")
    var font = SampleFont.make()
    font.setProperty(.designers, "Ana")
    font.setPropertyTranslations(.designers, [("DEU", "Anna"), ("FRA", "Anne"), ("DEU", "repetida"), ("", "sem idioma"), ("ITA", "")])
    let list = font.propertyTranslations(.designers)
    check(list.map(\.language) == ["DEU", "FRA"] && list.map(\.value) == ["Anna", "Anne"] && font.property(.designers) == "Ana",
          "traduções guardadas sem repetidas nem vazias; o texto padrão continua")
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("tipus-translations-\(UUID().uuidString).glyphs")
    if (try? GlyphsFile.write(font, to: url)) != nil, let back = try? GlyphsFile.parse(url: url) {
        check(back.propertyTranslations(.designers).map(\.value) == ["Anna", "Anne"], "salvar e abrir mantém as traduções")
    } else {
        check(false, "salvar com traduções")
    }
    try? FileManager.default.removeItem(at: url)
    // The name table gets the German designer (name ID 9, Windows language 0x0407).
    if let ttf = try? TTFExporter.data(for: font) {
        let b = [UInt8](ttf)
        func u16(_ o: Int) -> Int { Int(b[o]) << 8 | Int(b[o + 1]) }
        func u32(_ o: Int) -> Int { u16(o) << 16 | u16(o + 2) }
        var german: String?
        if let r = (0..<u16(4)).map({ 12 + 16 * $0 }).first(where: { String(bytes: b[$0..<$0 + 4], encoding: .ascii) == "name" }) {
            let t = u32(r + 8), strings = t + u16(t + 4)
            for i in 0..<u16(t + 2) {
                let rec = t + 6 + 12 * i
                if u16(rec) == 3, u16(rec + 4) == 0x0407, u16(rec + 6) == 9 {
                    let start = strings + u16(rec + 10)
                    german = String(bytes: b[start..<start + u16(rec + 8)], encoding: .utf16BigEndian)
                }
            }
        }
        check(german == "Anna", "TTF: designer em alemão na tabela name (\(german ?? "nenhum"))")
    }
    font.setPropertyTranslations(key: "familyNames", [("DEU", "Neue Schrift")], defaultText: font.familyName)
    let family = (font.extra["properties"]?.array ?? []).first { $0.dict?["key"]?.text == "familyNames" }?.dict?["values"]?.array ?? []
    check(family.count == 2 && family.first?.dict?["language"]?.text == "dflt" && family.first?.dict?["value"]?.text == font.familyName
          && font.propertyTranslations(key: "familyNames").map(\.value) == ["Neue Schrift"],
          "familyNames: tradução com o nome da família como padrão")
    font.setPropertyTranslations(.designers, [])
    check(font.propertyTranslations(.designers).isEmpty && font.property(.designers) == "Ana", "tirar as traduções mantém o padrão")
    font.setProperty(.designers, nil)
    check(!(font.extra["properties"]?.array ?? []).contains { $0.dict?["key"]?.text == "designers" }, "sem padrão nem traduções a propriedade sai")
}

/// Native export: feature code written with the font's glyph names still
/// compiles when the file uses other (production) names.
func runProductionNameFeatureChecks() {
    section("Features com nomes de produção")
    guard FeatureCompiler.findPython() != nil else { return check(true, "sem Python com fontTools: pulado") }
    var font = SampleFont.make()
    guard let c = font.glyph(named: "C") else { return check(false, "C no SampleFont") }
    var cyr = c
    cyr.name = "es-cy"
    cyr.unicodes = [0x0441]
    font.glyphs.append(cyr)
    font.features = [Feature(tag: "salt", code: "sub C by es-cy;")]
    let out = FileManager.default.temporaryDirectory.appendingPathComponent("tipus-prod-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: out) }
    for format in [ExportFormat.ttf, .otf] {
        guard let result = try? FontExport.export(font: font, savedFile: nil, isModified: true, format: format, to: out,
                                                  fontmake: nil, backend: .native),
              let file = result.files.first, let data = try? Data(contentsOf: file) else {
            check(false, "export \(format.rawValue)")
            continue
        }
        let tags = Set((0..<Int(data[4]) << 8 | Int(data[5])).compactMap { i -> String? in
            String(bytes: data[12 + 16 * i..<16 + 16 * i], encoding: .ascii)
        })
        var stored = ""
        if let provider = CGDataProvider(data: data as CFData), let cgFont = CGFont(provider) {
            let ctFont = CTFontCreateWithGraphicsFont(cgFont, 12, nil, nil)
            var chars: [UniChar] = [0x0441], glyphs: [CGGlyph] = [0]
            if CTFontGetGlyphsForCharacters(ctFont, &chars, &glyphs, 1) { stored = cgFont.name(for: glyphs[0]) as String? ?? "" }
        }
        check(tags.contains("GSUB") && !result.notes.contains { $0.contains("features not compiled") } && stored == "uni0441",
              "\(format.rawValue): \"sub C by es-cy\" compila e o glifo fica gravado como \(stored)")
    }
}

/// Corner component scale and mirroring (hint `scale`, GlyphsSDK format v3).
func runCornerScaleChecks() {
    section("Escala de corner components")
    guard let font = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("Corners/CornerTest.glyphs")) else {
        return check(false, "CornerTest")
    }
    // The first layer whose corner hint has a scale of (-1, 1).
    var found: (glyph: Int, layer: Int, path: Int, node: Int)?
    for (g, glyph) in font.glyphs.enumerated() {
        for (l, layer) in glyph.layers.enumerated() {
            for c in layer.cornerComponents where layer.cornerComponentScale(path: c.path, node: c.node).map({ $0.x == -1 && $0.y == 1 }) == true {
                found = found ?? (g, l, c.path, c.node)
            }
        }
    }
    guard let f = found else { return check(false, "corner com escala (-1, 1) no CornerTest") }
    var layer = font.glyphs[f.glyph].layers[f.layer]
    check(layer.cornerComponentScale(path: 0, node: 0) == nil || layer.cornerComponents.contains { $0.path == 0 && $0.node == 0 },
          "nó sem corner component não tem escala")
    let before = font.pathsApplyingCorners(of: layer)
    layer.setCornerComponentScale(x: 1, y: 1, path: f.path, node: f.node)
    let hint = (layer.extra["hints"]?.array ?? []).compactMap(\.dict).first { ($0["type"]?.text ?? "").uppercased() == "CORNER" && $0["scale"] == nil }
    let after = font.pathsApplyingCorners(of: layer)
    check(hint != nil && layer.cornerComponentScale(path: f.path, node: f.node).map { $0.x == 1 && $0.y == 1 } == true,
          "escala (1, 1) tira a chave scale")
    check(before != nil && after != nil && before! != after!, "desfazer o espelho muda o contorno do canto")
    check(!layer.setCornerComponentScale(x: 0, y: 1, path: f.path, node: f.node), "escala 0 é recusada")
}

/// Nudging (⌃⌥ with the arrows or a drag): curves next to the moving nodes scale along.
func runNudgeChecks() {
    section("Nudge (⌃⌥)")
    func node(_ x: Double, _ y: Double, _ t: NodeType) -> Node { Node(x: x, y: y, type: t) }
    // An open path: a quarter curve (0,0)→(100,100), then a line to (100,200).
    var layer = Layer(layerId: "m")
    layer.paths = [OutlinePath(closed: false, nodes: [node(0, 0, .line), node(0, 55, .offcurve), node(45, 100, .offcurve),
                                                     node(100, 100, .curve), node(100, 200, .line)])]
    var nudged = layer
    nudged.nudgeNodes([(0, 3)], dx: 100, dy: 0)
    let n = nudged.paths[0].nodes
    check(n[3].x == 200 && n[2].x == 90 && n[2].y == 100 && n[1].x == 0 && n[1].y == 55 && n[4].x == 100,
          "fim da curva +100 em x: alças escalam em x a partir da ponta fixa (45 → 90), a reta seguinte não muda")
    var both = layer
    both.nudgeNodes([(0, 0), (0, 3)], dx: 10, dy: 10)
    check(both.paths[0].nodes[1].x == 10 && both.paths[0].nodes[2].y == 110, "as duas pontas: a curva anda inteira")
    var flat = Layer(layerId: "m")
    flat.paths = [OutlinePath(closed: false, nodes: [node(0, 0, .line), node(30, 0, .offcurve), node(70, 0, .offcurve),
                                                    node(100, 0, .curve)])]
    flat.nudgeNodes([(0, 3)], dx: 0, dy: 10)
    check(flat.paths[0].nodes[2].y == 10 && flat.paths[0].nodes[1].y == 0,
          "curva sem altura: a alça da ponta que anda vai junto, a outra fica")
    var moved = layer
    moved.moveNodes([(0, 3)], dx: 100, dy: 0)
    check(moved.paths[0].nodes[2].x == 145, "sem ⌃⌥ a alça anda junto com o nó (145), como antes")
}

/// Dragging a curve segment moves its handles (⌥: along their directions).
func runSegmentDragChecks() {
    section("Arrastar segmento de curva")
    func node(_ x: Double, _ y: Double, _ t: NodeType) -> Node { Node(x: x, y: y, type: t) }
    var layer = Layer(layerId: "m")
    layer.paths = [OutlinePath(closed: false, nodes: [node(0, 0, .line), node(0, 55, .offcurve), node(45, 100, .offcurve),
                                                     node(100, 100, .curve)])]
    let hit = layer.paths[0].nearestCurveSegment(toX: 30, y: 72)
    check(hit?.end == 3 && (hit?.distance ?? 99) < 5, "acha a curva perto do ponto (distância \(hit.map { String(format: "%.1f", $0.distance) } ?? "-"))")
    var free = layer
    free.dragCurveSegment(path: 0, end: 3, dx: 10, dy: 20, keepDirection: false)
    check(free.paths[0].nodes[1].x == 10 && free.paths[0].nodes[1].y == 75 && free.paths[0].nodes[2].x == 55
          && free.paths[0].nodes[3].x == 100, "as duas alças andam com o arrasto, as pontas ficam")
    var kept = layer
    kept.dragCurveSegment(path: 0, end: 3, dx: 10, dy: 20, keepDirection: true)
    check(kept.paths[0].nodes[1].x == 0 && kept.paths[0].nodes[1].y == 75 && kept.paths[0].nodes[2].y == 100
          && kept.paths[0].nodes[2].x == 55, "⌥: cada alça só desliza na sua direção (a vertical +20 em y, a horizontal +10 em x)")
}

/// Pen: clicking on a segment adds a node (⇧: at an extreme or inflection).
func runInsertNodeChecks() {
    section("Caneta: nó novo num segmento")
    func node(_ x: Double, _ y: Double, _ t: NodeType) -> Node { Node(x: x, y: y, type: t) }
    let s = OutlinePath(closed: false, nodes: [node(0, 0, .line), node(100, 0, .offcurve), node(0, 100, .offcurve), node(100, 100, .curve),
                                               node(100, 200, .line)])
    let near = s.nearestSegmentPoint(toX: 50, y: 52)
    check(near?.end == 3 && abs((near?.t ?? 0) - 0.5) < 0.05, "ponto mais perto: na curva, t ≈ 0,5")
    let special = s.specialParameters(segmentEnd: 3)
    check(special.contains { abs($0 - 0.5) < 1e-6 }, "inflexão do S em t = 0,5 (\(special.map { String(format: "%.3f", $0) }))")
    if let split = s.insertingNode(segmentEnd: 3, t: 0.5) {
        let n = split.path.nodes[split.node]
        check(split.path.nodes.count == 8 && n.type == .curve && n.smooth && abs(n.x - 50) < 1e-9 && abs(n.y - 50) < 1e-9,
              "curva dividida em t: nó suave em (50, 50), forma mantida")
    } else {
        check(false, "dividir a curva")
    }
    if let line = s.insertingNode(segmentEnd: 4, t: 0.25) {
        check(line.path.nodes[line.node].y == 125 && line.path.nodes[line.node].type == .line, "reta: nó de reta a 1/4 (y 125)")
    } else {
        check(false, "dividir a reta")
    }
    var closed = OutlinePath.rectangle(x0: 0, y0: 0, x1: 100, y1: 100)
    closed = closed.insertingNode(segmentEnd: 0, t: 0.5)?.path ?? closed
    check(closed.nodes.count == 5, "caminho fechado: segmento que fecha também recebe o nó")
}
