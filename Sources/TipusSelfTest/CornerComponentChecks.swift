import Foundation
import TipusCore

/// Corner components (`Fixtures/Corners/CornerTest.glyphs`). The expected
/// outlines are the light master's, as glyphsLib's cornerComponents filter
/// gives them (checked with fontmake: same TTF outlines in all three instances).
func runCornerComponentChecks() {
    section("Corner components (P6)")
    func expect(_ name: String, _ ok: Bool) { check(ok, name) }
    guard let font = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("Corners/CornerTest.glyphs")) else {
        expect("fixture CornerTest", false); return
    }
    let expected = [
        "H (0,50,L) (-20,20,L) (-20,0,L) (50,0,L) (30,0,L) (60,-20,L) (80,-20,L) (80,50,L) (80,700,L) (0,700,L)",
        "I (0,50,L) (-20,20,L) (-20,0,L) (50,0,L) (80,0,L) (80,700,L) (50,700,L) (-20,700,L) (-20,680,L) (0,650,L)",
        "D (0,0,L) (140,0,L) (170,0,O) (185,-1,O) (170,-3,C) (240,4,L) (300,103,O) (360,202,O) (420,301,C) (440,330,L) (460,330,L) (480,295,L) (450,520,O) (377,655,O) (263,691,C) (220,680,L) (220,700,L) (150,700,L) (0,700,L)",
        "E (3,40,L) (-21,24,L) (-20,-6,L) (45,-3,L) (39,-7,L) (104,-4,L) (103,26,L) (77,40,L) (80,700,L) (0,700,L)",
        "O (250,0,C) (392,0,O) (490,135,O) (499,320,C) (520,340,L) (520,360,L) (499,380,L) (490,565,O) (392,700,O) (250,700,C) (100,700,O) (0,550,O) (0,350,C) (0,150,O) (100,0,O)",
    ]
    var got: [String] = []
    for name in ["H", "I", "D", "E", "O"] {
        let layer = font.glyph(named: name)!.layers[0]
        for p in font.pathsApplyingCorners(of: layer) ?? [] {
            got.append(name + " " + p.nodes.map { n in "(\(Int(n.x)),\(Int(n.y)),\(n.type.rawValue.prefix(1)))" }
                .joined(separator: " "))
        }
    }
    for (name, title) in [("H", "retas, alinhado à saída e à entrada"), ("I", "meio e espelhado por escala negativa"),
                          ("D", "curvas cortadas, ponta curva e sem alinhamento"), ("E", "âncoras left/right/origin, componente antes do path"),
                          ("O", "corner no meio de curvas")] {
        expect("corner: \(name), \(title)", got.filter { $0.hasPrefix(name + " ") } == expected.filter { $0.hasPrefix(name + " ") })
    }

    // The component comes before the path in E: the order survives saving.
    let e = font.glyph(named: "E")!.layers[0]
    let reread = try? GlyphsFile.parse(data: Data(GlyphsFile.serialize(font).utf8))
    expect("ordem das shapes (componente antes do path) lida e gravada",
           e.shapeOrder == "CP" && reread?.glyph(named: "E")?.layers[0].shapeOrder == "CP")

    // UFO: hints and shape order in the glyph lib (glyphsLib's keys), the
    // cornerComponents filter in the font lib, all read back.
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("corners-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let ds = dir.appendingPathComponent("CornerTest.designspace")
    let back = (try? FontFile.write(font, to: ds)).flatMap { try? FontFile.read(url: ds) }
    let libText = try? String(contentsOf: dir.appendingPathComponent("CornerTest-Light.ufo/lib.plist"), encoding: .utf8)
    expect("UFO: hints, ordem das shapes e filtro cornerComponents gravados e lidos de volta",
           back?.glyph(named: "H")?.layers.first?.extra["hints"] == font.glyph(named: "H")?.layers.first?.extra["hints"]
           && back?.glyph(named: "E")?.layers.first?.shapeOrder == "CP" && libText?.contains("cornerComponents") == true)

    // Editing: adding on a node (shape index counts the component first in E),
    // replacing, removing; the result matches the file's own corner.
    var edited = font.glyph(named: "E")!.layers[0]
    let original = edited.extra["hints"]
    edited.removeCornerComponents(at: edited.cornerComponents.map { ($0.path, $0.node) })
    let cleared = edited.extra["hints"] == nil && font.pathsApplyingCorners(of: edited) == nil
    edited.addCornerComponent("_corner.serif", path: 0, node: 0)
    edited.addCornerComponent("_corner.anch", path: 0, node: 0)
    let one = edited.cornerComponents
    var h = font.glyph(named: "H")!.layers[0]
    let fileResult = font.pathsApplyingCorners(of: h)
    h.extra["hints"] = nil
    h.addCornerComponent("_corner.serif", path: 0, node: 0)
    h.addCornerComponent("_corner.serif", path: 0, node: 1, alignment: 1)
    expect("editar corners: remover, pôr no nó (índice de shape com componente antes), trocar, mesmo resultado do arquivo",
           cleared && one.count == 1 && one[0].name == "_corner.anch" && one[0].path == 0
           && edited.extra["hints"]?.array?.first?.dict?["origin"]?.array?.compactMap(\.text) == ["1", "0"]
           && font.pathsApplyingCorners(of: h) == fileResult && original != nil)

    // Corners follow their nodes when nodes are deleted or inserted.
    var hLayer = font.glyph(named: "H")!.layers[0]
    let before = hLayer
    hLayer.paths[0].nodes.insert(Node(x: 40, y: 0, type: .line), at: 1)
    hLayer.keepCornerHints(after: before)
    let moved = hLayer.cornerComponents.map { [$0.path, $0.node] }
    var dropped = before
    dropped.paths[0].nodes.remove(at: 1)                      // a corner's node
    dropped.keepCornerHints(after: before)
    expect("hints de corner seguem os nós quando um nó entra antes, e somem com o nó apagado",
           moved == [[0, 0], [0, 2]] && dropped.cornerComponents.map(\.node) == [0])

    // Native export applies them (no open-corner erasing on top).
    let contours = font.quadraticContours(for: font.glyph(named: "H")!, masterID: font.masters[0].id)
    expect("export nativo aplica o corner (10 pontos no H)", contours.first?.count == 10)
}

/// Annotations, point names and node userData in a UFO's glyph lib.
func runUFOAnnotationChecks() {
    guard var font = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("Corners/CornerTest.glyphs")),
          let g = font.glyphIndex(named: "O") else { return }
    let annotations: PlistValue = .array([
        .dict(["pos": .array([.number("100"), .number("200")]), "text": .string("olhar"), "type": .string("Text"),
               "width": .number("120")]),
        .dict(["angle": .number("45"), "pos": .array([.number("50"), .number("60")]), "type": .string("Arrow")]),
    ])
    font.glyphs[g].layers[0].extra["annotations"] = annotations
    let image: PlistValue = .dict([
        "alpha": .number("70"), "angle": .number("10"), "crop": .string("{{0, 0}, {417, 593}}"),
        "imagePath": .string("img/sketch.png"), "locked": .number("1"),
        "pos": .array([.number("10"), .number("20")]), "scale": .array([.number("0.5"), .number("0.5")]),
    ])
    font.glyphs[g].layers[0].extra["backgroundImage"] = image
    func pos(_ x: String, _ y: String) -> PlistValue { .array([.number(x), .number(y)]) }
    let guides: PlistValue = .array([
        .dict(["angle": .number("90"), "pos": pos("100", "0")]),
        .dict(["name": .string("xh"), "pos": pos("0", "500")]),
        .dict(["angle": .number("30"), "locked": .number("1"), "name": .string("diag [1,0,0,1] [#abc]"), "pos": pos("50", "60")]),
    ])
    let masterGuides: PlistValue = .array([.dict(["name": .string("meio"), "pos": pos("0", "250")])])
    font.glyphs[g].layers[0].extra["guides"] = guides
    font.masters[0].extra["guides"] = masterGuides
    font.glyphs[g].layers[0].paths[0].nodes[0].extra = .dict(["name": .string("bottom"), "flag": .number("1")])
    font.glyphs[g].layers[0].paths[0].nodes[1].extra = .dict(["note": .string("alça")])
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("annotations-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let ds = dir.appendingPathComponent("A.designspace")
    let back = (try? FontFile.write(font, to: ds)).flatMap { try? FontFile.read(url: ds) }
    let layer = back?.glyph(named: "O")?.layers.first
    check(layer?.extra["annotations"] == annotations && layer?.extra["backgroundImage"] == image
          && layer?.extra["guides"] == guides && back?.masters.first?.extra["guides"] == masterGuides
          && layer?.paths.first?.nodes[0].extra == font.glyphs[g].layers[0].paths[0].nodes[0].extra
          && layer?.paths.first?.nodes[1].extra == font.glyphs[g].layers[0].paths[0].nodes[1].extra,
          "UFO: guias, anotações, imagem de fundo, nome do ponto e userData de nós gravados como o glyphsLib e lidos de volta")
}

/// DesignSpace parts the model does not read survive reading and saving again.
func runDesignspaceExtrasChecks() {
    guard let font = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("Corners/CornerTest.glyphs")) else { return }
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent("dsextras-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: dir) }
    let a = dir.appendingPathComponent("a/C.designspace"), b = dir.appendingPathComponent("b/C.designspace")
    try? fm.createDirectory(at: a.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? fm.createDirectory(at: b.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard (try? FontFile.write(font, to: a)) != nil, var text = try? String(contentsOf: a, encoding: .utf8) else {
        return check(false, "DesignSpace de teste")
    }
    text = text.replacingOccurrences(of: "format=\"4.1\"", with: "format=\"5.0\"")
    text = text.replacingOccurrences(of: "default=\"100\"/>", with: "default=\"100\">\n      <labels><label uservalue=\"100\" name=\"Light\"/></labels>\n    </axis>")
    text = text.replacingOccurrences(of: "  <instances>", with: "  <labels><label name=\"Mid\"><location><dimension name=\"Weight\" uservalue=\"150\"/></location></label></labels>\n  <instances>")
    text = text.replacingOccurrences(of: "stylename=\"Light\">", with: "stylename=\"Light\" postscriptfontname=\"CornerTest-LightX\"><lib><dict><key>org.example.inst</key><string>yes</string></dict></lib>")
    text = text.replacingOccurrences(of: "</designspace>", with: "<lib><dict><key>org.example.flag</key><true/></dict></lib>\n</designspace>")
    try? text.write(to: a, atomically: true, encoding: .utf8)
    let back: Void? = (try? FontFile.read(url: a)).flatMap { try? FontFile.write($0, to: b) }
    let again = (back != nil ? try? String(contentsOf: b, encoding: .utf8) : nil) ?? ""
    check(again.contains("format=\"5.0\"") && again.contains("<label uservalue=\"100\" name=\"Light\"") && again.contains("name=\"Mid\"")
          && again.contains("postscriptfontname=\"CornerTest-LightX\"") && again.contains("org.example.inst")
          && again.contains("org.example.flag"),
          "DesignSpace: formato, labels, lib e dados das instâncias voltam ao salvar")
}
