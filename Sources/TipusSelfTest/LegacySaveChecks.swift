import Foundation
import TipusCore

func runLegacySaveChecks() {
    section("Proteção do original Glyphs 2")
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent("glyphs-legacy-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: dir) }
    let original = dir.appendingPathComponent("Original.glyphs")
    let alias = dir.appendingPathComponent("Alias.glyphs")
    let converted = dir.appendingPathComponent("Copia-v3.glyphs")
    do {
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try fm.copyItem(at: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans.glyphs"), to: original)
        try fm.createSymbolicLink(at: alias, withDestinationURL: original)
        let bytes = try Data(contentsOf: original)
        let font = try FontFile.read(url: original)
        func refused(_ destination: URL) -> Bool {
            do {
                try FontFile.write(font, to: destination, preserving: original)
                return false
            } catch {
                return (error as? FontFileError) == .legacySourceWouldBeOverwritten
            }
        }
        check(refused(original) && refused(alias) && (try? Data(contentsOf: original)) == bytes,
              "salvar sobre o original, inclusive por um alias simbólico, preserva seus bytes")
        try FontFile.write(font, to: converted, preserving: original)
        let copy = try FontFile.read(url: converted)
        check(copy.sourceFormatVersion == 3 && copy.glyphs.map(\.name) == font.glyphs.map(\.name),
              "uma cópia em outro caminho é gravada no formato 3")
        try checkEmbeddedImage(in: copy, directory: dir)
        try checkLegacyTransforms(in: dir)
        try checkProjectedComponents(in: dir)
        try checkProjectedHints(in: dir)
        try checkCollapsedLinks(in: dir)
        let nodes = copy.glyphs.flatMap(\.layers).flatMap(\.paths).flatMap(\.nodes)
        check(nodes.contains { $0.extra?.dict?["name"] == .string("Hello World") }
              && nodes.contains { $0.smooth && $0.type == .line
                  && $0.extra?.dict?["name"] == .string("Hello")
                  && $0.extra?.dict?["rememberToMakeCoffee"] == .string("1") },
              "nome e dados dos nós do fixture v2 sobrevivem à conversão")
        let legacyHints = font.glyphs.flatMap { glyph in glyph.layers.flatMap { $0.postScriptHints.map(\.hint) } }
        let savedHints = copy.glyphs.flatMap { glyph in glyph.layers.flatMap { $0.postScriptHints.map(\.hint) } }
        check(legacyHints.count == 5 && savedHints == legacyHints,
              "as duas hastes e os três hints fantasma da fonte v2 conservam as referências aos nós")
        try FontFile.write(copy, to: converted, preserving: converted)
        check((try? FontFile.read(url: converted).sourceFormatVersion) == 3,
              "um documento já em formato 3 continua aceitando gravação no próprio caminho")
    } catch {
        check(false, "proteção de arquivo legado: \(error)")
    }
}

func runLegacyMetadataConversionChecks() {
    runLegacyFactorChecks()
    runLegacyMasterMetricChecks()
    runLegacyInstructionChecks()
    section("Metadados preservados de Glyphs 2 para 3")
    let old = """
    {
    familyName = "Legacy QA";
    unitsPerEm = 1000;
    designer = "João";
    copyright = "© Oficina";
    designerURL = "https://example.org/designer";
    properties = ({ key = designers; values = ({language = PTG; value = Equipa;}); });
    gridLength = 10;
    gridSubDivision = 2;
    note = "Preserve this note";
    DisplayStrings = (A);
    customParameters = (
        { name = Axes; value = ({ Name = Weight; Tag = wght; }); },
        { name = "Use Typo Metrics"; value = 1; }
    );
    fontMaster = ({
        id = M1;
        customParameters = ({ name = typoAscender; value = 810; });
        guideLines = ({ position = "{45, 120}"; angle = 45; locked = 1; name = Global; });
    });
    glyphs = ({
        glyphname = A;
        unicode = 0041;
        color = (40, 80, 120, 255);
        note = "Rever curva";
        script = latin;
        production = A.altprod;
        userData = { purpose = test; };
        layers = ({ layerId = M1; width = 600; guideLines = ({ position = "{7, 80}"; name = Local; }); });
    }, {
        glyphname = A.alt;
        layers = ({ layerId = M1; width = 650; components = (
            { name = A; alignment = -1; locked = 1; anchor = top_2; transform = "{1, 0, 0, 1, 55, 20}"; }
        ); });
    });
    instances = ({ name = Regular; widthClass = "Semi Expanded"; weightClass = Thin; isItalic = 1; linkStyle = Base; manualInterpolation = 1; instanceInterpolations = { M1 = 1; }; customParameters = ({ name = postscriptFontName; value = Legacy-Regular; }); });
    }
    """
    do {
        let legacy = try GlyphsFile.parse(data: Data(old.utf8))
        let modern = try GlyphsFile.parse(data: Data(GlyphsFile.serialize(legacy).utf8))
        check(modern.masters.first?.guides == legacy.masters.first?.guides
              && modern.masters.first?.guides.first?.locked == true,
              "guia de master conserva posição, ângulo, nome e bloqueio")
        check(modern.glyphs.first?.layers.first?.guides == legacy.glyphs.first?.layers.first?.guides
              && modern.glyphs.first?.layers.first?.guides.first?.y == 80
              && modern.glyphs.first?.extra["userData"] == .dict(["purpose": .string("test")]),
              "guia local e userData sobrevivem à conversão")
        check(modern.axes.map(\.tag) == ["wght"] && modern.customParameters.map(\.name) == ["Use Typo Metrics"]
              && modern.masters.first?.extra["customParameters"] == legacy.masters.first?.extra["customParameters"]
              && modern.instances.first?.extra["customParameters"] == legacy.instances.first?.extra["customParameters"],
              "parâmetros de fonte, master e instância ficam; Axes ganha só a forma v3")
        check(modern.property(.designers) == "João" && modern.propertyTranslations(.designers).first?.value == "Equipa"
              && modern.property(.copyrights) == "© Oficina" && modern.property(.designerURL) == "https://example.org/designer",
              "créditos v2 passam para propriedades v3 com as traduções existentes")
        var edited = legacy
        edited.setProperty(.copyrights, nil)
        edited.setProperty(.designers, "Nova equipa")
        let savedEdit = try GlyphsFile.parse(data: Data(GlyphsFile.serialize(edited).utf8))
        check(savedEdit.property(.copyrights) == nil && savedEdit.property(.designers) == "Nova equipa"
              && savedEdit.propertyTranslations(.designers).first?.value == "Equipa", "remoção e edição de créditos antes da conversão")
        let meta = modern.glyph(named: "A")?.extra
        check(["color", "note", "production", "script"].allSatisfy { meta?[$0] == legacy.glyph(named: "A")?.extra[$0] },
              "cor RGBA, nota, nome de produção e escrita sobrevivem à conversão")
        let instance = modern.instances.first?.extra
        check(instance?["weightClass"] == .number("100") && instance?["widthClass"] == .number("6")
              && ["isItalic", "linkStyle", "manualInterpolation", "instanceInterpolations"].allSatisfy {
                  instance?[$0] == legacy.instances.first?.extra[$0]
              }, "instância preserva classes numéricas, vínculo de estilo e interpolação manual")
        let part = modern.glyph(named: "A.alt")?.layers.first?.components.first
        check(part?.ref == "A" && part?.automaticAlignment == false && part?.extra["locked"] == .number("1")
              && part?.extra["anchor"] == .string("top_2") && part?.transform == [1, 0, 0, 1, 55, 20],
              "componente v2 mantém a posição manual, o bloqueio e a âncora escolhida na cópia v3")
        check(modern.gridStep == 5 && modern.extra["note"]?.text == "Preserve this note"
              && modern.extra["DisplayStrings"]?.array?.map(\.text) == ["A"],
              "grade, nota e abas de edição sobrevivem à gravação")
    } catch {
        check(false, "conversão de metadados: \(error)")
    }
}

private func runLegacyMasterMetricChecks() {
    section("Zonas, hastes e ângulos de masters Glyphs 2")
    let source = """
    { familyName = HintTest; fontMaster = (
        { id = L; xHeight = 490; alignmentZones = ("{0,-12}", "{490,13}", "{351,7}", "{351,-8}");
          horizontalStems = (35); verticalStems = (45,55); italicAngle = 11; },
        { id = B; xHeight = 500; alignmentZones = ("{351,-9}", "{500,15}");
          horizontalStems = (85,90); verticalStems = (100); }
    ); glyphs = (); }
    """
    do {
        var font = try GlyphsFile.parse(data: Data(source.utf8))
        func save(_ font: FontDocument) throws -> FontDocument {
            try GlyphsFile.parse(data: Data(GlyphsFile.serialize(font).utf8))
        }
        func zones(_ font: FontDocument, _ index: Int) -> [[Double]] {
            font.alignmentZones(of: font.masters[index]).map { [$0.position, $0.size] }
                .sorted { $0.lexicographicallyPrecedes($1) }
        }
        let copy = try save(font)
        check(zones(copy, 0) == [[0, -12], [351, -8], [351, 7], [490, 13]]
              && zones(copy, 1) == [[351, -9], [500, 15]],
              "zonas padrão e duas zonas na mesma coordenada conservam os valores por master")
        check(copy.stems.map(\.horizontal) == [true, true, false, false]
              && copy.stemValues(ofMaster: 0) == [35, 0, 45, 55] && copy.stemValues(ofMaster: 1) == [85, 90, 100, 0],
              "quantidades diferentes de hastes mantêm os eixos e as larguras corretos")
        check(copy.italicAngle(ofMaster: 0) == 11 && copy.italicAngle(ofMaster: 1) == 0,
              "ângulo itálico migra para a métrica do master correto")
        font.setAlignmentZone(0, master: 0, metric: "baseline")
        font.setAlignmentZone(18, master: 0, metric: "x-height")
        font.masters[0].xHeight = 512
        font.setItalicAngle(-7, master: 1)
        for i in font.stems.indices.reversed() { font.removeStem(at: i) }
        let edited = try save(font)
        check(zones(edited, 0) == [[351, -8], [351, 7], [512, 18]] && edited.italicAngle(ofMaster: 1) == -7
              && edited.stems.isEmpty && font.stemValues(of: font.masters[0]).vertical.isEmpty,
              "editar e remover zonas e hastes antes de salvar atualiza a cópia e a exportação")
    } catch {
        check(false, "conversão de métricas: \(error)")
    }
}

private func checkEmbeddedImage(in font: FontDocument, directory: URL) throws {
    let fm = FileManager.default
    let source = directory.appendingPathComponent("Source.glyphspackage")
    let copies = directory.appendingPathComponent("Subfolder")
    let package = copies.appendingPathComponent("Copy.glyphspackage")
    let flat = directory.appendingPathComponent("Flat.glyphs")
    let path = "Images/A ref.png"
    var linked = font
    let index = linked.glyphIndex(named: "A")!
    linked.glyphs[index].layers[0].extra["backgroundImage"] = .dict(["imagePath": .string(path)])
    try FontFile.write(linked, to: source)
    try fm.createDirectory(at: source.appendingPathComponent("Images"), withIntermediateDirectories: true)
    let bytes = Data([0x89, 0x50, 0x4E, 0x47])
    try bytes.write(to: source.appendingPathComponent(path))
    try fm.createDirectory(at: copies, withIntermediateDirectories: true)
    try FontFile.write(try FontFile.read(url: source), to: package, preserving: source)
    try fm.removeItem(at: source)
    try FontFile.write(try FontFile.read(url: package), to: package, preserving: package)
    try FontFile.write(try FontFile.read(url: package), to: flat, preserving: package)
    for doc in [package, flat] {
        let layer = try FontFile.read(url: doc).glyphs[index].layers[0]
        let imageURL = GlyphsReferenceImage(layer: layer)?.url(relativeTo: doc)
        check(imageURL?.standardizedFileURL.path == package.appendingPathComponent(path).standardizedFileURL.path
              && imageURL.flatMap { try? Data(contentsOf: $0) } == bytes,
              "imagem interna continua acessível em \(doc.lastPathComponent) depois de mover e regravar o pacote")
    }
}

private func runLegacyInstructionChecks() {
    section("Instruções e componentes de caminho do Glyphs 2")
    let source = """
    { familyName = LegacyHints; fontMaster = ({id = M;}); glyphs = ({
      glyphname = A; layers = ({layerId = M; color = 4; vertOrigin = 801; vertWidth = 1024; visible = 1;
        paths = ({closed = 1; nodes = ("0 0 LINE", "100 0 LINE", "0 100 LINE");});
        hints = (
          {type = Align; target = "{0,1}"; origin = "{0,2}"; horizontal = 1; stem = 2; options = 4;},
          {type = Anchor; origin = "{lsb}";},
          {type = Interpolate; origin = "{0,2,0}"; target = "{0,1,0,2}"; other1 = "{rsb}"; other2 = "{0,0}";},
          {type = Diagonal;}, {type = Delta; settings = {delta = (9,10);};}, {type = TTStem;},
          {type = Corner; name = _corner.serif; origin = "{0,1}"; scale = "{1.25,-1}";},
          {type = Flex; place = "{-2.25,21}";}, {type = Cap; name = _cap.end;}, {type = FutureHint; note = Test;}
        ); }); }); }
    """
    do {
        var doc = try GlyphsFile.parse(data: Data(source.utf8))
        let changed = doc.glyphs[0].layers[0].makeNodeFirst(path: 0, node: 0)
        let saved = try GlyphsFile.parse(data: Data(GlyphsFile.serialize(doc).utf8))
        let layer = saved.glyphs[0].layers[0]
        let records = layer.extra["hints"]?.array?.compactMap(\.dict) ?? []
        let types = ["TTShift", "TTSnap", "TTInterpolate", "TTDiagonal", "TTDelta", "TTStem", "Corner", "Flex", "Cap", "FutureHint"]
        check(records.compactMap { $0["type"]?.text } == types, "ordem e tipos de dez instruções preservados")
        guard records.count == types.count else { return }
        func parts(_ i: Int, _ key: String) -> [String]? { records[i][key]?.array?.compactMap(\.text) }
        check(changed && parts(0,"origin") == ["0","1"] && parts(0,"target") == ["0","0"]
              && records[0]["options"]?.text == "4" && records[0]["stem"]?.text == "2",
              "TTShift conserva opções e haste e acompanha os mesmos nós depois de mudar o início do contorno")
        check(parts(2,"origin") == ["0","1","0"] && parts(2,"target") == ["0","0","0","1"]
              && parts(2,"other2") == ["0","2"] && records[1]["origin"]?.text == "lsb" && records[2]["other1"]?.text == "rsb",
              "inflexões, interseções, pontos auxiliares e referências às margens sobrevivem à edição")
        check(records[4]["settings"]?.dict?["delta"]?.array?.count == 2
              && parts(6,"scale") == ["1.25","-1"] && parts(7,"place") == ["-2.25","21"]
              && records[9]["note"]?.text == "Test", "parâmetros de delta, escala do canto, posição e campos adicionais")
        check(layer.extra["color"]?.text == "4" && layer.extra["vertOrigin"]?.text == "801"
              && layer.extra["vertWidth"]?.text == "1024" && layer.extra["visible"]?.text == "1",
              "cor, métricas verticais e visibilidade da camada sobrevivem à cópia")
    } catch {
        check(false, "instruções do documento legado: \(error)")
    }
}

private func checkLegacyTransforms(in directory: URL) throws {
    let sample = """
    {familyName = Matrix; fontMaster = ({id = M;});
     glyphs = ({glyphname = A; layers = ({layerId = M; width = 500;});},
               {glyphname = B; layers = ({layerId = M; width = 500;
                  components = ({name = A; transform = "{1,0,2,0,75,10}";});});});}
    """
    let source = try GlyphsFile.parse(data: Data(sample.utf8))
    let memory = try GlyphsFile.parse(data: Data(GlyphsFile.serialize(source).utf8))
    check(memory.glyphs[1].layers[0].components.first?.transform == [1, 0, 2, 0, 75, 10],
          "a serialização em memória conserva a matriz sem decomposição")
    var valid = source
    valid.glyphs[1].layers[0].components[0].transform = [0, 0, 3, 4, 8, 9]
    var missing = source
    missing.glyphs[1].layers[0].components[0].ref = "Missing"
    var background = valid
    background.glyphs[1].layers[0].background = LayerBackground(components: missing.glyphs[1].layers[0].components)
    var image = valid
    image.glyphs[1].layers[0].extra["backgroundImage"] = .dict(["transform": .string("{0,2,0,1,3,4}")])
    for ext in ["glyphs", "glyphspackage"] {
        let destination = directory.appendingPathComponent("Matrix." + ext)
        try FontFile.write(valid, to: destination)
        let saved = try FontFile.read(url: destination)
        let matrix = saved.glyphs[1].layers[0].components.first?.transform ?? []
        check(matrix.count == 6 && zip(matrix, [0, 0, 3, 4, 8, 9]).allSatisfy { abs($0 - $1) < 1e-6 },
              "eixo colapsado representável volta intacto de .\(ext)")
        let file = ext == "glyphs" ? destination : destination.appendingPathComponent("fontinfo.plist")
        let bytes = try Data(contentsOf: file)
        for (example, item) in [(missing, "componente"), (background, "fundo"), (image, "imagem")] {
            var protected = false
            do {
                try FontFile.write(example, to: destination)
            } catch FontFileError.unsupportedTransform(let glyph, let layer, let reason) {
                protected = glyph == "B" && (layer + reason).contains(item)
            }
            let reopened = try FontFile.read(url: destination)
            check(protected && (try? Data(contentsOf: file)) == bytes && reopened == saved,
                  "matriz de \(item) não representável preserva o destino .\(ext) e identifica o glifo")
        }
    }
}

private func runLegacyFactorChecks() {
    section("Interpolação manual e campos tipados do formato 2")
    let text = """
    { familyName = Manual; fontMaster = (
        {id = L; weightValue = 100; ascender = 800; visible = "0";
         guideLines = ({position = "{10,20}"; alignment = right; locked = "1"; lockAngle = "0"; showMeasurement = "1";});},
        {id = H; weightValue = 200; ascender = 880;}
      );
      glyphs = (
        {glyphname = A; locked = "1"; layers = (
            {layerId = L; width = 500; vertWidth = 1000; vertOrigin = 40; visible = "0";
             anchors = ({name = top; position = "{100, 500}";});
             hints = ({type = STEM; horizontal = "0";});},
            {layerId = H; width = 700; vertWidth = 1200; vertOrigin = 80;
             anchors = ({name = top; position = "{300, 700}";});}
        );},
        {glyphname = B; layers = (
            {layerId = L; width = 600; components = ({name = A; alignment = -1; keepWeight = 2; locked = "1"; transform = "{1, 0, 0, 1, 10, 20}";});},
            {layerId = H; width = 800; components = ({name = A; alignment = -1; transform = "{1, 0, 0, 1, 50, 100}";});}
        );}
      );
      kerning = {L = {A = {B = -20;};}; H = {A = {B = -60;};};};
      vertKerning = {L = {A = {B = -40;};}; H = {A = {B = -80;};};};
      instances = (
        { name = Split; interpolationWeight = 150; manualInterpolation = "1";
          instanceInterpolations = {H = "{0.25, 0.75}"; L = "{0.75, 0.25}";}; },
        { name = Auto; interpolationWeight = 150; manualInterpolation = "0"; instanceInterpolations = {L = 1;}; },
        { name = Invalid; manualInterpolation = 1; instanceInterpolations = {L = "{0.2, bad}";}; }
      );
    }
    """
    do {
        let original = try GlyphsFile.parse(data: Data(text.utf8))
        let reopened = try GlyphsFile.parse(data: Data(GlyphsFile.serialize(original).utf8))
        let guide = reopened.masters.first?.extra["guides"]?.array?.first?.dict
        check(guide?["orientation"]?.text == "right" && guide?["alignment"] == nil
              && guide?["locked"] == .number("1") && guide?["lockAngle"] == .number("0")
              && guide?["showMeasurement"] == .number("1"), "orientação e opções de guia na cópia v3")
        let first = reopened.glyph(named: "A")
        let layer = first?.layer(for: "L")
        let component = reopened.glyph(named: "B")?.layer(for: "L")?.components.first
        check(reopened.masters.first?.extra["visible"] == .number("0") && first?.extra["locked"] == .number("1")
              && layer?.extra["visible"] == .number("0") && layer?.extra["hints"]?.array?.first?.dict?["horizontal"] == .number("0")
              && component?.extra["locked"] == .number("1") && component?.extra["keepWeight"] == .number("2"),
              "flags do master, glifo, camada, hint e componente são números, mantendo keepWeight")
        for font in [original, reopened] {
            let (result, problems) = try font.instanceFont(font.instances[0])
            let a = result.glyph(named: "A")?.layers.first
            check(problems.isEmpty && a?.width == 550 && a?.anchors.first?.x == 150 && a?.anchors.first?.y == 650
                  && result.glyph(named: "B")?.layers.first?.components.first?.transform == [1, 0, 0, 1, 20, 80],
                  "avanço, âncora e componente usam fatores por dimensão")
            check(result.primaryMaster?.ascender == 860 && a?.extra["vertWidth"]?.text == "1150"
                  && a?.extra["vertOrigin"]?.text == "70" && result.kerning["instance"]?["A"]?["B"] == -30
                  && result.kerning(master: "instance", left: "A", right: "B", direction: .topToBottom)?.value == -70,
                  "métricas e kerning de cada direção acompanham seus fatores")
            let automatic = try font.instanceFont(font.instances[1], only: ["A"]).font
            check(automatic.glyph(named: "A")?.layers.first?.width == 600,
                  "fatores guardados com interpolação manual desligada não substituem a localização")
        }
        do {
            _ = try reopened.instanceFont(reopened.instances[2])
            check(false, "rejeita fator incompleto")
        } catch InterpolationError.invalidFactors {
            check(reopened.instances[2].extra["instanceInterpolations"]?.dict?["L"]?.text == "{0.2, bad}",
                  "fator inválido é preservado ao salvar e rejeitado na interpolação")
        }
    } catch {
        check(false, "interpolação manual de instância v2: \(error)")
    }
}
