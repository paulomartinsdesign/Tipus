import CoreText
import Foundation
import TipusCore

/// Glyphs with several code points (P8).
func runUnicodesChecks() {
    section("Vários Unicodes por glifo (P8)")
    func expect(_ name: String, _ ok: Bool) { check(ok, name) }
    guard let six = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("SixCaps/SixCaps.glyphs")),
          let unit = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans.glyphs")) else {
        return expect("fixtures", false)
    }
    let mu = six.glyphs.first { $0.unicode == 181 }
    expect("Glyphs 3: lista de códigos lida", mu?.unicodes == [181, 956])
    expect("Glyphs 2: códigos separados por vírgula lidos", unit.glyphs.first { $0.unicode == 0x49 }?.unicodes == [0x49, 0x69])

    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("unicodes-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let glyphsURL = dir.appendingPathComponent("Unit.glyphs")
    let resaved = (try? GlyphsFile.write(unit, to: glyphsURL)).flatMap { try? GlyphsFile.parse(url: glyphsURL) }
    expect("salvar como Glyphs 3 mantém os dois códigos", resaved?.glyphs.first { $0.unicode == 0x49 }?.unicodes == [0x49, 0x69])

    let ufo = dir.appendingPathComponent("Six.ufo")
    let back = (try? UFOFormat.write(six, masterID: six.masters[0].id, to: ufo)).flatMap { _ in try? UFOFormat.read(url: ufo) }
    expect("UFO grava e lê vários <unicode>", back?.glyphs.first { $0.unicode == 181 }?.unicodes == [181, 956])

    var edited = six.glyphs.first { $0.unicode == 181 }!
    edited.unicodes = [956, 956]
    expect("repetidos somem e um só código não fica na lista", edited.unicodes == [956] && edited.extra["unicode"] == nil)

    if let python = ScriptRunner.findPython() {
        let code = """
        from GlyphsApp import Glyphs
        g = Glyphs.font.glyphs["I"]
        print(g.unicodes)
        g.unicodes = ["0049", "0130"]
        """
        let result = try? ScriptRunner.run(code: code, font: unit, python: python)
        expect("scripts leem e gravam unicodes",
               result?.output.contains("['0049', '0069']") == true
               && result?.font?.glyphs.first { $0.name == "I" }?.unicodes == [0x49, 0x130])
    }

    // Both code points reach the same glyph in the native TTF.
    guard let data = try? TTFExporter.data(for: six, masterID: six.masters[0].id),
          let provider = CGDataProvider(data: data as CFData), let cg = CGFont(provider) else {
        return expect("TTF nativo", false)
    }
    let font = CTFontCreateWithGraphicsFont(cg, 12, nil, nil)
    var chars: [UniChar] = [181, 956]
    var glyphs: [CGGlyph] = [0, 0]
    CTFontGetGlyphsForCharacters(font, &chars, &glyphs, 2)
    expect("cmap do TTF nativo leva os dois códigos ao mesmo glifo", glyphs[0] != 0 && glyphs[0] == glyphs[1])
}
