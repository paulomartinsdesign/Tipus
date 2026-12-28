import CoreText
import Foundation
import TipusCore

func runGradientChecks() {
    section("Gradientes COLR v1")
    do {
        let font = try GlyphsFile.parse(url: fixturesURL.appendingPathComponent("Color/Gradients.glyphs"))
        let groups = try font.glyphs[0].paintGroups(masterID: "m01")
        let radial = try font.glyphs[1].paintGroups(masterID: "m01")
        guard groups.count == 2, case .linear(let p, let q, let stops) = groups[0].paint,
              radial.count == 1, case .radial(let center, let radius, _) = radial[0].paint else {
            return check(false, "leitura das camadas Color")
        }
        check(p.x == 50 && p.y == 0 && q.x == 550 && q.y == 700 && stops.map(\.offset) == [0, 0.375, 1]
              && stops[1].color.alpha == 180, "gradiente linear por coordenadas relativas e parada semitransparente")
        check(center.x == 300 && center.y == 350 && abs(radius - hypot(250.0, 350.0)) < 0.001,
              "gradiente circular alcança o canto mais distante")
        check(groups[1].paint == .solid(PaletteColor(red: 248, green: 248, blue: 248)),
              "segunda máscara tem preenchimento sólido em escala de cinza")
        let ttf = try TTFExporter.data(for: font), otf = try OTFExporter.data(for: font)
        check([ttf, otf].allSatisfy { CTFontManagerCreateFontDescriptorFromData($0 as CFData) != nil },
              "CoreText abre TTF e OTF com COLR v1")
        var components = font
        func add(_ name: String, ref: String, matrix: [Double] = [1, 0, 0, 1, 0, 0]) {
            var color = Layer(layerId: name + ".paint")
            color.associatedMasterId = "m01"
            color.extra["attr"] = .dict(["color": .number("1")])
            color.components = [Component(ref: ref, transform: matrix)]
            components.glyphs.append(Glyph(name: name, layers: [Layer(layerId: "m01"), color]))
        }
        add("C", ref: "D", matrix: [-1, 0, 0, 1, 610, 0])
        add("D", ref: "A", matrix: [0, 0.5, -0.5, 0, 0.25, 10])
        let graph = try ColorPaintGraph(font: components, glyph: components.glyphs[2], masterID: "m01")
        check(graph.paints.count == 3 && graph.paints["A"]?.count == 2,
              "grafo da prévia alcança apenas as bases usadas, inclusive referências futuras")
        let binaries = try [TTFExporter.data(for: components), OTFExporter.data(for: components)]
        check(binaries.allSatisfy { CTFontManagerCreateFontDescriptorFromData($0 as CFData) != nil },
              "Core Text aceita componentes coloridos aninhados no TTF e OTF")
        func refused(_ document: FontDocument) -> Bool {
            (try? TTFExporter.data(for: document)) == nil && (try? OTFExporter.data(for: document)) == nil
        }
        var bad = components
        bad.glyphs[3].layers[1].components[0].ref = "C"
        check(refused(bad) && (try? ColorPaintGraph(font: bad, glyph: bad.glyphs[2], masterID: "m01")) == nil,
              "ciclo indireto bloqueado na prévia e na exportação")
        bad = components
        bad.glyphs[0].export = false
        check(refused(bad), "base colorida fora da exportação não cria referência sem destino")
        bad = components
        bad.glyphs[3].layers[1].components[0].ref = "missing"
        check(refused(bad), "componente ausente impede exportação parcial")
        bad = components
        bad.glyphs[2].layers[1].components[0].transform[4] = 32768
        check(refused(bad), "translação fora da matriz 16.16 é recusada")
        bad = components
        bad.glyphs[0].layers.removeLast()
        bad.glyphs[0].layers[0].components = [Component(ref: "A")]
        check(refused(bad), "contorno monocromático com ciclo não cria traço parcial")
        var collision = font
        var existing = font.glyphs[0]
        existing.layers = [existing.layers[0]]
        existing.name = "A.color0"
        existing.unicodes = []
        collision.glyphs.append(existing)
        let renamed = try TTFExporter.data(for: collision)
        check(renamed.range(of: Data("A.color0.alt".utf8)) != nil, "máscara não substitui um glifo existente")

        var multi = font
        multi.axes = [Axis(name: "Weight", tag: "wght")]
        multi.masters[0].axesValues = [0]
        var heavy = multi.masters[0]
        heavy.id = "m02"
        heavy.name = "Bold"
        heavy.axesValues = [100]
        multi.masters.append(heavy)
        for g in multi.glyphs.indices {
            let copies = multi.glyphs[g].layers.map { layer in
                var copy = layer
                copy.layerId = layer.isPaintLayer ? layer.layerId + ".bold" : heavy.id
                copy.associatedMasterId = layer.isPaintLayer ? heavy.id : nil
                for i in copy.paths.indices {
                    for j in copy.paths[i].nodes.indices {
                        copy.paths[i].nodes[j].x += 100
                        copy.paths[i].nodes[j].y += 80
                    }
                }
                return copy
            }
            multi.glyphs[g].layers += copies
        }
        let middle = Instance(name: "Medium", axesValues: [50])
        let proof = try multi.instanceFont(middle)
        let fills = try proof.font.glyphs[0].paintGroups(masterID: "instance")
        guard let fill = fills.first, case .linear(let a, let b, let mixedStops) = fill.paint else {
            return check(false, "gradiente na instância")
        }
        check(proof.problems.isEmpty && a.x == 100 && a.y == 40 && b.x == 600 && b.y == 740 && stops == mixedStops,
              "a instância interpola a geometria e recalcula o gradiente sem alterar a paleta")
        var colorMix = multi
        for g in [0, 1] {
            let index = 1 + 2 * g
            colorMix.glyphs[0].layers[index].components = [
                Component(ref: "B", transform: [1, 0, 0, 1, Double(g * 40), Double(g * 100)])]
        }
        let mixed = try colorMix.instanceFont(middle)
        check(mixed.problems.isEmpty && mixed.font.glyphs[0].layers[1].components.first?.transform == [1, 0, 0, 1, 20, 50],
              "interpolação de componente de cor nas duas coordenadas")
        colorMix.glyphs[0].layers[3].shapeOrder = "CPP"
        let order = try colorMix.instanceFont(middle)
        check(order.problems.first?.contains("Color") == true, "ordens de pintura incompatíveis são diagnosticadas")
        multi.glyphs[0].layers[3].paths[0].extra.removeValue(forKey: "attr")
        let incompatible = try multi.instanceFont(middle)
        check(incompatible.problems.count == 1 && incompatible.problems[0].contains("Color"),
              "atributos incompatíveis entre mestras produzem diagnóstico")
        let exact = try multi.instanceFont(Instance(name: "Regular", axesValues: [0]))
        check(exact.problems.isEmpty, "a mestra com peso zero não interfere nos preenchimentos")

        func rejects(_ key: String, _ value: PlistValue) -> Bool {
            var broken = font
            var attr = broken.glyphs[0].layers[1].paths[0].extra["attr"]!.dict!
            var gradient = attr["gradient"]!.dict!
            gradient[key] = value
            attr["gradient"] = .dict(gradient)
            broken.glyphs[0].layers[1].paths[0].extra["attr"] = .dict(attr)
            return (try? TTFExporter.data(for: broken)) == nil && (try? OTFExporter.data(for: broken)) == nil
        }
        check(rejects("end", .array([.number("0"), .number("0")])), "rejeita eixo linear de comprimento zero")
        check(rejects("end", .array([.number("200"), .number("1")])), "rejeita coordenada fora do intervalo COLR")
        check(rejects("type", .string("unknown")), "tipo de gradiente desconhecido não vira preenchimento sólido")
        let attrs = font.glyphs[0].layers[1].paths[0].extra["attr"]!.dict!
        let line = attrs["gradient"]!.dict!["colors"]!.array!
        check(rejects("colors", .array(line.reversed())), "rejeita paradas em ordem decrescente")
        check(rejects("colors", .array([line[0], .array([.array([.string("nan"), .number("255")]), .number("1")])])),
              "rejeita canal de cor não finito")
    } catch {
        check(false, "gradientes: \(error.localizedDescription)")
    }
}
