import Foundation
import TipusCore

/// Format 4 files open read-only: every way of saving refuses instead
/// of silently writing format 3 (Fixtures/Format4/MinimalV4.glyphs, written
/// from the public GlyphsSDK format 4 specification).
func runFormatVersionChecks() {
    section("Versão 4 do formato de arquivo (somente leitura)")
    func expect(_ name: String, _ ok: Bool) { check(ok, name) }
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent("format4-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: dir) }
    try? fm.createDirectory(at: dir, withIntermediateDirectories: true)

    let fixture = fixturesURL.appendingPathComponent("Format4/MinimalV4.glyphs")
    guard let v4 = try? FontFile.read(url: fixture) else { return expect("fixture v4 abre", false) }
    let original = try? Data(contentsOf: fixture)
    expect("v4 abre como somente leitura (formatVersion 4), família de familyNames e instância de styleNames",
           v4.sourceFormatVersion == 4 && v4.isReadOnlyFormat && v4.familyName == "Minimal Four"
           && v4.instances.first?.name == "Regular")

    let o = v4.glyph(named: "O")?.layers.first?.paths.first?.nodes ?? []
    let h = v4.glyph(named: "H")?.layers.first?.paths.first?.nodes ?? []
    expect("nós v4 (Hobby h, quártico u, tangente t) lidos como aproximação, sem perder nós",
           o.count == 12 && o[9].type == .curve && v4.glyph(named: "O")?.layers.first?.paths.count == 1 && h.count == 4 && h[2].type == .line && h[3].smooth)

    var refusals: [String] = []
    for ext in ["glyphs", "glyphspackage", "ufo", "designspace"] {
        let url = dir.appendingPathComponent("out." + ext)
        do {
            try FontFile.write(v4, to: url)
        } catch FontFileError.formatVersionReadOnly(4) {
            if !fm.fileExists(atPath: url.path) { refusals.append(ext) }
        } catch {}
    }
    let sourcesRefused = (try? FontFile.exportSources(v4, to: dir.appendingPathComponent("sources"))) == nil
    expect("salvar v4 é recusado em .glyphs, .glyphspackage, .ufo, .designspace e fontes UFO, sem criar arquivo",
           refusals == ["glyphs", "glyphspackage", "ufo", "designspace"] && sourcesRefused
           && (try? Data(contentsOf: fixture)) == original)
    expect("mensagem explica o motivo e o que fazer",
           FontFileError.formatVersionReadOnly(4).localizedDescription.contains("versão 4 do formato")
           && FontFileError.formatVersionReadOnly(4).localizedDescription.contains("Exportar"))

    // A format 4 package (fontinfo.plist says 4) is read-only too.
    if let v3 = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans3.glyphs")) {
        let package = dir.appendingPathComponent("P.glyphspackage")
        try? FontFile.write(v3, to: package)
        let info = package.appendingPathComponent("fontinfo.plist")
        if let text = try? String(contentsOf: info, encoding: .utf8) {
            try? text.replacingOccurrences(of: ".formatVersion = 3;", with: ".formatVersion = 4;")
                .write(to: info, atomically: true, encoding: .utf8)
        }
        let pkg = try? FontFile.read(url: package)
        let refused = pkg.map { (try? FontFile.write($0, to: package)) == nil } ?? false
        expect("pacote .glyphspackage v4 também fica somente leitura", pkg?.isReadOnlyFormat == true && refused)

        // Formats 2 and 3 still save.
        let v2 = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans.glyphs"))
        let saved3 = (try? FontFile.write(v3, to: dir.appendingPathComponent("v3.glyphs"))) != nil
        let saved2 = v2.map { (try? FontFile.write($0, to: dir.appendingPathComponent("v2.glyphs"))) != nil } ?? false
        expect("formatos 2 e 3 continuam salvando", saved3 && saved2 && !v3.isReadOnlyFormat && v2?.isReadOnlyFormat == false)
    }

    // The version survives the JSON trip through scripts.
    if let data = try? JSONEncoder().encode(v4), let back = try? JSONDecoder().decode(FontDocument.self, from: data) {
        expect("versão do formato sobrevive à ida e volta em JSON (scripts)", back.isReadOnlyFormat)
    }
}

/// The h of GlyphsUnitTestSans3 as Glyphs 3.5 shows it (observed: Light master,
/// width 511, left and right metrics keys "m", both sidebearings 100), then
/// the other masters and a change of m flowing to h.
func runReferenceMetricsChecks() {
    section("Métricas do h (referência Glyphs 3.5)")
    guard let font = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans3.glyphs")),
          let h = font.glyphIndex(named: "h"), let m = font.glyphIndex(named: "m"),
          let light = font.masters.first(where: { $0.name == "Light" }) else { return check(false, "fixture") }
    func metrics(_ f: FontDocument, _ g: Int, _ master: String) -> (left: Double, right: Double, width: Double)? {
        guard let layer = f.glyphs[g].layers.first(where: { $0.layerId == master }) else { return nil }
        let s = f.sidebearings(of: layer)
        return (s.left.rounded(), s.right.rounded(), s.width)
    }
    let hLight = metrics(font, h, light.id)
    check(hLight.map { $0.width == 511 && $0.left == 100 && $0.right == 100 } == true
          && font.glyphs[h].metricsKeys.left == "m" && font.glyphs[h].metricsKeys.right == "m",
          "h no Light: largura 511, LSB 100 e RSB 100, metrics keys =m (como no Glyphs 3.5)")
    let others = font.masters.filter { $0.id != light.id }.compactMap { master in
        metrics(font, h, master.id).flatMap { hm in metrics(font, m, master.id).map { (hm, $0) } }
    }
    check(others.count == 2 && others.allSatisfy { $0.0.left == $0.1.left && $0.0.right == $0.1.right },
          "h segue as margens de m nos outros masters")
    // Changing m's left sidebearing and updating the keys moves h's too; undo is the earlier document.
    var edited = font
    edited.setLeftSidebearing(metrics(font, m, light.id)!.left + 20, glyph: m,
                              layer: edited.glyphs[m].layers.firstIndex { $0.layerId == light.id }!)
    let outdated = edited.outdatedMetricsGlyphs(masterID: light.id).contains(h)
    edited.applyAllMetricsKeys()
    check(outdated && metrics(edited, h, light.id)?.left == 120 && metrics(font, h, light.id)?.left == 100,
          "mudar o LSB de m deixa o h desatualizado e atualizar leva o h a 120; o documento anterior fica intacto")
}

/// DisplayStrings open as Edit View tabs (observed in Glyphs 3.5: a copy at a
/// new path opens with tabs "A" and "hhhmmmnnnnnn", the last one active).
func runDisplayStringChecks() {
    section("DisplayStrings")
    guard let font = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans3.glyphs")) else {
        return check(false, "fixture")
    }
    check(font.displayStrings == ["A", "hhhmmmnnnnnn"], "DisplayStrings lidas do arquivo, na ordem")
    check(font.glyphNames(inText: "hm/a.sc /Adieresis x") == ["h", "m", "a.sc", "Adieresis"]
          && font.glyphNames(inText: "/nada/A") == ["A"],
          "texto da aba: caracteres pelo Unicode, /nome pelo nome, desconhecidos pulados")
    let reread = try? GlyphsFile.parse(data: Data(GlyphsFile.serialize(font).utf8))
    check(reread?.displayStrings == font.displayStrings, "DisplayStrings sobrevivem a salvar")
}

/// Export settings chosen before the destination.
func runExportSettingsChecks() {
    section("Configuração de exportação")
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("export-settings-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let full = ExportSettings(format: .otf, backend: .fontmake, python: "/usr/bin/python3", destination: dir,
                              flavors: [.woff, .woff2])
    check(ExportSettings(stored: full.stored).stored == full.stored && ExportSettings(stored: [:]) == ExportSettings()
          && ExportSettings(stored: ["backend": "auto", "python": ""]).backend == nil,
          "configuração salva e lida de volta (padrão: TTF, backend automático)")
    let nativeVariable = ExportSettings(format: .variable, backend: .native)
    let gone = ExportSettings(destination: dir.appendingPathComponent("sumiu"))
    check(nativeVariable.problem != nil && gone.problem?.contains("não existe") == true && full.problem == nil
          && ExportSettings(format: .ttf, backend: .native).problem == nil
          && ExportSettings(format: .otf, backend: .native).problem == nil,
          "problemas antes de exportar: nativo não faz variável, destino fixo que sumiu")
    // The settings reach the exporter: native TTF into the fixed destination.
    if let font = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans3.glyphs")) {
        let settings = ExportSettings(format: .ttf, backend: .native, destination: dir)
        let result = try? FontExport.export(font: font, savedFile: nil, isModified: true, format: settings.format,
                                            to: settings.destination!, python: settings.python, backend: settings.backend)
        check(result?.backend == .native && result?.files.allSatisfy { $0.deletingLastPathComponent().path == dir.path } == true
              && (result?.files.count ?? 0) > 0,
              "exportar com destino fixo e backend nativo grava na pasta escolhida")
    }
}

/// Automatic component alignment: composites that are aligned follow their
/// base; hand-placed ones (like SixCaps', imported from another editor) stay.
func runComponentAlignmentChecks() {
    section("Alinhamento automático de componentes")
    var aligned = 0, handPlaced = 0
    for url in fixtureFiles() {
        guard let font = try? GlyphsFile.parse(url: url) else { continue }
        for glyph in font.glyphs {
            for layer in glyph.layers where layer.isMasterLayer && layer.paths.isEmpty && layer.components.count > 1 {
                var copy = layer
                if font.alignComponents(in: &copy) { handPlaced += 1 } else { aligned += 1 }
            }
        }
    }
    print("      compostos alinhados: \(aligned), posicionados à mão ou fora da regra: \(handPlaced)")
    guard let font = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans3.glyphs")),
          let a = font.glyphIndex(named: "A"),
          let six = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("SixCaps/SixCaps.glyphs")) else { return }
    // Move A's top anchor up 30 in every master: Adieresis's dieresis follows.
    var edited = font
    for l in edited.glyphs[a].layers.indices {
        for k in edited.glyphs[a].layers[l].anchors.indices where edited.glyphs[a].layers[l].anchors[k].name == "top" {
            edited.glyphs[a].layers[l].anchors[k].y += 30
        }
    }
    let changed = edited.realignComposites(using: ["A"], previous: font)
    let dy = zip(font.glyph(named: "Adieresis")!.layers, edited.glyph(named: "Adieresis")!.layers)
        .map { ($1.components.last!.transform[5] - $0.components.last!.transform[5]) }
    var sixEdited = six
    let sixChanged = sixEdited.realignComposites(using: ["A"], previous: six)
    check(aligned > 0 && changed == ["Adieresis"] && dy.allSatisfy { $0 == 30 } && sixChanged.isEmpty,
          "base muda a âncora: o diaeresis do Adieresis sobe 30 em todos os masters; compostos à mão (SixCaps) não se mexem")
}

/// A format 4 package keeps kerning, the note and feature code in their own files.
func runPackage4Checks() {
    section("Pacote na versão 4 do formato")
    let fm = FileManager.default
    let pkg = fm.temporaryDirectory.appendingPathComponent("p4-\(UUID().uuidString).glyphspackage")
    defer { try? fm.removeItem(at: pkg) }
    try? fm.createDirectory(at: pkg.appendingPathComponent("glyphs"), withIntermediateDirectories: true)
    try? fm.createDirectory(at: pkg.appendingPathComponent("features"), withIntermediateDirectories: true)
    let files: [String: String] = [
        "fontinfo.plist": """
        {
        .appVersion = "4012";
        .formatVersion = 4;
        classes = ({ name = Upper; });
        features = ({ tag = liga; }, { tag = liga; disabled = 1; });
        fontMaster = ({ id = m01; name = Regular; });
        properties = ({ key = familyNames; values = ({ language = dflt; value = "Pacote Quatro"; }); });
        unitsPerEm = 1000;
        versionMajor = 1;
        versionMinor = 0;
        }
        """,
        "order.plist": "(A,V)",
        "glyphs/A.glyph": "{ glyphname = A; layers = ({ layerId = m01; width = 600; }); unicode = 65; }",
        "glyphs/V.glyph": "{ glyphname = V; layers = ({ layerId = m01; width = 600; }); unicode = 86; }",
        "kerning.plist": "{ kerningLTR = { m01 = { A = { V = -40; }; }; }; kerningContext = { }; }",
        "note.md": "Notas da fonte",
        "features/_Languagesystems.fea": "languagesystem DFLT dflt;",
        "features/@Upper.fea": "A V",
        "features/liga.fea": "sub A V by A;",
        "features/liga.2.fea": "sub V A by V;",
        "features/kern.fea": "pos A V -10;",
    ]
    for (path, text) in files { try? text.write(to: pkg.appendingPathComponent(path), atomically: true, encoding: .utf8) }
    guard let font = try? FontFile.read(url: pkg) else { return check(false, "pacote v4 abre") }
    check(font.isReadOnlyFormat && font.familyName == "Pacote Quatro" && font.kerning["m01"]?["A"]?["V"] == -40
          && font.extra["note"]?.text == "Notas da fonte",
          "pacote v4: kerning.plist e note.md lidos, somente leitura")
    check(font.featurePrefixes.map(\.code) == ["languagesystem DFLT dflt;"] && font.classes.first?.code == "A V"
          && font.features.map(\.code) == ["sub A V by A;", "sub V A by V;", "pos A V -10;"]
          && font.features[1].disabled && font.features.last?.tag == "kern",
          "pacote v4: código das features vindo de features/*.fea (nome repetido com .2, não listado no fim)")
}
