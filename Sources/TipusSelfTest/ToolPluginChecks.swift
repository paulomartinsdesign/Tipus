import Foundation
import TipusCore

func runToolPluginChecks() {
    section("Plugins de ferramenta")
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    do {
        let bundle = try PluginLoader.install(fixturesURL.appendingPathComponent("Plugins/DiamondTool.gsplugin"), into: root)
        guard let item = PluginInfo(bundle: bundle)?.item, let python = ScriptRunner.findPython() else {
            check(false, "plugin de ferramenta instalado e Python disponível")
            return
        }
        var layer = Layer(layerId: "regular")
        layer.components = [Component(ref: "base")]
        layer.paths = [OutlinePath(closed: false, nodes: [Node(x: 0, y: 0, type: .line), Node(x: 2, y: 5, type: .line)])]
        layer.shapeOrder = "CP"
        func run(_ gesture: ToolGesture) throws -> Layer {
            try ToolPluginRunner.editedLayer(script: item.script, glyph: "á", layer: layer, gesture: gesture, python: python)
        }
        let drag = ToolGesture(start: CGPoint(x: 110, y: 220), end: CGPoint(x: 10, y: 20), modifiers: ["shift"])
        let drawn = try run(drag)
        let points = drawn.paths.last?.nodes.map { CGPoint(x: $0.x, y: $0.y) }
        check(item.kind == .tool && drawn.shapeOrder == "CPP" && drawn.paths.last?.closed == true &&
              points == [CGPoint(x: 10, y: 120), CGPoint(x: 60, y: 20), CGPoint(x: 110, y: 120), CGPoint(x: 60, y: 220)],
              "plugin Losango transforma arraste invertido em contorno e preserva a ordem das formas")
        let click = ToolGesture(start: .zero, end: .zero)
        let clicked = try run(click)
        let flat = try run(ToolGesture(start: .zero, end: CGPoint(x: 50, y: 0)))
        check(clicked.paths.last?.nodes.first?.x == -20 && flat == layer, "clique usa o tamanho padrão e arraste sem altura preserva a camada")
        let code = """
        def apply(glyph, layer, gesture, edit):
            assert glyph == "á" and "shift" in gesture["modifiers"]
            edit.anchor("top", 2, 7)
            edit.anchor("top", *gesture["end"])
            edit.move_node(0, 1, 40, 80)
        """
        try code.write(to: item.script, atomically: true, encoding: .utf8)
        let moved = try run(drag)
        check(moved.anchors == [Anchor(name: "top", x: 10, y: 20)] &&
              moved.paths[0].nodes[1] == Node(x: 40, y: 80, type: .line), "plugin recebe o modificador e edita uma âncora e um nó")
        try (code + "\n    edit.move_node(3, 7, 0, 0)").write(to: item.script, atomically: true, encoding: .utf8)
        do {
            _ = try run(drag)
            check(false, "comando inválido rejeita o gesto")
        } catch {
            check(error.localizedDescription.contains("Nó inexistente") && layer.anchors.isEmpty, "comando inválido rejeita o gesto por inteiro")
        }
    } catch { check(false, "plugin de ferramenta: \(error)") }
}
