import Foundation
import CoreGraphics
import CoreText
import TipusCore

ScriptHelper.runIfRequested()

var failures = 0
var checks = 0

func check(_ condition: Bool, _ name: String) {
    checks += 1
    if condition {
        print("  ok  \(name)")
    } else {
        failures += 1
        print("FAIL  \(name)")
    }
}

func section(_ title: String) {
    print("\n\(title)")
}

section("Modelo e parser .glyphs")
do {
    let original = SampleFont.make()
    let text = GlyphsFile.serialize(original)
    check(text.contains("familyName"), "serialização contém familyName")
    check(text.contains("shapes"), "serialização usa shapes (Glyphs 3)")

    let parsed = try GlyphsFile.parse(data: Data(text.utf8))
    check(parsed.familyName == original.familyName, "familyName preservado")
    check(parsed.unitsPerEm == original.unitsPerEm, "unitsPerEm preservado")
    check(parsed.masters.count == 1, "um master")
    check(parsed.glyphs.map(\.name) == original.glyphs.map(\.name), "ordem/nomes dos glifos")

    let a = parsed.glyph(named: "A")
    check(a?.unicode == 0x41, "unicode de A")
    check(a?.layers.first?.paths.count == 2, "A tem 2 contornos")
    check(a?.layers.first?.paths.first?.nodes.count == 8, "A tem 8 nós no contorno externo")
    check(a?.layers.first?.anchors.count == 2, "A tem 2 âncoras")
} catch {
    failures += 1
    print("FAIL  parser lançou erro: \(error)")
}

section("Parser no formato Glyphs 2 (paths/components)")
do {
    let text = """
    {
    familyName = "Test Font";
    unitsPerEm = 1000;
    fontMaster = ( { id = "m01"; name = Regular; ascender = 800; capHeight = 700; descender = -200; xHeight = 500; } );
    glyphs = (
        {
            glyphname = A;
            unicode = 0041;
            layers = (
                {
                    layerId = "m01";
                    width = 600;
                    paths = ( { closed = 1; nodes = ( "0 0 LINE", "300 700 LINE", "600 0 LINE" ); } );
                }
            );
        }
    );
    }
    """
    let font = try GlyphsFile.parse(data: Data(text.utf8))
    check(font.familyName == "Test Font", "familyName")
    check(font.glyphs.count == 1, "um glifo")
    check(font.glyphs[0].layers[0].paths[0].nodes.count == 3, "três nós")
    check(font.glyphs[0].layers[0].paths[0].closed, "contorno fechado")
} catch {
    failures += 1
    print("FAIL  parser v2 lançou erro: \(error)")
}

section("cu2qu (cúbica → quadrática)")
runCu2QuChecks()

section("Contornos quadráticos")
let quadFont = SampleFont.make()
let contoursO = quadFont.quadraticContours(for: quadFont.glyph(named: "O")!, masterID: "master-1")
check(contoursO.count == 2, "O tem 2 contornos")
check(contoursO.allSatisfy { $0.contains { !$0.onCurve } }, "O tem pontos off-curve")
check(contoursO[0].count < 40, "O sem achatamento (\(contoursO[0].count) pontos no contorno externo)")
check(quadFont.quadraticContours(for: quadFont.glyph(named: "space")!, masterID: "master-1").isEmpty,
      "space sem contornos")

section("Exportação TTF")
do {
    let font = SampleFont.make()
    let data = try TTFExporter.data(for: font)
    let glyphsURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("tipus-sample.glyphs")
    try GlyphsFile.write(font, to: glyphsURL)
    print("      arquivo: \(glyphsURL.path)")
    let ttfURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("tipus-sample.ttf")
    try data.write(to: ttfURL)
    print("      arquivo: \(ttfURL.path)")
    check(data.count > 1000, "arquivo gerado (\(data.count) bytes)")
    check(Array(data.prefix(4)) == [0x00, 0x01, 0x00, 0x00], "sfnt version TrueType")

    guard let provider = CGDataProvider(data: data as CFData),
          let cgFont = CGFont(provider) else {
        failures += 1
        print("FAIL  CoreGraphics não carregou a fonte")
        exit(1)
    }
    check(cgFont.numberOfGlyphs == font.glyphs.count + 1, "numGlyphs = \(cgFont.numberOfGlyphs)")
    check(cgFont.unitsPerEm == font.unitsPerEm, "unitsPerEm = \(cgFont.unitsPerEm)")
    let expectedPostScriptName = font.familyName.replacingOccurrences(of: " ", with: "")
        + "-" + font.masters[0].name.replacingOccurrences(of: " ", with: "")
    check(cgFont.postScriptName as String? == expectedPostScriptName,
          "PostScript name \(cgFont.postScriptName as String? ?? "?")")

    let ctFont = CTFontCreateWithGraphicsFont(cgFont, 24, nil, nil)
    var characters: [UniChar] = [0x41]
    var glyphs: [CGGlyph] = [0]
    let mapped = CTFontGetGlyphsForCharacters(ctFont, &characters, &glyphs, 1)
    check(mapped && glyphs[0] != 0, "cmap mapeia 'A' para um glifo")

    let elementsO = pathElementCounts(fontData: data, character: 0x4F)
    check((elementsO?.quads ?? 0) > 0 && (elementsO?.lines ?? 99) <= 2,
          "CoreText vê curvas quadráticas no O (\(elementsO?.quads ?? 0) quad, \(elementsO?.lines ?? 0) retas)")

    // Round-trip: exportar, reparsear e exportar de novo.
    let reparsed = try GlyphsFile.parse(data: Data(GlyphsFile.serialize(font).utf8))
    let reExported = try TTFExporter.data(for: reparsed)
    check(exportedSameStructure(data, reExported), "exportação determinística após round-trip")
} catch {
    failures += 1
    print("FAIL  exportação lançou erro: \(error)")
}

runFormatV3Checks()
runExportChecks()
runFontmakeChecks()
runInterpolationChecks()
runEditableInstanceChecks()
runFontEditingChecks()
runMetricsChecks()
runGlyphDataChecks()
runFeatureChecks()
runPathChecks()
runFilterChecks()
runFormatChecks()
runCompiledFontChecks()
runScriptChecks()
runPluginChecks()
runToolPluginChecks()
runExportParameterChecks()
runNewProjectChecks()
runEditorKerningChecks()
runKerningGroupChecks()
runGlyphInfoChecks()
runCornerComponentChecks()
runUFOAnnotationChecks()
runDesignspaceExtrasChecks()
runFormatVersionChecks()
runLegacySaveChecks()
runLegacyMetadataConversionChecks()
runReferenceMetricsChecks()
runDisplayStringChecks()
runEditLineChecks()
runRTLEditLineChecks()
runTextSelectionChecks()
runSpacingShortcutChecks()
runKerningToolsChecks()
runKerningLockChecks()
runGlyphSearchChecks()
runBackgroundChecks()
runHintChecks()
runTrueTypeHintChecks()
runComponentEditingChecks()
runAnchorEditingChecks()
runShapeClipChecks()
runGuideChecks()
runNodeMovingChecks()
runDuplicateGlyphChecks()
runTransformSelectionChecks()
runMakeNodeFirstChecks()
runAlignChecks()
runPenChecks()
runDeleteNodeChecks()
runColorPaletteChecks()
runGradientChecks()
runWOFFChecks()
runExportOptionChecks()
runPaletteEditChecks()
runFontPropertyChecks()
runCustomParameterChecks()
runMasterMetricsEditChecks()
runMasterInstanceParameterChecks()
runItalicAngleChecks()
runAlignmentZoneChecks()
runStemChecks()
runCompatibilityMarkChecks()
runDesignspaceAxisChecks()
runCcmpOrdnChecks()
runExportSettingsChecks()
runComponentAlignmentChecks()
runLigatureAlignmentChecks()
runPackage4Checks()
runOutdatedMetricsChecks()
runMeasureChecks()
runOpenCornerChecks()
runSmartEditingChecks()
runAxisMapChecks()
runUnicodesChecks()
runUFOSaveChecks()
runAuditChecks()
runBracketDesignspaceChecks()
runGlyphLibChecks()

section("Fixtures (Fixtures/)")
runCFFChecks()
runEOTChecks()
runFontSettingsChecks()
runGlyphViewOrderChecks()
runPropertyTranslationChecks()
runProductionNameFeatureChecks()
runCornerScaleChecks()
runNudgeChecks()
runSegmentDragChecks()
runInsertNodeChecks()
runOrthogonalHandleChecks()
runFixtureChecks()

func exportedSameStructure(_ a: Data, _ b: Data) -> Bool {
    // Timestamps differ; compare size and table directory tags.
    guard a.count == b.count else { return false }
    let tagsA = tableTags(a)
    let tagsB = tableTags(b)
    return tagsA == tagsB && !tagsA.isEmpty
}

func tableTags(_ data: Data) -> [String] {
    guard data.count >= 12 else { return [] }
    let count = Int(data[4]) << 8 | Int(data[5])
    var tags: [String] = []
    for i in 0..<count {
        let offset = 12 + i * 16
        guard offset + 4 <= data.count else { break }
        tags.append(String(bytes: data[offset..<(offset + 4)], encoding: .ascii) ?? "")
    }
    return tags
}

print("\n\(checks - failures)/\(checks) verificações passaram")
exit(failures == 0 ? 0 : 1)
