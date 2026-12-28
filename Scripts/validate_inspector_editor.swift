import AppKit
@testable import Tipus
import TipusCore

let _ = NSApplication.shared
NSApp.appearance = NSAppearance(named: .aqua)
func check(_ ok: Bool, _ message: String) {
    guard ok else { print("FAILED", message); exit(1) }
    print("pass", message)
}
func find<T: NSView>(_ type: T.Type, in root: NSView) -> [T] {
    (root as? T).map { [$0] } ?? root.subviews.flatMap { find(type, in: $0) }
}
var layer = Layer(layerId: "M", width: 600)
var open = OutlinePath.rectangle(x0: 300, y0: 20, x1: 400, y1: 60)
open.closed = false
layer.paths = [.rectangle(x0: 0, y0: 0, x1: 100, y1: 200),
               .rectangle(x0: 50, y0: 100, x1: 200, y1: 300), open]
layer.anchors = [Anchor(name: "top", x: 100, y: 310)]
var base = Layer(layerId: "M", width: 300)
base.paths = [.rectangle(x0: 0, y0: 0, x1: 80, y1: 100)]
layer.components = [Component(ref: "acute", transform: [1, 0, 0, 1, 200, 430])]
var curved = Layer(layerId: "M", width: 600)
curved.paths = [.ellipse(x0: 100, y0: 100, x1: 500, y1: 500)]
let font = FontDocument(familyName: "Inspector", masters: [FontMaster(id: "M", name: "Regular")],
                        glyphs: [Glyph(name: "Aacute", unicode: 193, layers: [layer]), Glyph(name: "acute", layers: [base]),
                                 Glyph(name: "O", unicode: 79, layers: [curved])])
let session = FontSession(font: font)
let controller = MainWindowController(session: session)
controller.openGlyphInEditor(0)
let window = controller.window!
let inspector = controller.inspector!
let palette = inspector.palette
func layout() { window.contentView!.layoutSubtreeIfNeeded() }
func field(_ label: String) -> NSTextField {
    find(NSTextField.self, in: palette).first { $0.toolTip == label }!
}
func click(_ label: String) {
    guard let button = find(NSButton.self, in: palette).first(where: { $0.toolTip == label || $0.toolTip?.hasPrefix(label + " (") == true }) else {
        print("FAILED missing button", label); exit(1)
    }
    button.performClick(nil)
    layout()
}
func select(_ path: Int) {
    session.selection = Set(layer.paths[path].nodes.indices.map { NodeRef(path: path, node: $0) })
    layout()
}
func sample(_ name: String, dark: Bool = false) {
    guard let folder = ProcessInfo.processInfo.environment["TIPUS_INSPECTOR_SAMPLES"] else { return }
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    layout()
    let doc = find(NSScrollView.self, in: inspector).first!.documentView!
    let bitmap = doc.bitmapImageRepForCachingDisplay(in: doc.bounds)!
    window.effectiveAppearance.performAsCurrentDrawingAppearance {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        UI.inspectorBackground.setFill()
        doc.bounds.fill()
        NSGraphicsContext.restoreGraphicsState()
        doc.cacheDisplay(in: doc.bounds, to: bitmap)
    }
    let url = URL(fileURLWithPath: folder).appendingPathComponent(name + ".png")
    try! bitmap.representation(using: .png, properties: [:])!.write(to: url)
    window.appearance = NSAppearance(named: .aqua)
}
layout()
let component = inspector.componentInspector
let selection = inspector.selectionInspector
check(component.frame.height < 40 && selection.frame.height < 40, "empty sections are compact")
session.selectedComponents = [0]
layout()
check(component.frame.height > 115 && selection.frame.height > 45, "component position and transform controls expand")
sample("Componente", dark: true)
session.selectedComponents = []
session.selectedAnchors = [0]
layout()
check(selection.frame.height > 75 && component.frame.height < 40, "only an anchor shows a rename field")
session.selectedAnchors = []
select(0)
check(selection.frame.height < 75 && selection.frame.height > 45, "ordinary contours show just position and size")
sample("Inspetor")
sample("InspetorEscuro", dark: true)
check(palette.frame.width <= inspector.frame.width && palette.frame.height > 210, "palette fits the inspector")
let steppers = find(NSStepper.self, in: palette)
check(steppers.count == 5 && !field("Escala Y").isEnabled, "five steppers and linked scale")
let step = steppers.first { $0.toolTip == "Ajustar escala x" }!
step.doubleValue = 120
step.sendAction(step.action, to: step.target)
check(field("Escala Y").stringValue == "120" && session.font == font, "stepping synchronizes without editing geometry")
func matches(_ transform: (Double, Double) -> (Double, Double)) -> Bool {
    let edited = session.currentLayer!
    return edited.paths.dropFirst() == layer.paths.dropFirst() && zip(layer.paths[0].nodes, edited.paths[0].nodes).allSatisfy {
        let (x, y) = transform($0.x, $0.y)
        return abs(x - $1.x) < 0.001 && abs(y - $1.y) < 0.001
    }
}
click("Aplicar escala")
check(matches { (1.2 * ($0 - 50) + 50, 1.2 * ($1 - 100) + 100) }, "linked scale around center")
click("Aplicar escala inversa")
check(matches { ($0, $1) }, "inverse scale restores geometry")
session.undo()
session.undo()
select(0)
click("Manter proporções")
field("Escala Y").stringValue = "50"
click("Aplicar escala")
check(matches { (1.2 * ($0 - 50) + 50, $1 / 2 + 50) }, "unlocked scale changes axes independently")
session.undo()
select(0)
field("Rotação").stringValue = "90"
click("Girar à esquerda")
check(matches { (150 - $1, 50 + $0) }, "rotation ignores prior scale and skew")
click("Girar à direita")
check(matches { ($0, $1) }, "opposite rotation")
session.undo()
session.undo()
select(0)
field("Inclinação horizontal").stringValue = "45"
field("Inclinação vertical").stringValue = "45"
click("Inclinar à direita")
check(matches { ($0 + $1 - 100, $1) }, "horizontal slant")
click("Inclinar à esquerda")
check(matches { ($0, $1) }, "reverse horizontal slant")
click("Inclinar para cima")
check(matches { ($0, $1 + $0 - 50) }, "vertical slant")
click("Inclinar para baixo")
check(matches { ($0, $1) }, "reverse vertical slant")
for _ in 0..<4 { session.undo() }
select(0)
field("Deslocamento X").stringValue = "12,5"
let dy = field("Deslocamento Y")
dy.stringValue = "-3"
dy.sendAction(dy.action, to: dy.target)
check(matches { ($0 + 12.5, $1 - 3) }, "Return applies only the offset and accepts decimal commas")
session.undo()
check(session.font == font, "one undo per operation")
if #available(macOS 14, *) {
    for (name, area) in [("Unir contornos", 45000.0), ("Subtrair contornos", 15000.0), ("Interseção de contornos", 5000.0)] {
        session.selection = []
        if name != "Unir contornos" { select(1) }
        click(name)
        let paths = session.currentLayer!.paths
        check(paths.count == 2 && paths.contains(open), name + " preserves open paths")
        let nodes = paths.first { $0.closed }!.nodes
        var sum = 0.0
        for (a, b) in zip(nodes, nodes.dropFirst() + nodes.prefix(1)) { sum += a.x * b.y - a.y * b.x }
        check(abs(abs(sum) / 2 - area) < 0.01, name + " computes the expected area")
        session.undo()
        check(session.font == font, name + " undoes cleanly")
    }
}

select(0)
let rotation = field("Rotação")
check(window.makeFirstResponder(rotation), "native angle field takes focus")
let editor = rotation.currentEditor() as! NSTextView
editor.selectAll(nil)
editor.insertText("12,5", replacementRange: editor.selectedRange())
let rotationStep = steppers.first { $0.toolTip == "Ajustar rotação" }!
check(rotationStep.doubleValue == 12.5, "typing keeps angle stepper synchronized")
window.makeFirstResponder(controller.editor)
check(session.font == font && !session.canUndo, "leaving a field without Return does not apply a transform")
click("Pivô · Inferior esquerdo")
field("Rotação").stringValue = "90"
click("Girar à direita")
check(matches { ($1, -$0) }, "chosen pivot governs rotation")
session.undo()
click("Pivô · Centro")
let header = find(SectionHeaderButton.self, in: inspector).first { $0.accessibilityLabel() == "Transformações" }!
header.performClick(nil)
layout()
check(palette.isHiddenOrHasHiddenAncestor, "palette collapses")
controller.switchToFontView()
layout()
controller.openGlyphInEditor(2)
layout()
check(!palette.isHiddenOrHasHiddenAncestor && field("Rotação").stringValue == "90",
      "switching tabs retains settings and restores a usable palette")
session.selection = [NodeRef(path: 0, node: 0), NodeRef(path: 0, node: 1)]
session.selectedCurveEnd = NodeRef(path: 0, node: 2)
click("Mover em X e Y")
let original = curved.paths[0].nodes
let moved = session.currentLayer!.paths[0].nodes
let affected = Set([original.count - 1, 0, 1, 2])
check(original.indices.allSatisfy { i in
    let dx = moved[i].x - original[i].x, dy = moved[i].y - original[i].y
    return affected.contains(i) ? dx == 12.5 && dy == -3 : dx == 0 && dy == 0
}, "moving a selected arc includes both endpoints and both handles")
session.undo()
check(session.font == font && !session.canUndo, "changing tabs and testing arc leaves no stray undo records")
