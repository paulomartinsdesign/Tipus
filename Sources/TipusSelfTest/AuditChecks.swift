import Foundation
import TipusCore

func runAuditChecks() {
    section("Integridade de documentos e exportações")
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent("tipus-checks-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: dir) }
    func file(_ path: String) -> URL { dir.appendingPathComponent(path) }
    func fails(_ block: () throws -> Void) -> Bool {
        do { try block(); return false } catch { return true }
    }
    do {
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let font = SampleFont.make(), master = font.masters[0].id
        var draft = font
        let marker = Data("preservar".utf8)
        let ufo = file("A.ufo")
        try FontFile.write(font, to: ufo)
        let before = try FileWrapper(url: ufo, options: .immediate)
        draft.kerning[master] = ["A": ["@MMK_R_A": 10, "public.kern2.A": 20]]
        check(fails { try FontFile.write(draft, to: ufo) } && before.matchesContents(of: ufo),
              "D-03 — conflito de kerning conserva o UFO anterior")
        let outside = file("vizinho.ufo")
        try fm.createDirectory(at: outside, withIntermediateDirectories: false)
        try marker.write(to: file("vizinho.ufo/nota"))
        check(fails { try FontFile.write(font, to: outside) }, "D-02 — pasta comum não pode ser apagada")
        draft = font
        draft.masters[0].extra["userData"] = .dict(["com.glyphsclone.ufo.filename": .string("../vizinho.ufo")])
        let ds = file("destino/teste.designspace")
        try DesignspaceFile.write(draft, to: ds)
        check((try? Data(contentsOf: file("vizinho.ufo/nota"))) == marker &&
              (try? String(contentsOf: ds, encoding: .utf8).contains("../")) == false, "D-02 — gravação confinada ao destino")
        let neighbor = file("destino/NewFont-Regular.ufo")
        try marker.write(to: neighbor.appendingPathComponent("nota"))
        try DesignspaceFile.write(try DesignspaceFile.read(url: ds), to: file("destino/copia.designspace"))
        check((try? Data(contentsOf: neighbor.appendingPathComponent("nota"))) == marker &&
              fm.fileExists(atPath: file("destino/NewFont-Regular-2.ufo").path), "D-02 — Salvar como preserva mestras da origem")
        draft.masters[0].name = "outro"
        draft.familyName = "../outra"
        draft.masters.append(FontMaster(id: "2", name: "Bold"))
        check(fails { _ = try FontFile.exportSources(draft, to: file("destino")) }, "D-02 — nome de família inválido")
        try fm.createSymbolicLink(at: file("alias.ufo"), withDestinationURL: outside)
        check(fails { try FontFile.write(font, to: file("alias.ufo")) }, "D-02 — link não autoriza sobrescrita")

        let glyphs = file("A.glyphs"), link = file("link.glyphs")
        try GlyphsFile.write(font, to: glyphs)
        try fm.createSymbolicLink(at: link, withDestinationURL: glyphs)
        let attr = "org.tipus.check"
        let set = marker.withUnsafeBytes { setxattr(glyphs.path, attr, $0.baseAddress, marker.count, 0, 0) }
        draft = font
        draft.familyName = "Outra"
        try GlyphsFile.write(draft, to: link)
        check(set == 0 && getxattr(glyphs.path, attr, nil, 0, 0, 0) == marker.count &&
              (try? fm.destinationOfSymbolicLink(atPath: link.path)) != nil &&
              (try? GlyphsFile.parse(url: glyphs).familyName) == "Outra", "D-09 — destino, link e atributo são preservados")

        let package = file("A.glyphspackage")
        try GlyphsPackage.write(font, to: package)
        try marker.write(to: file("A.glyphspackage/LEIAME.txt"))
        try marker.write(to: file("A.glyphspackage/glyphs/nota.txt"))
        try Data("{ PrivateKey = 123; }".utf8).write(to: file("A.glyphspackage/UIState.plist"))
        let opened = try GlyphsPackage.read(url: package)
        try GlyphsPackage.write(opened, to: package)
        let ui = try String(contentsOf: file("A.glyphspackage/UIState.plist"), encoding: .utf8)
        let info = try String(contentsOf: file("A.glyphspackage/fontinfo.plist"), encoding: .utf8)
        check(ui.contains("PrivateKey") && !info.contains("PrivateKey") &&
              (try? Data(contentsOf: file("A.glyphspackage/LEIAME.txt"))) == marker &&
              (try? Data(contentsOf: file("A.glyphspackage/glyphs/nota.txt"))) == marker, "D-06 — pacote conserva arquivos e UIState")
        let bad = ["{ unitsPerEm = 99999999999999999999; }", String(repeating: "(", count: 10000) + String(repeating: ")", count: 10000)]
        for text in bad {
            check(fails { _ = try GlyphsFile.parse(data: Data(text.utf8)) }, "D-07 — entrada fora dos limites recusada")
        }
        let emoji = try GlyphsFile.parse(data: Data(#"{ familyName = "\UD83D\UDE00"; }"#.utf8))
        check(emoji.familyName == "😀", "D-08 — par substituto preservado")
        for shape in ["groupId = 4;", "imagePath = foto;", "nodes = ((0,0,z));"] {
            let text = "{ .formatVersion = 3; glyphs = ({glyphname = A; layers = ({shapes = ({\(shape)});});}); }"
            check(fails { _ = try GlyphsFile.parse(data: Data(text.utf8)) }, "D-08 — forma desconhecida não se perde")
        }
        let xml = #"<?xml version="1.0"?><!DOCTYPE glyph [<!ENTITY test SYSTEM "\#(file("vizinho.ufo/nota").absoluteString)">]><glyph name="A" format="2"><note>&test;</note></glyph>"#
        let glif = try fm.contentsOfDirectory(at: file("A.ufo/glyphs"), includingPropertiesForKeys: nil).first { $0.pathExtension == "glif" }!
        try Data(xml.utf8).write(to: glif)
        let loaded = try? UFOFormat.read(url: ufo)
        check(loaded?.glyphs.contains(where: { $0.extra["note"]?.text == "preservar" }) != true,
              "S-01 — XML não incorpora conteúdo externo")
        let protectedXML = #"<?xml version="1.0"?><!DOCTYPE designspace [<!ENTITY test SYSTEM "\#(file("vizinho.ufo/nota").absoluteString)">]>"#
        let body = try String(contentsOf: ds, encoding: .utf8).split(separator: "\n").dropFirst().joined(separator: "\n")
        let injected = protectedXML + body.replacingOccurrences(of: "</designspace>", with: "<note>&test;</note></designspace>")
        try Data(injected.utf8).write(to: ds)
        let imported = try? DesignspaceFile.read(url: ds)
        if let imported {
            let out = file("seguro/teste.designspace")
            try DesignspaceFile.write(imported, to: out)
            let text = try String(contentsOf: out, encoding: .utf8)
            check(!text.contains("preservar"), "S-01 — DesignSpace não inclui texto local")
        } else { check(true, "S-01 — DesignSpace com entidade recusado") }
        draft = font
        draft.instances.append(draft.instances[0])
        try marker.write(to: file("NewFont-Regular.ttf"))
        check(fails { _ = try FontExport.export(font: draft, savedFile: nil, isModified: true, format: .ttf, to: dir, backend: .native) }
              && (try? Data(contentsOf: file("NewFont-Regular.ttf"))) == marker, "E-03 — nomes repetidos preservam a pasta")
        draft = font
        for index in 1...12 {
            var layer = Layer(layerId: master)
            layer.components = [Component(ref: index == 1 ? "A" : "part\(index-1)")]
            draft.glyphs.append(Glyph(name: "part\(index)", layers: [layer]))
        }
        check(fails { _ = try TTFExporter.data(for: draft) } && fails { _ = try OTFExporter.data(for: draft) },
              "E-04 — exportação interrompida antes de gerar glifos vazios")
        draft = font
        draft.glyphs[1].layers[0].components = [Component(ref: draft.glyphs[1].name)]
        check(fails { _ = try TTFExporter.data(for: draft) }, "E-04 — ciclo detectado")
        let plugin = file("Teste.gsplugin")
        try fm.createDirectory(at: plugin, withIntermediateDirectories: false)
        try marker.write(to: file("script.py"))
        let manifest = plugin.appendingPathComponent("plugin.json")
        try Data(#"{"script":"../script.py"}"#.utf8).write(to: manifest)
        check(PluginInfo(bundle: plugin) == nil, "S-03 — caminho externo recusado")
        try Data("{}".utf8).write(to: manifest)
        try fm.createSymbolicLink(at: plugin.appendingPathComponent("plugin.py"), withDestinationURL: file("script.py"))
        check(PluginInfo(bundle: plugin) == nil, "S-03 — link externo recusado")
        if let python = ScriptRunner.findPython() {
            let token = ScriptCancellation()
            DispatchQueue.global().asyncAfter(deadline: .now()+0.3) { token.cancel() }
            let started = Date()
            let stopped = fails { _ = try ScriptRunner.run(code: "import time; time.sleep(6)", font: font, python: python, cancellation: token) }
            let code = "from GlyphsApp import *\nGlyphs.font.masters[0].customParameters['test'] = 1234567\nprint('x' * 1200000)"
            let next = try ScriptRunner.run(code: code, font: font, python: python)
            check(stopped && !next.failed && Date().timeIntervalSince(started) < 5 && next.output.utf8.count < 1100000,
                  "S-02 — execução cancelada, próxima liberada e log limitado")
            if let result = next.font {
                try GlyphsFile.write(result, to: glyphs)
                let back = try GlyphsFile.parse(url: glyphs)
                let params = back.masters.first?.extra["customParameters"]?.array ?? []
                check(params.contains { $0.dict?["value"]?.text == "1234567" }, "Q-03 — precisão de parâmetro preservada ao reabrir")
            } else { check(false, "Q-03 — script sem edição") }
        }
    } catch { check(false, "Verificações de integridade: \(error)") }
}
