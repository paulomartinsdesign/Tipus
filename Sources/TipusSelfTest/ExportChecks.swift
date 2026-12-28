import Foundation
import CoreGraphics
import CoreText
import TipusCore

private func info(style: String, upm: Int = 1000, ascender: Double = 800, descender: Double = -200) -> ExportInfo {
    var font = FontDocument(familyName: "My Font", unitsPerEm: upm, versionMajor: 2, versionMinor: 5,
                            masters: [], glyphs: [])
    let master = FontMaster(id: "m", name: style, ascender: ascender, capHeight: 700,
                            descender: descender, xHeight: 500)
    font.masters = [master]
    return ExportInfo(font: font, master: master)
}

private func names(_ i: ExportInfo) -> [UInt16: String] {
    Dictionary(uniqueKeysWithValues: i.nameRecords.map { ($0.id, $0.text) })
}

/// Names, style linking, metrics and the exported TTF's naming tables (P1.2).
func runExportChecks() {
    section("Export: nomes, estilo e métricas")

    let regular = names(info(style: "Regular"))
    check(regular[1] == "My Font" && regular[2] == "Regular" && regular[16] == nil && regular[17] == nil,
          "Regular: IDs 1/2 sem 16/17")
    check(regular[4] == "My Font Regular" && regular[6] == "MyFont-Regular" && regular[5] == "Version 2.005",
          "Regular: full name, PostScript name, versão")
    check(regular[3] == "2.005;NONE;MyFont-Regular", "unique ID (3)")

    let boldItalic = info(style: "Bold Italic")
    check(names(boldItalic)[2] == "Bold Italic" && boldItalic.isBold && boldItalic.isItalic
            && boldItalic.weightClass == 700, "Bold Italic: RIBBI, peso 700")
    let light = names(info(style: "Light"))
    check(light[1] == "My Font Light" && light[2] == "Regular" && light[16] == "My Font" && light[17] == "Light",
          "Light: família 'My Font Light' + IDs 16/17")
    let lightItalic = names(info(style: "Light Italic"))
    check(lightItalic[1] == "My Font Light" && lightItalic[2] == "Italic" && lightItalic[17] == "Light Italic",
          "Light Italic: liga como Italic de 'My Font Light'")
    let semi = info(style: "SemiBold Condensed")
    check(semi.weightClass == 600 && semi.widthClass == 3 && !semi.isBold, "SemiBold Condensed: peso 600, largura 3")

    let tight = info(style: "Regular", ascender: 750, descender: -250)
    check(tight.typoLineGap == 200 && tight.hheaAscender == 950 && tight.winAscent == 950 && tight.winDescent == 250,
          "métricas verticais: lineGap = 1.2 em − (asc − desc)")
    let loose = info(style: "Regular", ascender: 900, descender: -300)
    check(loose.typoLineGap == 0 && loose.hheaAscender == 900, "lineGap nunca negativo")

    section("Export: TTF (.notdef, nomes, glyph order)")
    do {
        let url = fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans3.glyphs")
        let font = try GlyphsFile.parse(url: url)
        let data = try TTFExporter.data(for: font)
        guard let cgFont = CGDataProvider(data: data as CFData).flatMap({ CGFont($0) }) else {
            check(false, "TTF do UnitTestSans3 não carregou")
            return
        }
        let ct = CTFontCreateWithGraphicsFont(cgFont, 100, nil, nil)
        check(CTFontCopyFamilyName(ct) as String == "Glyphs Unit Test Sans", "CoreText: família tipográfica (16)")
        check(CTFontCopyName(ct, kCTFontStyleNameKey) as String? == "Light", "CoreText: estilo (17) = Light")
        check(cgFont.postScriptName as String? == "GlyphsUnitTestSans-Light", "PostScript name com estilo")

        let exported = font.glyphs.filter(\.export).map(\.name)
        let gNames = (0..<cgFont.numberOfGlyphs).map { cgFont.name(for: CGGlyph($0)) as String? ?? "" }
        check(gNames == [".notdef"] + exported, "post v2: nomes na ordem da fonte, .notdef primeiro")
        let notdef = CTFontCreatePathForGlyph(ct, 0, nil)
        check(notdef.map { !$0.boundingBox.isEmpty } ?? false, ".notdef gerado tem contorno")
    } catch {
        check(false, "export do UnitTestSans3 lançou erro: \(error)")
    }

    // Outer contours must run clockwise, whatever direction the source uses:
    // Quantico is drawn the PostScript way, Six Caps the TrueType way (and its
    // "Q" has a reversed outer contour in the source).
    for (path, glyphs) in [("Quantico/Quantico-Regular.glyphs", "OHA"), ("SixCaps/SixCaps.glyphs", "OHQ")] {
        guard let font = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent(path)),
              let data = try? TTFExporter.data(for: font) else {
            check(false, "\(path): export falhou")
            continue
        }
        let areas = glyphs.unicodeScalars.map { glyphPathArea(fontData: data, character: UniChar($0.value)) ?? 0 }
        check(areas.allSatisfy { $0 < 0 }, "\(path): contornos horários em \(glyphs)")
    }
}

/// Signed area of a glyph's control polygon as CoreText draws it (negative = clockwise).
func glyphPathArea(fontData: Data, character: UniChar) -> Double? {
    guard let cgFont = CGDataProvider(data: fontData as CFData).flatMap({ CGFont($0) }) else { return nil }
    let ctFont = CTFontCreateWithGraphicsFont(cgFont, 1000, nil, nil)
    var chars = [character]
    var glyphs: [CGGlyph] = [0]
    guard CTFontGetGlyphsForCharacters(ctFont, &chars, &glyphs, 1),
          let path = CTFontCreatePathForGlyph(ctFont, glyphs[0], nil) else { return nil }
    var area = 0.0
    var contour: [CGPoint] = []
    func closeContour() {
        for i in contour.indices {
            let a = contour[i], b = contour[(i + 1) % contour.count]
            area += Double(a.x * b.y - b.x * a.y) / 2
        }
        contour.removeAll()
    }
    path.applyWithBlock { element in
        let e = element.pointee
        switch e.type {
        case .moveToPoint: closeContour(); contour.append(e.points[0])
        case .addLineToPoint: contour.append(e.points[0])
        case .addQuadCurveToPoint: contour += [e.points[0], e.points[1]]
        case .addCurveToPoint: contour += [e.points[0], e.points[1], e.points[2]]
        default: break
        }
    }
    closeContour()
    return area
}
