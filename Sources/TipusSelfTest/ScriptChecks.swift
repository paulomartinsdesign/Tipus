import Foundation
import TipusCore

/// Python scripting with the GlyphsApp module (P9.1).
func runScriptChecks() {
    section("Scripts Python (P9.1)")
    guard let python = ScriptRunner.findPython() else {
        print("  (sem Python: checagens de script puladas)")
        return
    }
    guard let font = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans3.glyphs")) else {
        check(false, "fixture para scripts")
        return
    }
    func run(_ code: String, _ context: ScriptContext = ScriptContext()) -> ScriptResult? {
        do { return try ScriptRunner.run(code: code, font: font, context: context, python: python) } catch {
            check(false, "script não rodou: \(error)")
            return nil
        }
    }

    let bridge = run("""
    import TipusApp, GlyphsApp
    from TipusApp import Tipus
    from GlyphsApp import Glyphs
    assert TipusApp is GlyphsApp and Tipus is Glyphs
    assert Tipus.font is Glyphs.font
    Tipus.font.familyName = "Tipus Example"
    assert Glyphs.font.familyName == "Tipus Example"
    """)
    check(bridge?.font?.familyName == "Tipus Example", "TipusApp and compatible scripts share one editable document")
    let env = ProductIdentity.environment(["GLYPHSSTUDIO_PYTHON": "old", "TIPUS_PYTHON": "new",
                                           "GLYPHSSTUDIO_SNAPSHOT": "test"])
    check(env["TIPUS_PYTHON"] == "new" && env["TIPUS_SNAPSHOT"] == "test", "Tipus environment wins over legacy aliases")
    do {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        let base = temp.appendingPathComponent("Tipus")
        let old = temp.appendingPathComponent("GlyphsStudio/Plugins")
        let current = base.appendingPathComponent("Plugins")
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        check(PluginLoader.directory(for: .plugins, in: base).path == old.path &&
              PluginLoader.directory(for: .scripts, in: base).path == base.appendingPathComponent("Scripts").path,
              "old plugins are discovered without redirecting new scripts")
        try FileManager.default.createDirectory(at: current, withIntermediateDirectories: true)
        check(PluginLoader.directory(for: .plugins, in: base).path == current.path, "Tipus folder takes precedence")
    } catch { check(false, "extension directory migration: \(error)") }

    // Reading everything changes nothing.
    let reader = run("""
    from GlyphsApp import *
    font = Glyphs.font
    for g in font.glyphs:
        for l in g.layers:
            _ = (l.name, l.width, l.LSB, l.RSB, l.bounds, l.isMasterLayer, l.master)
            for p in l.paths:
                _ = [(n.x, n.y, n.type, n.smooth, n.position) for n in p.nodes]
            _ = [(c.componentName, c.position, c.scale) for c in l.components]
            _ = [(a.name, a.position) for a in l.anchors]
    print(font.familyName, font.upm, len(font.glyphs), len(font.masters), font.glyphs["A"].unicode, font.glyphs["Ä"].name)
    """)
    check(reader.map { !$0.failed && $0.font == nil && $0.output.contains("Glyphs Unit Test Sans 1000 11 3 0041 Adieresis") } == true,
          "script que só lê: saída capturada, fonte intacta" + (reader.map { $0.failed ? " — \($0.output.suffix(300))" : "" } ?? ""))

    // Sidebearings and widths computed in Python match the Swift ones.
    if let r = run("""
    from GlyphsApp import *
    for g in Glyphs.font.glyphs:
        for l in g.layers:
            print("SB", g.name, l.layerId, l.LSB, l.RSB)
    """), !r.failed {
        var worst = 0.0, count = 0
        for line in r.output.split(separator: "\n") where line.hasPrefix("SB ") {
            let f = line.split(separator: " ")
            guard f.count == 5, let glyph = font.glyph(named: String(f[1])),
                  let layer = glyph.layers.first(where: { $0.layerId == String(f[2]) }),
                  let l = Double(f[3]), let r = Double(f[4]) else { continue }
            let sb = font.sidebearings(of: layer)
            // Smart components are interpolated by the app only.
            let smart = layer.components.contains { $0.extra["piece"] != nil }
            if !smart, font.outlineBounds(of: layer) != nil { worst = max(worst, abs(sb.left - l), abs(sb.right - r)) }
            count += 1
        }
        check(count > 30 && worst < 1e-6, "LSB/RSB em Python iguais aos do app em \(count) layers (desvio \(worst))")
    } else {
        check(false, "script de sidebearings falhou")
    }

    // Editing: new glyph with path, component and anchor; kerning; metadata.
    let master = font.masters[0].id
    let edit = run("""
    from GlyphsApp import *
    font = Glyphs.font
    font.familyName = "Scripted Sans"
    g = GSGlyph("box")
    g.unicode = "25A1"
    font.glyphs.append(g)
    layer = g.layers[font.masters[0].id]
    path = GSPath()
    for pt in [(50, 0), (450, 0), (450, 400), (50, 400)]:
        path.nodes.append(GSNode(pt, LINE))
    layer.paths.append(path)
    layer.components.append(GSComponent("a", (500, 0)))
    layer.anchors["top"] = GSAnchor("top", (250, 400))
    layer.RSB = 60
    font.glyphs["A"].layers[0].LSB = 10
    font.setKerningForPair(font.masters[0].id, "A", "a", -25)
    font.glyphs["a"].layers[0].paths[0].reverse()
    """)
    if let edited = edit?.font, let box = edited.glyph(named: "box"), let layer = box.layer(for: master) {
        let a = edited.glyph(named: "A")!.layers[0]
        var reversed = font.glyph(named: "a")!.layers[0]
        reversed.paths[0] = reversed.paths[0].reversed()
        check(edited.familyName == "Scripted Sans" && box.unicode == 0x25A1 && box.layers.count == font.masters.count
                && layer.paths.first?.nodes.count == 4 && layer.components.first?.transform == [1, 0, 0, 1, 500, 0]
                && layer.anchors.first?.name == "top" && abs(edited.sidebearings(of: layer).right - 60) < 1e-9
                && abs(edited.sidebearings(of: a).left - 10) < 1e-9
                && edited.kerning[master]?["A"]?["a"] == -25
                && edited.glyph(named: "a")!.layers[0].paths[0] == reversed.paths[0],
              "script edita: glifo novo com path, componente e âncora; LSB/RSB; kerning; inverter path igual ao app")
    } else {
        check(false, "script de edição: \(edit?.output.suffix(600) ?? "")")
    }

    // Errors come back with the traceback; the font is not touched.
    let failing = run("from GlyphsApp import *\nGlyphs.font.familyName = 'X'\nprint('antes')\n1 / 0\n")
    check(failing.map { $0.failed && $0.font == nil && $0.output.contains("antes") && $0.output.contains("ZeroDivisionError")
            && $0.output.contains("line 4") } == true,
          "erro no script: traceback com a linha, fonte não muda")

    // Context: the layer being edited.
    let context = ScriptContext(currentGlyph: "a", currentMasterID: font.masters[1].id)
    let selected = run("from GlyphsApp import *\nl = Glyphs.font.selectedLayers[0]\nprint(l.parent.name, l.name, Glyphs.font.masterIndex)",
                       context)
    check(selected.map { $0.output.contains("a \(font.masters[1].name) 1") } == true, "selectedLayers e masterIndex seguem o editor")

    check(ScriptRunner.menuTitle(of: "#MenuTitle: Limpar âncoras\n# -*- coding: utf-8 -*-\n", fallback: "x") == "Limpar âncoras"
            && ScriptRunner.menuTitle(of: "print(1)", fallback: "arquivo") == "arquivo",
          "título de menu pelo comentário #MenuTitle")

    // Glyph, master, instance and component data beyond outlines.
    let data = run("""
    from GlyphsApp import *
    font = Glyphs.font
    a = font.glyphs["a"]
    print(a.color, a.rightMetricsKey, repr(font.glyphs["_part.shoulder"].export))
    h = font.glyphs["h"].layers[0]
    print([c.alignment for c in h.components], h.components[1].smartComponentValues["crotchDepth"])
    a.category, a.color, a.note = "Letter", 4, "nota"
    h.components[1].smartComponentValues["crotchDepth"] = -50
    font.masters[0].customParameters["underlinePosition"] = -120
    font.instances[0].isBold = True
    font.instances[0].weightClass = 700
    """)
    let edited = data?.font
    let hLayer = edited?.glyphs.first { $0.name == "h" }?.layers.first
    check(data?.output.contains("-1, -1]") == true && data?.output.contains("-80.2") == true
          && edited?.glyphs.first { $0.name == "a" }.map { $0.extra["category"]?.text == "Letter" && $0.extra["color"]?.text == "4"
                                                          && $0.extra["note"]?.text == "nota" } == true
          && hLayer?.components[1].pieceValues["crotchDepth"] == -50
          && edited?.masters[0].extra["customParameters"]?.array?.contains { $0.dict?["name"]?.text == "underlinePosition" } == true
          && edited?.instances[0].extra["isBold"]?.text == "1" && edited?.instances[0].extra["weightClass"]?.text == "700",
          "scripts leem e gravam categoria, cor, nota, alinhamento e valores de smart component, parâmetros de master e instância")
    if data?.failed == true { print(data!.output) }

    // Outline operations go to the native code through the helper process.
    let outline = run("""
    from GlyphsApp import *
    layer = Glyphs.font.glyphs["A"].layers[0]
    layer.clear()
    def rect(x0, y0, x1, y1):
        p = GSPath()
        for x, y in ((x0, y0), (x1, y0), (x1, y1), (x0, y1)):
            p.nodes.append(GSNode((x, y), LINE))
        return p
    layer.paths.append(rect(0, 0, 100, 100))
    layer.paths.append(rect(50.4, 50.4, 150.6, 150.6))
    layer.removeOverlap()
    print("merged", len(layer.paths), len(layer.paths[0].nodes))
    layer.paths[0].reverse()
    layer.correctPathDirection()
    print("dir", layer.paths[0].direction)
    layer.roundCoordinates()
    print("round", sorted(set(n.x for n in layer.paths[0].nodes)))
    o = GSPath()
    for pt, t in (((0, 0), LINE), ((0, 100), OFFCURVE), ((200, 100), OFFCURVE), ((200, 0), CURVE)):
        o.nodes.append(GSNode(pt, t))
    layer.paths.append(o)
    layer.addNodesAtExtremes()
    print("extremes", len(layer.paths[1].nodes))
    """)
    check(outline.map { !$0.failed && $0.output.contains("merged 1 8") && $0.output.contains("dir 1")
                        && $0.output.contains("round [0, 50, 100, 151]") && $0.output.contains("extremes 7") } == true,
          "scripts: removeOverlap, correctPathDirection, roundCoordinates e addNodesAtExtremes" + (outline.map { $0.failed ? " — \($0.output.suffix(400))" : "" } ?? ""))

    // Names: default text, translations and single-value properties.
    let names = run("""
    from GlyphsApp import *
    font = Glyphs.font
    font.designer = "Ana"
    d = font.designers
    d["DEU"] = "Anna"
    font.designers = d
    font.designerURL = "https://example.org"
    font.copyright = "(c) Ana"
    print(font.designer, sorted(font.designers.items()), font.designerURL, font.copyrights)
    print(len([p for p in font.properties if p.key == "designers"]))
    """)
    // Hints (corner components) and annotations of a layer.
    if let corners = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("Corners/CornerTest.glyphs")),
       let r = try? ScriptRunner.run(code: """
        from GlyphsApp import *
        layer = Glyphs.font.glyphs["H"].layers[0]
        print([(h.type, h.name, h.origin, h.options) for h in layer.hints])
        layer.hints[1].name = "_corner.curvy"
        a = GSAnnotation()
        a.text = "ver serifa"
        a.position = (1234.5678, -0.0000123456789)
        a.width = 123.4567890123
        a.angle = -13.2516789
        layer.annotations.append(a)
        del layer.hints[0]
        print(len(Glyphs.font.glyphs["O"].layers[0].annotations))
        """, font: corners, python: python) {
        let layer = r.font?.glyph(named: "H")?.layers.first
        let reopened = r.font.flatMap { try? GlyphsFile.parse(data: Data(GlyphsFile.serialize($0).utf8)) }
        let annotation = reopened?.glyph(named: "H")?.layers.first?.extra["annotations"]?.array?.first?.dict
        check(annotation?["pos"]?.array?.compactMap { $0.text.flatMap(Double.init) } == [1234.5678, -0.0000123456789]
              && annotation?["pos"]?.array?.last == .number("-0.0000123456789")
              && annotation?["width"]?.text.flatMap(Double.init) == 123.4567890123
              && annotation?["angle"]?.text.flatMap(Double.init) == -13.2516789,
              "scripts: posição, largura e ângulo das anotações mantêm a precisão")
        check(!r.failed && r.output.contains("[('Corner', '_corner.serif', (0, 0), 0), ('Corner', '_corner.serif', (0, 1), 1)]")
              && layer?.cornerComponents.map(\.name) == ["_corner.curvy"]
              && layer?.extra["annotations"]?.array?.first?.dict?["text"]?.text == "ver serifa"
              && r.font?.glyph(named: "O")?.layers.first?.extra["annotations"] == nil,
              "scripts: layer.hints (corners) e layer.annotations lidos e editados" + (r.failed ? " — \(r.output.suffix(300))" : ""))
    }

    let props = names?.font?.extra["properties"]?.array ?? []
    check(names.map { !$0.failed && $0.output.contains("Ana [('DEU', 'Anna'), ('dflt', 'Ana')] https://example.org {'dflt': '(c) Ana'}")
                      && $0.output.contains("\n2") } == true
          && props.contains { $0.dict?["key"]?.text == "designerURL" && $0.dict?["value"]?.text == "https://example.org" },
          "scripts: designer, designers (traduções), designerURL, copyright e properties" + (names.map { $0.failed ? " — \($0.output.suffix(400))" : "" } ?? ""))
}

/// Scripts folder and plugin bundles (P9.2).
func runPluginChecks() {
    section("Plugins (P9.2)")
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("tipus-plugins-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: root) }
    let scripts = root.appendingPathComponent("Scripts"), plugins = root.appendingPathComponent("Plugins")
    let bundle = plugins.appendingPathComponent("Widen.gsplugin")
    try? fm.createDirectory(at: scripts.appendingPathComponent("Metrics"), withIntermediateDirectories: true)
    try? fm.createDirectory(at: bundle, withIntermediateDirectories: true)
    try? "#MenuTitle: Mostrar larguras\nprint(1)\n".write(to: scripts.appendingPathComponent("Metrics/widths.py"), atomically: true, encoding: .utf8)
    try? "print(2)\n".write(to: scripts.appendingPathComponent("hello.py"), atomically: true, encoding: .utf8)
    try? #"{"name": "Widen", "type": "filter", "menuTitle": "Alargar 10"}"#.write(to: bundle.appendingPathComponent("plugin.json"), atomically: true, encoding: .utf8)
    try? "from GlyphsApp import *\nfor l in Glyphs.font.selectedLayers:\n    l.width += 10\n".write(to: bundle.appendingPathComponent("plugin.py"), atomically: true, encoding: .utf8)

    let found = PluginLoader.scripts(in: scripts)
    check(found.map(\.title) == ["hello", "Mostrar larguras"] && found.map(\.group) == [[], ["Metrics"]],
          "pasta de scripts: títulos e subpastas")
    let loaded = PluginLoader.plugins(in: plugins)
    check(loaded.count == 1 && loaded[0].title == "Alargar 10" && loaded[0].kind == .filter, "plugin .gsplugin lido do plugin.json")
    if let plugin = loaded.first, let python = ScriptRunner.findPython(),
       let font = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans3.glyphs")),
       let code = try? String(contentsOf: plugin.script, encoding: .utf8) {
        let master = font.masters[0].id
        let result = try? ScriptRunner.run(code: code, font: font, context: ScriptContext(currentGlyph: "a", currentMasterID: master),
                                           python: python)
        let before = font.glyph(named: "a")!.layer(for: master)!.width
        check(result?.font?.glyph(named: "a")?.layer(for: master)?.width == before + 10, "plugin de filtro roda na layer atual")
    }

    // Plugin manager: metadata, disabling, installing over an older copy, refusing non-plugins.
    try? #"{"name": "Widen", "type": "filter", "menuTitle": "Alargar 10", "version": "1.2", "description": "Mais largura"}"#
        .write(to: bundle.appendingPathComponent("plugin.json"), atomically: true, encoding: .utf8)
    let info = PluginLoader.installed(in: plugins).first
    check(info?.version == "1.2" && info?.summary == "Mais largura" && info?.name == "Widen"
          && PluginLoader.plugins(in: plugins, disabled: ["Widen.gsplugin"]).isEmpty,
          "gerenciador de plugins: versão e descrição lidas; plugin desativado sai do menu")
    let other = root.appendingPathComponent("Plugins2")
    let installed = try? PluginLoader.install(bundle, into: other)
    try? fm.removeItem(at: bundle.appendingPathComponent("plugin.py"))
    let broken = (try? PluginLoader.install(bundle, into: other)) == nil
    check(installed.map { PluginLoader.installed(in: other).map(\.bundle.lastPathComponent) == [$0.lastPathComponent] } == true
          && broken && PluginLoader.installed(in: other).count == 1,
          "gerenciador de plugins: instala uma cópia e recusa bundle sem script")

    let example = fixturesURL.appendingPathComponent("Plugins/MeasureWidth.gsplugin")
    do {
        let installed = try PluginLoader.install(example, into: other)
        guard let reporter = PluginInfo(bundle: installed), let python = ScriptRunner.findPython() else {
            check(false, "reporter instalado e Python disponível")
            return
        }
        let layer = Layer(layerId: "master", width: 530)
        let marks = try ReporterRunner.marks(script: reporter.item.script, glyph: "á", layer: layer, python: python)
        let color = 0xac167d
        check(reporter.item.kind == .reporter && marks == [
            .line(x1: 0, y1: -65, x2: 530, y2: -65, rgb: color),
            .circle(x: 0, y: -65, radius: 8, rgb: color), .circle(x: 530, y: -65, radius: 8, rgb: color),
            .text(x: 0, y: -53, label: "á · 530 u", rgb: color)
        ], "reporter instalado lê o glifo e a largura da camada e gera linha, círculos e legenda")

        try "def draw(glyph, layer, canvas):\n    canvas.circle(0, 0, -1)".write(to: reporter.item.script, atomically: true, encoding: .utf8)
        do {
            _ = try ReporterRunner.marks(script: reporter.item.script, glyph: "a", layer: layer, python: python)
            check(false, "reporter informa o erro de desenho")
        } catch {
            check(error.localizedDescription.contains("radius"), "reporter informa o erro de desenho")
        }
    } catch { check(false, "execução do reporter instalado: \(error)") }

}
