import Foundation
import TipusCore

func runTrueTypeHintChecks() {
    section("Instruções TrueType manuais")
    var layer = Layer(layerId: "master")
    layer.paths = [OutlinePath(closed: true, nodes: [(40, 0), (40, 700), (180, 350), (500, 700), (500, 0), (210, 90)].map {
        Node(x: Double($0.0), y: Double($0.1), type: .line)
    })]
    layer.components = [Component(ref: "base")]
    layer.shapeOrder = "CP"
    let opaque: [PlistValue] = [
        .dict(["type": .string("TTDelta"), "origin": .string("lsb")]),
        .dict(["type": .string("TTStem"), "origin": .string("rsb"), "target": .array([.number("1"), .number("3")])]),
        .dict(["type": .string("Extension"), "options": .number("7")])
    ]
    layer.extra["hints"] = .array(opaque)
    let nodes = (0..<6).map { NodeIndex(path: 0, node: $0) }
    check(!layer.addTrueTypeHint(.shift, horizontal: true, nodes: [nodes[0], nodes[1]])
          && !layer.addTrueTypeHint(.snap, horizontal: true, nodes: [NodeIndex(path: 0, node: 99)]),
          "recusa deslocar sem referência e índices inexistentes")
    check(layer.addTrueTypeHint(.snap, horizontal: true, nodes: [nodes[0]])
          && !layer.addTrueTypeHint(.snap, horizontal: true, nodes: [nodes[0]])
          && layer.addTrueTypeHint(.stem, horizontal: true, nodes: [nodes[1], nodes[0]]),
          "Snap e Stem respeitam o ponto tocado mesmo com seleção invertida")
    check(layer.addTrueTypeHint(.shift, horizontal: true, nodes: [nodes[3], nodes[1]])
          && layer.addTrueTypeHint(.interpolate, horizontal: true, nodes: [nodes[1], nodes[2], nodes[0]]),
          "Shift usa uma referência e Interpolate usa duas")
    let records = layer.extra["hints"]!.array!
    check(records.last?.dict?["other1"]?.array?.compactMap(\.text) == ["1", "1"]
          && records.last?.dict?["target"]?.array?.compactMap(\.text) == ["1", "2"],
          "índices contam componentes intercalados nas instruções TrueType")
    var changed = layer
    check(!changed.retargetTrueTypeHint(at: 3, to: nodes[3]) && changed == layer,
          "alteração inválida deixa a camada intacta")
    check(changed.retargetTrueTypeHint(at: 3, to: nodes[5])
          && changed.trueTypeHints[1].hint.origin == nodes[5] && changed.trueTypeHints[3].hint.origin == nodes[5],
          "trocar a referência reposiciona as ligações dependentes")
    check(changed.removeTrueTypeHints(touching: [nodes[5]]) == 3 && changed.trueTypeHints.count == 1
          && Array(changed.extra["hints"]!.array!.prefix(3)) == opaque,
          "remoção localizada mantém extensões, deltas e referências às margens")
    func positions(_ layer: Layer) -> [[CGPointLike]] {
        layer.trueTypeHints.map { entry in entry.hint.nodes.map { layer.paths[$0.path].nodes[$0.node].point } }
    }
    let expected = positions(layer)
    var inserted = layer
    inserted.paths[0].nodes.insert(Node(x: 5, y: 600, type: .line), at: 1)
    inserted.keepCornerHints(after: layer)
    check(positions(inserted) == expected, "inserir nó conserva as três referências da interpolação")
    var reversed = layer
    reversed.paths[0] = layer.paths[0].reversed()
    reversed.keepCornerHints(after: layer)
    check(positions(reversed) == expected, "inverter contorno conserva as ligações")
    var rotated = layer
    _ = rotated.makeNodeFirst(path: 0, node: 1)
    rotated.keepCornerHints(after: layer)
    check(positions(rotated) == expected, "trocar início não remapeia duas vezes as mesmas instruções")
    var deleted = layer
    deleted.paths[0].nodes.remove(at: 2)
    deleted.keepCornerHints(after: layer)
    check(deleted.trueTypeHints.map { $0.hint.kind } == [.snap, .stem, .shift],
          "excluir o alvo da interpolação remove apenas a instrução afetada")
    var legacy = layer
    legacy.extra["hints"] = .array([.dict(["type": .string("Anchor"), "origin": .string("{1, 2}"),
                                            "horizontal": .string("1")])])
    check(legacy.trueTypeHints.first?.hint.origin == nodes[2] && legacy.trueTypeHints.first?.hint.kind == .snap,
          "reconhece Anchor com índice de nó legado")

    var rounding = layer
    let firstStem = rounding.trueTypeHints[1].index
    check(rounding.trueTypeRounding(at: firstStem) == .off
          && rounding.setTrueTypeRounding(.down, horizontal: true, targets: [nodes[1]]) == 1
          && rounding.trueTypeRounding(at: firstStem) == .down
          && rounding.trueTypeRounding(at: rounding.trueTypeHints[2].index) == .off,
          "o arredondamento atua no alvo e preserva as ligações que partem do mesmo nó")
    check(rounding.setTrueTypeRounding(.up, horizontal: false, targets: [nodes[1]]) == 0
          && rounding.setTrueTypeRounding(.grid, horizontal: true, targets: [nodes[1]]) == 1
          && rounding.extra["hints"]?.array?[firstStem].dict?["options"] == nil,
          "cada eixo é independente e a grade usa a forma canônica")
    var custom = layer
    var raw = custom.extra["hints"]!.array!
    var stem = raw[firstStem].dict!
    stem["options"] = .number("128")
    raw[firstStem] = .dict(stem)
    custom.extra["hints"] = .array(raw)
    check(custom.setTrueTypeRounding(.grid, horizontal: true, targets: [nodes[1]]) == 0
          && custom.extra["hints"] == .array(raw), "opções compostas são mantidas intactas")
    do {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        let font = FontDocument(familyName: "TT Proof", masters: [FontMaster(id: "master", name: "Regular")],
                                glyphs: [Glyph(name: "A", unicode: 65, layers: [layer]),
                                         Glyph(name: "base", layers: [Layer(layerId: "master")])])
        let result = try FontExport.export(font: font, savedFile: nil, isModified: true,
                                           format: .ttf, to: file, backend: .native)
        check(result.files.count == 1 && result.notes.contains { $0.contains("4/6") && $0.contains("Regular / A") },
              "compila quatro instruções válidas e avisa sobre as duas referências não suportadas")
        var plain = font
        plain.glyphs[0].layers[0].extra["hints"] = .array(Array(records.dropFirst(opaque.count)))
        var notes: [String] = []
        let bytes = try TTFExporter.data(for: plain, notes: &notes)
        let stemBytes = Data([0x00, 0x18, 0xb0, 0, 0x2f, 0xb0, 0, 0x10, 0xb0, 1, 0xc0])
        check(notes.isEmpty && bytes.range(of: stemBytes) != nil, "TTF contém instruções de Snap e Stem para pontos reais")
        let automatic = try FontExport.export(font: plain, savedFile: nil, isModified: true, format: .ttf,
                                              to: file, fontmake: nil)
        check(automatic.backend == .native && automatic.notes.contains { $0.contains("nativo selecionado") },
              "modo automático usa o compilador nativo para o TTF manual")
    } catch { check(false, error.localizedDescription) }
}
