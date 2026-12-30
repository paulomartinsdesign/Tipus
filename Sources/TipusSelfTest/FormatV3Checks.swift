import Foundation
import TipusCore

private func nearlyEqual(_ a: [Double], _ b: [Double], _ eps: Double = 1e-6) -> Bool {
    a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) <= eps }
}

/// The document with every object's unknown keys removed (modeled data only).
func withoutExtras(_ font: FontDocument) -> FontDocument {
    var f = font
    f.extra = [:]
    for i in f.masters.indices { f.masters[i].extra = [:] }
    for i in f.instances.indices { f.instances[i].extra = [:] }
    for i in f.features.indices { f.features[i].extra = [:] }
    for i in f.classes.indices { f.classes[i].extra = [:] }
    for g in f.glyphs.indices {
        f.glyphs[g].extra = [:]
        for l in f.glyphs[g].layers.indices {
            var layer = f.glyphs[g].layers[l]
            layer.extra = [:]
            for p in layer.paths.indices {
                layer.paths[p].extra = [:]
                for n in layer.paths[p].nodes.indices { layer.paths[p].nodes[n].extra = nil }
            }
            for c in layer.components.indices { layer.components[c].extra = [:] }
            for a in layer.anchors.indices { layer.anchors[a].extra = [:] }
            f.glyphs[g].layers[l] = layer
        }
    }
    return f
}

/// Same outline data, with component matrices compared to 1e-6.
func sameLayers(_ a: Glyph, _ b: Glyph) -> Bool {
    guard a.layers.count == b.layers.count else { return false }
    return zip(a.layers, b.layers).allSatisfy { la, lb in
        la.layerId == lb.layerId && la.width == lb.width && la.paths == lb.paths
            && la.anchors == lb.anchors
            && la.components.map(\.ref) == lb.components.map(\.ref)
            && zip(la.components, lb.components).allSatisfy { nearlyEqual($0.transform, $1.transform) }
    }
}

/// Glyphs 3 specifics: transforms, unicode, anchors, metrics, kerning, writer output.
func runFormatV3Checks() {
    section("Formato Glyphs 3")

    let cases: [Glyphs3Transform] = [
        Glyphs3Transform(x: 110, y: 230),
        Glyphs3Transform(x: 5, y: -7, scaleX: 1.2, scaleY: 0.8, angle: 30),
        Glyphs3Transform(x: 600, scaleX: -1),
        Glyphs3Transform(scaleX: 0.9, scaleY: 1.1, angle: -15, slantX: 12),
    ]
    let decomposed = cases.map { Glyphs3Transform(matrix: $0.matrix) }
    check(zip(cases, decomposed).allSatisfy { c, d in
        d.map { nearlyEqual($0.matrix, c.matrix, 1e-9) } ?? false
    }, "transform v3: compor/decompor (deslocamento, rotação, espelho, slant)")
    check(decomposed[2]?.angle == 0 && decomposed[2]?.scaleX == -1, "espelho vira scale (-1,1), sem angle")
    let rotated = Glyphs3Transform(scaleX: 0.5, scaleY: 0.5, angle: 10)
    let precise = Glyphs3Transform(scaleX: 0.5000000123456789, scaleY: 0.499999987654321)
    check([rotated, precise].allSatisfy { Glyphs3Transform(matrix: $0.matrix) == $0 },
          "a rotação conserva a escala exata sem arredondar valores vizinhos")

    let extraMatrices: [[Double]] = [[1, 1, 0, 1, 25, -15], [1, 1, -1, 0, 5, 6], [0, 0, 3, 4, 8, 9]]
    check(extraMatrices.allSatisfy { matrix in
        Glyphs3Transform(matrix: matrix).map { nearlyEqual($0.matrix, matrix, 1e-9) } == true
    }, "matrizes com cisalhamento vertical ou eixo colapsado conservam a transformação")

    let text = """
    {
    .formatVersion = 3;
    familyName = V3;
    metrics = ({type = ascender;},{filter = "category == \\"letter\\"";type = "x-height";},
               {type = "x-height";},{type = descender;});
    fontMaster = ({id = m1; name = Regular; metricValues = ({pos = 750;},{pos = 480;},{pos = 500;},{pos = -250;});});
    glyphs = (
    {glyphname = A; unicode = 65; layers = ({layerId = m1; width = 600;
        anchors = ({name = top; pos = (300,700);},{name = origin;});
        shapes = ({closed = 1; nodes = ((0,0,l),(300,700,ls),(600,0,l));});});},
    {glyphname = Aring; unicode = (197,8491); layers = ({layerId = m1; width = 600;
        shapes = ({ref = A;},{ref = ring; pos = (100,20); angle = 90; scale = (2,1);});});}
    );
    kerningLTR = {m1 = {A = {V = -40;};};};
    }
    """
    do {
        let font = try GlyphsFile.parse(data: Data(text.utf8))
        let master = font.masters[0]
        check(master.ascender == 750 && master.descender == -250, "metricValues: ascender/descender")
        check(master.xHeight == 500, "metricValues: x-height sem filtro tem prioridade")
        check(font.glyph(named: "A")?.unicode == 0x41, "unicode decimal (65 = A)")
        check(font.glyph(named: "Aring")?.unicode == 197, "unicode em lista usa o primeiro")
        let a = font.glyph(named: "A")!.layers[0]
        check(a.paths[0].nodes.map(\.smooth) == [false, true, false], "nó smooth (ls)")
        check(a.anchors == [Anchor(name: "top", x: 300, y: 700), Anchor(name: "origin", x: 0, y: 0)],
              "anchors pos=(x,y) e pos ausente = origem")
        let ring = font.glyph(named: "Aring")!.layers[0].components[1]
        let p = ring.apply(x: 10, y: 0)
        check(abs(p.x - 100) < 1e-9 && abs(p.y - 40) < 1e-9, "componente pos/angle/scale aplicado")
        check(font.kerning["m1"]?["A"]?["V"] == -40, "kerningLTR lido")

        let out = GlyphsFile.serialize(font)
        check(out.contains("(300,700,ls)") && !out.contains("LINE"), "writer grava nós (x,y,tipo)")
        check(out.contains("pos = (100,20)") && out.contains("angle = 90") && out.contains("scale = (2,1)"),
              "writer grava pos/angle/scale")
        check(out.contains("unicode = 65;") && out.contains("kerningLTR") && out.contains("metricValues"),
              "writer grava unicode decimal, kerningLTR, metricValues")
        let again = try GlyphsFile.parse(data: Data(out.utf8))
        check(again.masters == font.masters && again.kerning == font.kerning
                && zip(again.glyphs, font.glyphs).allSatisfy { $0.unicode == $1.unicode && sameLayers($0, $1) },
              "round-trip do trecho v3")
    } catch {
        check(false, "parser v3 lançou erro: \(error)")
    }

    // The glyphsLib test font exists in both formats with the same content.
    do {
        // Each format has its own extra keys, so only modeled data is compared.
        let v2 = withoutExtras(try GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans.glyphs")))
        let v3 = withoutExtras(try GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans3.glyphs")))
        check(v2.masters == v3.masters, "UnitTestSans v2 × v3: mesmos masters e métricas")
        let common = v3.glyphs.compactMap { g in v2.glyph(named: g.name).map { (g, $0) } }
        check(common.count == v3.glyphs.count, "UnitTestSans v2 × v3: \(common.count) glifos em comum")
        let unicodeDiff = common.filter { $0.0.unicode != $0.1.unicode }.map(\.0.name)
        check(unicodeDiff.isEmpty, "UnitTestSans v2 × v3: mesmos unicodes \(unicodeDiff)")
        let layerDiff = common.filter { !sameLayers($0.0, $0.1) }.map(\.0.name)
        check(layerDiff.isEmpty, "UnitTestSans v2 × v3: mesmos contornos, componentes e anchors \(layerDiff)")
        check(v2.kerning == v3.kerning && !v3.kerning.isEmpty, "UnitTestSans v2 × v3: mesmo kerning")
    } catch {
        check(false, "fixtures v2/v3 lançaram erro: \(error)")
    }
}
