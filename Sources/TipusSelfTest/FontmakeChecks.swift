import Foundation
import CoreGraphics
import CoreText
import TipusCore

private func tempFolder(_ name: String) -> URL {
    let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("tipus-\(name)")
    try? FileManager.default.removeItem(at: url)
    return url
}

private func loads(_ url: URL) -> CGFont? {
    guard let data = try? Data(contentsOf: url) else { return nil }
    return CGDataProvider(data: data as CFData).flatMap { CGFont($0) }
}

/// Export pipeline (P1.4): fontmake arguments, fallback to the native writer,
/// and real fontmake runs when a Python with fontmake is found.
func runFontmakeChecks() {
    section("Export: fontmake e fallback")
    let source = URL(fileURLWithPath: "/fonts/Test.glyphs")
    let out = URL(fileURLWithPath: "/tmp/out")
    let ttf = FontmakeExporter.arguments(source: source, format: .ttf, outputDir: out,
                                         interpolate: true, keepDirection: true, pathops: true)
    check(ttf == ["-m", "fontmake", "-g", "/fonts/Test.glyphs", "-o", "ttf", "--output-dir", "/tmp/out",
                  "-i", "--keep-direction", "--overlaps-backend", "pathops"], "argumentos fontmake (TTF)")
    let variable = FontmakeExporter.arguments(source: source, format: .variable, outputDir: out,
                                              interpolate: true, keepDirection: false, pathops: false)
    check(!variable.contains("-i") && variable.contains("variable"), "argumentos fontmake (variável, sem -i)")

    guard let quantico = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("Quantico/Quantico-Regular.glyphs")),
          let sixCaps = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("SixCaps/SixCaps.glyphs")),
          let unitTest = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans3.glyphs"))
    else {
        check(false, "fixtures do export não carregaram")
        return
    }
    check(sixCaps.isDrawnInTrueTypeDirection && !quantico.isDrawnInTrueTypeDirection,
          "direção detectada: SixCaps TrueType, Quantico PostScript (→ --keep-direction)")

    do {
        let folder = tempFolder("export-native")
        let result = try FontExport.export(font: unitTest, savedFile: nil, isModified: false, format: .ttf,
                                           to: folder, fontmake: nil)
        let instanceNames = unitTest.instances.filter(\.active)
            .map { "GlyphsUnitTestSans-\($0.name.replacingOccurrences(of: " ", with: "")).ttf" }
        check(result.backend == .native && result.files.map(\.lastPathComponent) == instanceNames
                && result.files.allSatisfy { loads($0) != nil },
              "sem fontmake: TTF nativo, um por instância (\(result.files.count))")
        check(result.notes.contains { $0.contains("fontmake não foi encontrado") }, "sem fontmake: aviso do fallback")
    } catch {
        check(false, "fallback nativo lançou erro: \(error)")
    }
    let otfWithout = Result { try FontExport.export(font: quantico, savedFile: nil, isModified: false, format: .otf,
                                                    to: tempFolder("export-otf-none"), fontmake: nil) }
    if case .success(let result) = otfWithout {
        check(result.backend == .native && result.files.allSatisfy { $0.pathExtension == "otf" },
              "sem fontmake: OTF nativo (CFF), um por instância (\(result.files.count))")
    } else {
        check(false, "sem fontmake: OTF nativo deveria funcionar")
    }
    let variableWithout = Result { try FontExport.export(font: quantico, savedFile: nil, isModified: false, format: .variable,
                                                         to: tempFolder("export-var-none"), fontmake: nil) }
    if case .failure(FontExportError.needsFontmake) = variableWithout {
        check(true, "sem fontmake: variável dá erro claro")
    } else {
        check(false, "sem fontmake: variável deveria falhar")
    }

    // A Python without fontmake: the run fails and the native writer takes over.
    let broken = FontmakeExporter(python: URL(fileURLWithPath: "/usr/bin/false"))
    if let result = try? FontExport.export(font: quantico, savedFile: nil, isModified: false, format: .ttf,
                                           to: tempFolder("export-broken"), fontmake: broken) {
        check(result.backend == .native && result.notes.contains { $0.contains("fontmake falhou") },
              "fontmake com erro: fallback nativo com aviso")
    } else {
        check(false, "fontmake com erro: fallback não aconteceu")
    }

    guard let fontmake = FontmakeExporter.find() else {
        print("      fontmake não encontrado; integração pulada (veja README, ambiente Python)")
        return
    }
    print("      fontmake: \(fontmake.python.path)")
    do {
        let saved = fixturesURL.appendingPathComponent("Quantico/Quantico-Regular.glyphs")
        let result = try FontExport.export(font: quantico, savedFile: saved, isModified: false, format: .ttf,
                                           to: tempFolder("export-fontmake-ttf"), fontmake: fontmake)
        check(result.backend == .fontmake && result.files.map(\.lastPathComponent) == ["Quantico-Regular.ttf"]
                && result.files.allSatisfy { loads($0) != nil }, "fontmake: Quantico TTF carrega no CoreGraphics")

        let otf = try FontExport.export(font: sixCaps, savedFile: nil, isModified: false, format: .otf,
                                        to: tempFolder("export-fontmake-otf"), fontmake: fontmake)
        let otfData = try Data(contentsOf: otf.files[0])
        check(otf.backend == .fontmake && Array(otfData.prefix(4)) == Array("OTTO".utf8),
              "fontmake: SixCaps OTF (CFF) a partir de edições não salvas")

        // Variable fonts need the masters' axis locations, which only the original
        // file has (Tipus does not model axes until P2).
        let vf = try FontExport.export(font: unitTest,
                                       savedFile: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans3.glyphs"),
                                       isModified: false, format: .variable,
                                       to: tempFolder("export-fontmake-vf"), fontmake: fontmake)
        let axes = vf.files.first.flatMap(loads).flatMap { $0.variationAxes as? [Any] } ?? []
        check(vf.backend == .fontmake && !axes.isEmpty, "fontmake: UnitTestSans variável com \(axes.count) eixo(s)")

        // From unsaved edits the app writes its own copy; axes and custom parameters
        // must survive it.
        var edited = unitTest
        edited.glyphs[0].layers[0].width += 2
        let editedVF = try FontExport.export(font: edited, savedFile: nil, isModified: true, format: .variable,
                                             to: tempFolder("export-fontmake-vf-edited"), fontmake: fontmake)
        let editedAxes = editedVF.files.first.flatMap(loads).flatMap { $0.variationAxes as? [Any] } ?? []
        check(!editedAxes.isEmpty, "fontmake: variável a partir de edições (eixos preservados)")

        let fromEdits = try FontExport.export(font: quantico, savedFile: nil, isModified: true, format: .ttf,
                                              to: tempFolder("export-fontmake-edits"), fontmake: fontmake)
        let ascender = fromEdits.files.first.flatMap(loads).map { CTFontGetAscent(CTFontCreateWithGraphicsFont($0, 1000, nil, nil)) }
        check(ascender.map { abs($0 - 1063) < 1 } ?? false,
              "fontmake: custom parameters do Quantico (ascender 1063) a partir de edições")

        // A Glyphs filter ufo2ft does not know (Round Corner) is applied here
        // before fontmake builds that instance.
        var filtered = unitTest
        var params = filtered.instances[0].extra["customParameters"]?.array ?? []
        params.append(.dict(["name": .string("Filter"), "value": .string("RoundCorner;15")]))
        filtered.instances[0].extra["customParameters"] = .array(params)
        let style = filtered.instances[0].name
        let rounded = try FontExport.export(font: filtered, savedFile: nil, isModified: true, format: .ttf,
                                            to: tempFolder("export-fontmake-filter"), fontmake: fontmake)
        let plain = try FontExport.export(font: unitTest, savedFile: nil, isModified: true, format: .ttf,
                                          to: tempFolder("export-fontmake-plain"), fontmake: fontmake)
        func counts(_ r: ExportResult) -> (quads: Int, lines: Int)? {
            r.files.first { $0.lastPathComponent.hasSuffix("-\(style).ttf") }
                .flatMap { try? Data(contentsOf: $0) }.flatMap { pathElementCounts(fontData: $0, character: 0x41) }
        }
        let a = counts(rounded), b = counts(plain)
        check(rounded.files.count == plain.files.count && a != nil && b != nil && a!.quads > b!.quads,
              "fontmake: filtro Round Corner da instância aplicado (\(b?.quads ?? -1) → \(a?.quads ?? -1) curvas no A)")
    } catch {
        check(false, "fontmake lançou erro: \(error.localizedDescription)")
    }
}
