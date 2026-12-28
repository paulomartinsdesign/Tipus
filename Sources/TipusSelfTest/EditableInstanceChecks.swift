import Foundation
import TipusCore

func runEditableInstanceChecks() {
    section("Instância editável")
    var font = FontDocument(familyName: "Editable", masters: [
        FontMaster(id: "L", name: "Light"), FontMaster(id: "H", name: "Heavy")
    ])
    font.axes = [Axis(name: "Weight", tag: "wght")]
    font.instances = [Instance(name: "Split", axesValues: [150])]
    font.instances[0].extra = ["manualInterpolation": .number("1"), "instanceInterpolations": .dict([
        "L": .string("{0.75,0.25}"), "H": .string("{0.25,0.75}")
    ])]
    font.instances[0].customParameters = [
        CustomParameter(name: "Replace Feature", value: .string("liga; sub A A by B;")),
        CustomParameter(name: "Remove Features", value: .string("liga"), disabled: true),
        CustomParameter(name: "Reencode Glyphs", value: .string("B=0043"))
    ]
    font.features = [Feature(tag: "liga", code: "sub A B by B;")]
    var a = Glyph(name: "A", unicode: 65), b = Glyph(name: "B", unicode: 66)
    let hints: PlistValue = .array([.dict(["type": .string("TTSnap"), "origin": .array([.number("0"), .number("0")])])])
    for (i, id) in ["L", "H"].enumerated() {
        font.masters[i].axesValues = [Double(100 + 100 * i)]
        font.setItalicAngle(Double(i * 12), master: i)
        let offset = Double(i * 80)
        var layer = Layer(layerId: id, width: 500 + offset)
        layer.anchors = [Anchor(name: "top", x: 50 + offset, y: 600 + offset)]
        layer.paths = [OutlinePath(closed: true, nodes: [
            Node(x: 0, y: 0, type: .line), Node(x: 0, y: 500 + offset, type: .line),
            Node(x: 150 + offset, y: 0, type: .line)
        ])]
        layer.extra["vertWidth"] = .number(String(900 + i * 100))
        layer.extra["hints"] = hints
        layer.background = LayerBackground(paths: layer.paths)
        a.layers.append(layer)
        var color = layer
        color.layerId = id + "-paint"
        color.associatedMasterId = id
        color.extra = ["attr": .dict(["colorPalette": .number("0")])]
        a.layers.append(color)
        var base = Layer(layerId: id)
        base.components = [Component(ref: "A", transform: [1, 0, 0, 1, offset, offset])]
        b.layers.append(base)
    }
    font.glyphs = [a, b]
    let manager = FileManager.default
    let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? manager.removeItem(at: root) }
    do {
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("One.glyphs")
        try FontFile.writeEditableInstance(font, at: 0, to: file, source: nil)
        let copy = try FontFile.read(url: file)
        guard let layer = copy.glyph(named: "A")?.layers.first, let color = copy.glyph(named: "A")?.layers.last,
              let style = copy.instances.first else { return check(false, "Instância incompleta") }
        check(copy.masters.count == 1 && copy.instances.count == 1 && copy.masters[0].axesValues == [150]
              && copy.italicAngle(ofMaster: 0) == 9, "Localização da instância e ângulo Y no master único")
        check(layer.width == 520 && layer.anchors.first?.x == 70 && layer.anchors.first?.y == 660
              && layer.extra["vertWidth"]?.text == "975", "Âncoras e avanços X/Y independentes")
        check(layer.extra["hints"] == hints && layer.background == nil && font.glyphs[0].layers[0].background != nil,
              "Hints do master de origem sem incluir o fundo de outro desenho")
        check(copy.glyph(named: "B")?.layers.first?.components.first?.transform == [1, 0, 0, 1, 20, 60],
              "Componente mantém a referência e o deslocamento interpolado")
        check(color.associatedMasterId == copy.masters[0].id && color.colorPaletteIndex() == 0
              && color.paths.first?.nodes.last?.x == 170, "Camada de paleta vinculada ao novo master")
        check(copy.features.first?.code == "sub A A by B;" && copy.glyph(named: "B")?.unicodes == [67, 66]
              && style.customParameters == [font.instances[0].customParameters[1]], "Substituições aplicadas uma vez e parâmetro inativo preservado")

        let before = try Data(contentsOf: file)
        var broken = font
        broken.glyphs[0].layers[2].paths = []
        do {
            try FontFile.writeEditableInstance(broken, at: 0, to: file, source: nil)
            check(false, "Bloquear fonte incompleta")
        } catch EditableInstanceError.incomplete(let problems) {
            check(problems.contains { $0.contains("A") } && (try? Data(contentsOf: file)) == before,
                  "Incompatibilidade indica o glifo e conserva o arquivo existente")
        }
        let hardLink = root.appendingPathComponent("Link.glyphs")
        try manager.linkItem(at: file, to: hardLink)
        do {
            try FontFile.writeEditableInstance(font, at: 0, to: hardLink, source: nil, legacySource: file)
            check(false, "Bloquear link do original")
        } catch EditableInstanceError.sameSource {
            check(true, "O link físico do original legado também é protegido")
        }
        let alias = root.appendingPathComponent("Alias.glyphs")
        try manager.createSymbolicLink(at: alias, withDestinationURL: file)
        do {
            try FontFile.writeEditableInstance(font, at: 0, to: alias, source: file)
            check(false, "Bloquear alias do original")
        } catch EditableInstanceError.sameSource {
            check(true, "Link simbólico do documento aberto também é protegido")
        }
        broken = font
        broken.instances[0].extra["type"] = .string("variable")
        check((try? broken.editableInstance(at: 0)) == nil, "Instância variável não vira uma localização arbitrária")
        broken = font
        broken.sourceFormatVersion = 4
        check((try? broken.editableInstance(at: 0)) == nil, "Projeto de versão posterior mantém a proteção de gravação")
    } catch { check(false, "Instância editável — \(error)") }
}
