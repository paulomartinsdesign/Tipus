import Foundation
import TipusCore

/// Saving back to UFO and DesignSpace without losing what was read (P8).
func runUFOSaveChecks() {
    section("Salvar em UFO/DesignSpace (P8)")
    func expect(_ name: String, _ ok: Bool) { check(ok, name) }
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent("ufosave-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: dir) }
    let a = dir.appendingPathComponent("A.ufo"), b = dir.appendingPathComponent("B.ufo")
    let font = SampleFont.make()
    guard (try? FontFile.write(font, to: a)) != nil else { return expect("gravar UFO", false) }

    // Data only a UFO has: a fontinfo key, a lib key, a plain group, a glyph lib, a layer, a data file.
    func patch(_ name: String, _ body: (inout [String: Any]) -> Void) {
        let url = a.appendingPathComponent(name)
        var d = (try? PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)) as? [String: Any] ?? [:]
        body(&d)
        try? PropertyListSerialization.data(fromPropertyList: d, format: .xml, options: 0).write(to: url)
    }
    patch("fontinfo.plist") { $0["openTypeNameDesigner"] = "Fulana"; $0["guidelines"] = [["x": 10, "name": "g"]] }
    patch("lib.plist") { $0["org.example.flag"] = true }
    patch("groups.plist") { $0["vowels"] = ["A", "E"] }
    let contents = (try? PropertyListSerialization.propertyList(from: Data(contentsOf: a.appendingPathComponent("glyphs/contents.plist")),
                                                                format: nil)) as? [String: String] ?? [:]
    if let file = contents["A"] {
        let glif = a.appendingPathComponent("glyphs").appendingPathComponent(file)
        let text = (try? String(contentsOf: glif, encoding: .utf8)) ?? ""
        try? text.replacingOccurrences(of: "</glyph>", with: "  <lib>\n<dict><key>public.markColor</key><string>1,0,0,1</string></dict>\n  </lib>\n</glyph>")
            .write(to: glif, atomically: true, encoding: .utf8)
        try? fm.createDirectory(at: a.appendingPathComponent("glyphs.background"), withIntermediateDirectories: true)
        let backgroundText = ((try? String(contentsOf: glif, encoding: .utf8)) ?? "")
            .replacingOccurrences(of: "</glyph>", with: "  <note>só no fundo</note>\n</glyph>")
        try? backgroundText.write(to: a.appendingPathComponent("glyphs.background").appendingPathComponent(file),
                                  atomically: true, encoding: .utf8)
        try? PropertyListSerialization.data(fromPropertyList: ["A": file], format: .xml, options: 0)
            .write(to: a.appendingPathComponent("glyphs.background/contents.plist"))
        try? PropertyListSerialization.data(fromPropertyList: [["public.default", "glyphs"], ["public.background", "glyphs.background"]],
                                            format: .xml, options: 0).write(to: a.appendingPathComponent("layercontents.plist"))
    }
    try? fm.createDirectory(at: a.appendingPathComponent("data"), withIntermediateDirectories: true)
    try? Data("x".utf8).write(to: a.appendingPathComponent("data/note.txt"))

    // Through a .glyphs file and back, then saved over the same UFO.
    let glyphs = dir.appendingPathComponent("A.glyphs")
    guard let read = try? FontFile.read(url: a), (try? FontFile.write(read, to: glyphs)) != nil,
          let again = try? FontFile.read(url: glyphs), (try? FontFile.write(again, to: b)) != nil,
          (try? FontFile.write(read, to: a)) != nil else { return expect("ler e salvar", false) }
    func plist(_ url: URL, _ name: String) -> [String: Any] {
        (try? PropertyListSerialization.propertyList(from: Data(contentsOf: url.appendingPathComponent(name)), format: nil)) as? [String: Any] ?? [:]
    }
    for (label, url) in [("via .glyphs", b), ("por cima do mesmo UFO", a)] {
        let info = plist(url, "fontinfo.plist"), lib = plist(url, "lib.plist"), groups = plist(url, "groups.plist")
        expect("\(label): fontinfo, lib e grupos voltam",
               info["openTypeNameDesigner"] as? String == "Fulana" && (info["guidelines"] as? [Any])?.count == 1
               && lib["org.example.flag"] as? Bool == true && groups["vowels"] as? [String] == ["A", "E"])
        let reread = try? UFOFormat.read(url: url)
        let file = (plist(url.appendingPathComponent("glyphs"), "contents.plist")["A"] as? String) ?? ""
        let glif = (try? String(contentsOf: url.appendingPathComponent("glyphs").appendingPathComponent(file), encoding: .utf8)) ?? ""
        let a = reread?.glyphs.first { $0.name == "A" }
        expect("\(label): lib do glifo e camada de fundo voltam (o fundo como fundo da camada, como no glyphsLib)",
               glif.contains("public.markColor") && UFOFormat.layerNames(url: url) == ["public.background"]
               && a?.layers.count == 1 && a?.layers.first?.background?.paths.isEmpty == false
               && a?.layers.first?.background?.paths == a?.layers.first?.paths)
        let layerFolders = (try? PropertyListSerialization.propertyList(
            from: Data(contentsOf: url.appendingPathComponent("layercontents.plist")), format: nil)) as? [[String]] ?? []
        let backgroundFolder = layerFolders.first { $0.first == "public.background" }?.last ?? ""
        let backgroundFile = (plist(url.appendingPathComponent(backgroundFolder), "contents.plist")["A"] as? String) ?? ""
        let backgroundGlif = (try? String(contentsOf: url.appendingPathComponent(backgroundFolder).appendingPathComponent(backgroundFile),
                                          encoding: .utf8)) ?? ""
        expect("\(label): a nota da camada de fundo volta só no fundo",
               backgroundGlif.contains("<note>só no fundo</note>") && !glif.contains("só no fundo"))
    }
    expect("pasta data do UFO fica ao salvar por cima", fm.fileExists(atPath: a.appendingPathComponent("data/note.txt").path))

    var two = font
    two.masters.append(FontMaster(id: "m2", name: "Bold", ascender: 800, capHeight: 700, descender: -200, xHeight: 500))
    expect("UFO recusa fonte com dois masters", (try? FontFile.write(two, to: dir.appendingPathComponent("Two.ufo"))) == nil)
}

/// Glyphs data in GLIF libs, with glyphsLib's keys (P8).
func runGlyphLibChecks() {
    section("Lib dos glifos no UFO (P8)")
    func expect(_ name: String, _ ok: Bool) { check(ok, name) }
    guard let font = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans3.glyphs")),
          let master = font.masters.first else { return expect("fixture", false) }
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("glyphlib-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("U.ufo")
    guard (try? UFOFormat.write(font, masterID: master.id, to: url)) != nil else { return expect("gravar", false) }
    let contents = (try? PropertyListSerialization.propertyList(from: Data(contentsOf: url.appendingPathComponent("glyphs/contents.plist")),
                                                                format: nil)) as? [String: String] ?? [:]
    func glif(_ name: String) -> String {
        contents[name].flatMap { try? String(contentsOf: url.appendingPathComponent("glyphs").appendingPathComponent($0), encoding: .utf8) } ?? ""
    }
    // Values glyphsLib 6.16.2 writes for the same file.
    expect("cor, metrics keys e Export como o glyphsLib",
           glif("A").contains("<string>0.471,0.863,0.078,0.016</string>")
           && glif("a").contains("com.schriftgestaltung.Glyphs.glyph.rightMetricsKey</key>\n\t<string>m</string>")
           && glif("_part.shoulder").contains("com.schriftgestaltung.Glyphs.Export</key>\n\t<false/>")
           && glif("_part.shoulder").contains("com.schriftgestaltung.smartComponentAxes"))
    expect("smart components decompostos levam seus valores e ComponentInfo",
           glif("h").contains("componentsSmartComponentValues") && glif("h").contains("com.schriftgestaltung.Glyphs.ComponentInfo"))
    let back = try? UFOFormat.read(url: url)
    let a = back?.glyphs.first { $0.name == "a" }, shoulder = back?.glyphs.first { $0.name == "_part.shoulder" }
    expect("ler devolve metrics keys, cor, Export e eixos ao modelo",
           a?.metricsKeys.right == "m" && back?.glyphs.first { $0.name == "A" }?.extra["color"] != nil
           && shoulder?.export == false && shoulder?.smartAxes.count == font.glyphs.first { $0.name == "_part.shoulder" }?.smartAxes.count)
}
