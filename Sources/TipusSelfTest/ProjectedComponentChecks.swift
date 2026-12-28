import Foundation
import TipusCore

func checkProjectedComponents(in directory: URL) throws {
    section("Componentes projetados em arquivo e pacote v3")
    let key = "com.myglyphs.projectedComponents.v1"
    let sample = """
    {familyName = Projection; fontMaster = ({id = M;});
     glyphs = (
        {glyphname = A; layers = ({layerId = M; width = 500;
           paths = ({closed = 1; nodes = ("10 20 LINE","10 70 LINE","50 70 LINE","50 20 LINE");});
        });},
        {glyphname = B; layers = ({layerId = M; width = 600;
           userData = { "\(key)" = "007"; note = "arquivo"; };
           components = (
             {name = A; transform = "{1,0,2,0,25,75}"; alignment = -1; locked = "1"; userData = {x = "005";};},
             {name = A; transform = "{1,0,0,1,15,60}";},
             {name = C; transform = "{0,-2,0,1.123456789,14,50}";}
           );
           background = { components = ({name = A; transform = "{0,2,0,1,200,10}";}); };
        });},
        {glyphname = C; layers = ({layerId = M; width = 400;
           paths = ({closed = 1; nodes = ("0 0 LINE","0 10 LINE","10 10 LINE");});
           components = ({name = A; transform = "{1,0,0,1,20,50}";});
        });}
     );}
    """
    let source = directory.appendingPathComponent("Projection.glyphs")
    try Data(sample.utf8).write(to: source)
    var doc = try FontFile.read(url: source)
    doc.glyphs[1].layers[0].paths = doc.glyphs[0].layers[0].paths
    doc.glyphs[1].layers[0].shapeOrder = "CCPC"
    let expected = doc.glyphs[1].layers[0]
    for ext in ["glyphs", "glyphspackage"] {
        let copy = directory.appendingPathComponent("Converted." + ext)
        try FontFile.write(doc, to: copy, preserving: source)
        let reopened = try FontFile.read(url: copy)
        let layer = reopened.glyphs[1].layers[0]
        check(layer.components == expected.components && layer.shapeOrder == "CCPC" && layer.paths == expected.paths,
              "duas matrizes, referência aninhada e ordem de formas recuperadas em .\(ext)")
        check(layer.extra["userData"] == expected.extra["userData"] && layer.background == expected.background,
              "dados preexistentes, chave em conflito e componente de fundo em .\(ext)")
        let next = directory.appendingPathComponent("Again-\(ext).glyphs")
        try FontFile.write(reopened, to: next, preserving: copy)
        let second = try FontFile.read(url: next)
        check(second.glyphs[1].layers[0] == expected, "segundo ciclo sem duplicar formas ou registros de .\(ext)")
        let text = try String(contentsOf: next, encoding: .utf8)
        let token = "(75,75,l)"
        check(text.contains(token) && text.contains("(200,50,l)") && !text.contains("transform = "),
              "coordenadas horizontais e verticais explícitas para leitores externos em .\(ext)")
        guard ext == "glyphs" else { continue }
        func edited(_ before: String, _ after: String) throws -> Layer {
            let changed = text.replacingOccurrences(of: before, with: after)
            return try GlyphsFile.parse(data: Data(changed.utf8)).glyphs[1].layers[0]
        }
        let moved = try edited(token, "(77,76,l)")
        check(moved.paths.first?.nodes.first?.x == 77 && moved.components.count == 1
              && moved.extra["userData"]?.dict?[key + ".1"] != nil && moved.background == expected.background,
              "edição externa prevalece e conserva o registro de recuperação e o fundo")
        let marked = try edited(token, "(75,75,l,{name = edited;})")
        check(marked.paths.first?.nodes.first?.extra?.dict?["name"] == .string("edited"),
              "metadados novos de nó impedem restauração destrutiva")
        let invalid = try edited("count = 2;", "count = 9223372036854775807;")
        check(invalid.paths.count == 4 && invalid.components.count == 1, "limites inválidos preservam as formas visíveis")
        let changedBase = try edited("(10,20,l)", "(12,20,l)")
        check(changedBase.components.count == 1 && changedBase.paths.first?.nodes.first?.x == 75,
              "mudança externa da base não substitui o contorno projetado")
    }
    check((try? Data(contentsOf: source)) == Data(sample.utf8), "fonte v2 intacta")
    for ref in ["missing", "B"] {
        var broken = doc
        broken.glyphs[1].layers[0].components[0].ref = ref
        let out = directory.appendingPathComponent("Broken-\(ref).glyphspackage")
        var refused = false
        do { try FontFile.write(broken, to: out) }
        catch FontFileError.unsupportedTransform { refused = true }
        check(refused && !FileManager.default.fileExists(atPath: out.path),
              "referência ausente ou circular não gera um pacote parcial (\(ref))")
    }
}

func checkProjectedHints(in directory: URL) throws {
    section("Instruções em formas intercaladas")
    let sample = """
    {familyName = ProjectedHints; fontMaster = ({id = M;});
     glyphs = (
      {glyphname = A; layers = ({layerId = M; width = 550;
       paths = ({closed = 1; nodes = ("0 0 LINE","50 100 LINE","100 0 LINE");},
                {closed = 1; nodes = ("20 10 LINE","80 10 LINE","50 80 LINE");});});},
      {glyphname = B; layers = ({layerId = M; width = 550;
       paths = ({closed = 1; nodes = ("100 0 LINE","100 700 LINE","200 700 LINE","200 0 LINE");},
                {closed = 1; nodes = ("300 0 LINE","300 700 LINE","400 700 LINE","400 0 LINE");});
       components = ({name = A; transform = "{1,0,2,0,10,20}";},
                     {name = A; transform = "{0,2,0,1,20,10}";});
       hints = ({type = Stem; origin = "{1,0}"; target = "{3,0}";},
                {type = Interpolate; origin = "{3,1,0}"; target = "{1,2,3,2}";
                 other1 = "{rsb}"; other2 = "{3,3}"; options = 4;});
      });}
     );}
    """
    var doc = try GlyphsFile.parse(data: Data(sample.utf8))
    doc.glyphs[1].layers[0].shapeOrder = "CPCP"
    let initial = doc.glyphs[1].layers[0]
    for ext in ["glyphs", "glyphspackage"] {
        let url = directory.appendingPathComponent("WithHints." + ext)
        try FontFile.write(doc, to: url)
        let saved = try FontFile.read(url: url)
        let restored = saved.glyphs[1].layers[0]
        check(restored == initial && restored.postScriptHints.first?.hint.origin.path == 0
              && restored.postScriptHints.first?.hint.target?.path == 1,
              "recupera formas, haste e referências TT em .\(ext)")
        guard ext == "glyphs" else { continue }
        let text = try String(contentsOf: url, encoding: .utf8)
        // Model an external editor that reads only the standard v3 shapes.
        let detached = text.replacingOccurrences(of: "com.myglyphs.projectedComponents.v1", with: "detached")
        let disk = try GlyphsFile.parse(data: Data(detached.utf8)).glyphs[1].layers[0]
        let records = disk.extra["hints"]?.array ?? []
        func ref(_ i: Int, _ key: String) -> [String]? {
            records.indices.contains(i) ? records[i].dict?[key]?.array?.compactMap(\.text) : nil
        }
        check(disk.paths.count == 6 && disk.components.isEmpty && ref(0, "origin") == ["2","0"]
              && ref(0, "target") == ["5","0"] && ref(1, "origin") == ["5","1","0"]
              && ref(1, "target") == ["2","2","5","2"] && ref(1, "other2") == ["5","3"]
              && records.last?.dict?["other1"]?.text == "rsb",
              "nó, inflexão, interseção e pontos auxiliares acompanham dois componentes expandidos")
        var edited = disk
        edited.extra["userData"] = .dict(["com.myglyphs.projectedComponents.v1": disk.extra["userData"]!.dict!["detached"]!])
        _ = edited.addGhostHint(at: (0, 0))
        var imported = saved
        imported.glyphs[1].layers[0] = edited
        let reread = try GlyphsFile.parse(data: Data(GlyphsFile.serialize(imported).utf8))
        check(reread.glyphs[1].layers[0] == edited,
              "instrução externa em contorno projetado impede restauração destrutiva")
    }
}

func checkCollapsedLinks(in directory: URL) throws {
    section("Matrizes de imagens e referências vazias")
    let sample = """
    { familyName = Collapsed; fontMaster = ({id = M;});
      glyphs = ({glyphname = empty; layers = ({layerId = M; width = 500;
       backgroundImage = {imagePath = "Sample.png"; transform = "{0,-2,0,1,45,37}";
         crop = "{{0,0},{80,70}}"; alpha = 45; locked = "1";};
       userData = { "com.myglyphs.collapsedLink.v1" = "007"; };
       background = { backgroundImage = {imagePath = "Back.png"; transform = "{0,0,0,0,17,9}";}; };
      });}, {glyphname = B; layers = ({layerId = M; width = 600;
       components = ({name = empty; transform = "{2,0,3,0,12,65}"; alignment = -1;},
                     {name = empty; transform = "{0,3,0,2,11,43}";});
      });}); }
    """
    let source = directory.appendingPathComponent("Collapsed.glyphs")
    try Data(sample.utf8).write(to: source)
    let font = try FontFile.read(url: source)
    let dir = directory.appendingPathComponent("Subfolder")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    for ext in ["glyphs", "glyphspackage"] {
        let copy = dir.appendingPathComponent("Flat." + ext)
        try FontFile.write(font, to: copy, preserving: source)
        let doc = try FontFile.read(url: copy)
        let layer = doc.glyphs[0].layers[0]
        let image = GlyphsReferenceImage(layer: layer)
        check(image?.matrix == [0,-2,0,1,45,37] && image?.path == "../Sample.png"
              && image?.crop == CGRect(x: 0, y: 0, width: 80, height: 70) && image?.opacity == 0.45
              && layer.extra["backgroundImage"]?.dict?["locked"]?.text == "1"
              && layer.extra["userData"] == font.glyphs[0].layers[0].extra["userData"],
              "caminho relativo, matriz, recorte, alfa, bloqueio e chave preexistente em .\(ext)")
        var back = Layer(layerId: "M")
        back.extra = layer.background?.extra ?? [:]
        check(GlyphsReferenceImage(layer: back)?.matrix == [0,0,0,0,17,9]
              && doc.glyphs[1].layers[0].components == font.glyphs[1].layers[0].components,
              "imagem de fundo com escala nula e dois vínculos com base vazia em .\(ext)")
        guard ext == "glyphs" else { continue }
        let text = try String(contentsOf: copy, encoding: .utf8)
        check(text.range(of: #",\s*\)"#, options: .regularExpression) == nil
              && !text.contains("transform = "), "sem vírgula final em tuplas nem matriz v2 ativa")
        let changed = text.replacingOccurrences(of: #"pos = \(\s*45,\s*37\s*\)"#,
                                                with: "pos = (80,90)", options: .regularExpression)
        let external = try GlyphsFile.parse(data: Data(changed.utf8)).glyphs[0].layers[0]
        check(GlyphsReferenceImage(layer: external)?.matrix == [0,0,0,1,80,90]
              && external.extra["userData"]?.dict?["com.myglyphs.collapsedLink.v1.1"] != nil,
              "mudança externa da posição da imagem tem precedência")
    }
    let ufo = directory.appendingPathComponent("Links.ufo")
    try FontFile.write(font, to: ufo)
    let imported = try FontFile.read(url: ufo)
    check(GlyphsReferenceImage(layer: imported.glyphs[0].layers[0])?.matrix == [0,-2,0,1,45,37],
          "matriz sem decomposição volta do UFO")
}
