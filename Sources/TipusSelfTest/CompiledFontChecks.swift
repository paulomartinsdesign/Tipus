import Foundation
import TipusCore

func runCompiledFontChecks() {
    section("Importação de TTF e OTF como projetos editáveis")
    let fm = FileManager.default
    let folder = fm.temporaryDirectory.appendingPathComponent("tipus-font-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: folder) }
    do {
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        var source = SampleFont.make()
        source.familyName = "Tipus Import"
        source.setProperty(.copyrights, "Copyright Tipus QA")
        source.setProperty(.licenses, "Test license")
        source.glyphs[0].unicodes = [32, 160]
        var alt = source.glyphs[1]
        alt.name = "A.alt"
        alt.unicodes = []
        source.glyphs.append(alt)
        alt.name = "u1F600"
        alt.unicodes = [0x1F600]
        source.glyphs.append(alt)
        var controls = Layer(layerId: source.masters[0].id)
        controls.paths = [OutlinePath(closed: true, nodes: [
            Node(x: 0, y: 500, type: .offcurve), Node(x: 200, y: 1000, type: .offcurve),
            Node(x: 400, y: 500, type: .offcurve), Node(x: 200, y: 0, type: .offcurve)
        ])]
        source.glyphs.insert(Glyph(name: "round", layers: [controls]), at: 1)
        let count = source.glyphs.count + 1 // writer adds .notdef
        for ext in ["TTF", "otf"] {
            let input = folder.appendingPathComponent("TipusImport-Regular.\(ext)")
            let data = try ext == "TTF" ? TTFExporter.data(for: source) : OTFExporter.data(for: source)
            try data.write(to: input)
            let (font, legacy) = try FontFile.readForEditing(url: input)
            check(!font.isReadOnlyFormat && legacy == nil && font.glyphs.count == count &&
                  font.glyphs.first?.name == ".notdef" && font.glyphs.last?.unicode == 0x1F600 &&
                  font.glyphs.dropFirst().map(\.name) == source.glyphs.map(\.name),
                  "\(ext) mantém todos os glifos na ordem da fonte")
            check(font.glyph(named: "A.alt")?.unicodes == [] && font.glyph(named: "space")?.unicodes == [32, 160] &&
                  font.glyph(named: "space")?.layers.first?.width == source.glyphs[0].layers[0].width,
                  "\(ext) preserva alternativas sem Unicode, espaço vazio e códigos adicionais")
            check(font.familyName == source.familyName && font.unitsPerEm == source.unitsPerEm &&
                  font.primaryMaster?.ascender == source.primaryMaster?.ascender &&
                  font.property(.copyrights) == source.property(.copyrights) &&
                  font.property(.licenses) == source.property(.licenses),
                  "\(ext) mantém a família, métricas e créditos")
            if ext == "TTF", let layer = font.glyph(named: "round")?.layers.first {
                let start = layer.paths.first?.nodes.first
                let ink = FontPreview.path(font, layer).boundingBoxOfPath
                check(start?.type == .qcurve && start?.x == 100 && start?.y == 250 &&
                      abs(ink.width - 300) < 0.01 && abs(ink.height - 750) < 0.01,
                      "contorno só com controles recebe o ponto inicial implícito e desenha a curva")
            }
            let paths = font.glyphs.flatMap { $0.layers[0].paths }
            let curve: NodeType = ext == "TTF" ? .qcurve : .curve
            check(paths.allSatisfy(\.closed) && paths.contains(where: { $0.nodes.contains(where: { $0.type == curve }) }),
                  "\(ext) importa curvas fechadas com nós editáveis")
            guard let a = font.glyphIndex(named: "A"), let first = font.glyphs[a].layers.first?.paths.first?.nodes.first else {
                check(false, "\(ext) não encontrou desenho de A")
                continue
            }
            var edited = font
            edited.glyphs[a].layers[0].paths[0].nodes[0].x += 23
            let output = folder.appendingPathComponent("\(ext).glyphs")
            try FontFile.write(edited, to: output, preserving: input)
            let reopened = try FontFile.read(url: output)
            check(reopened.glyphs.count == count && reopened.glyphs[a].layers[0].paths[0].nodes[0].x == first.x + 23,
                  "\(ext) salva e reabre a edição do nó")
            let alias = folder.appendingPathComponent("alias-\(ext).glyphs")
            try fm.linkItem(at: input, to: alias)
            var refused = 0
            for target in [input, alias, folder.appendingPathComponent("wrong.otf")] {
                do { try FontFile.write(edited, to: target, preserving: input) }
                catch FontFileError.compiledDestination { refused += 1 }
            }
            let same = try Data(contentsOf: input) == data
            check(same && refused == 3, "\(ext) protege a fonte e seus vínculos ao salvar")
            try data.prefix(65).write(to: input)
            check((try? FontFile.read(url: input)) == nil, "\(ext) rejeita arquivo truncado")
        }
        var seam = Layer(layerId: source.masters[0].id)
        seam.paths = [OutlinePath(closed: true, nodes: [
            Node(x: 0, y: 0, type: .qcurve), Node(x: 100, y: 0, type: .line),
            Node(x: 100, y: 100, type: .offcurve), Node(x: 0, y: 100, type: .offcurve)
        ])]
        check(abs(FontPreview.path(source, seam).boundingBoxOfPath.height - 100) < 0.01,
              "a prévia distingue duas quadráticas de uma cúbica no fechamento")
        check(FontFile.readable.contains("ttf") && FontFile.readable.contains("otf") &&
              Set(FontFile.compiled).isDisjoint(with: FontFile.writable), "formatos de entrada separados dos formatos de projeto")
    } catch {
        check(false, "erro ao importar fonte compilada: \(error)")
    }
}
