import AppKit
@testable import TipusCore
@testable import Tipus

let _ = NSApplication.shared
NSApp.appearance = NSAppearance(named: .aqua)
func check(_ ok: Bool, _ message: String) {
    guard ok else { print("FAILED", message); exit(1) }
    print("pass", message)
}
func near(_ value: CGFloat?, _ expected: CGFloat, accuracy: CGFloat = 0.01) -> Bool {
    guard let value else { return false }
    return abs(value - expected) < accuracy
}
let defaults = UserDefaults.standard
let previous = defaults.object(forKey: EditorView.stemPreference)
defer { defaults.set(previous, forKey: EditorView.stemPreference) }
defaults.removeObject(forKey: EditorView.stemPreference)
var rectangle = Layer(layerId: "M", width: 500)
rectangle.paths = [.rectangle(x0: 100, y0: 0, x1: 300, y1: 400)]
var ring = Layer(layerId: "M", width: 500)
ring.paths = [.ellipse(x0: 50, y0: 0, x1: 450, y1: 400),
              OutlinePath.ellipse(x0: 110, y0: 60, x1: 390, y1: 340).reversed()]
var composite = Layer(layerId: "M", width: 500)
composite.components = [Component(ref: "A", transform: [0.5, 0, 0, 1, 100, 0])]
let font = FontDocument(familyName: "Hastes", masters: [FontMaster(id: "M", name: "Regular")],
    glyphs: [Glyph(name: "A", unicode: 65, layers: [rectangle]),
             Glyph(name: "O", unicode: 79, layers: [ring]),
             Glyph(name: "B", unicode: 66, layers: [composite])])
let session = FontSession(font: font)
let controller = MainWindowController(session: session)
let editor = controller.editor!, window = controller.window!
func open(_ i: Int) {
    controller.openGlyphInEditor(i)
    window.contentView!.layoutSubtreeIfNeeded()
    window.makeFirstResponder(editor)
    editor.tool = .select
    editor.scale = 1
    editor.origin = CGPoint(x: editor.bounds.midX - 250, y: editor.bounds.midY - 200)
}
func event(_ point: CGPoint, kind: NSEvent.EventType = .mouseMoved) -> NSEvent {
    NSEvent.mouseEvent(with: kind, location: editor.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                       windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!
}
func hover(_ x: CGFloat, _ y: CGFloat) { editor.mouseMoved(with: event(editor.toView(CGPoint(x: x, y: y)))) }
func render(_ name: String) -> Data {
    let rect = NSRect(x: editor.bounds.midX - 250, y: editor.bounds.midY - 245, width: 500, height: 490)
    let bitmap = editor.bitmapImageRepForCachingDisplay(in: rect)!
    editor.cacheDisplay(in: rect, to: bitmap)
    let data = bitmap.representation(using: .png, properties: [:])!
    if let folder = ProcessInfo.processInfo.environment["TIPUS_STEM_SAMPLES"] {
        try! data.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }
    return data
}
open(0)
check(editor.showStemThickness && !editor.showCenterStems, "pointer mode enabled by default with static measurements off")
let empty = render("SemMedida")
hover(108, 250)
check(near(editor.hoverStem?.length, 200) && near(editor.hoverStem?.start.y, 250), "left side shows 200 without a click")
check(render("Largura") != empty, "the measurement is visible in the editor")
hover(310, 125)
check(near(editor.hoverStem?.length, 200) && near(editor.hoverStem?.start.x, 300)
      && near(editor.hoverStem?.end.y, 125), "outside the other side the measurement follows the pointer")
hover(180, 398)
check(near(editor.hoverStem?.length, 400) && near(editor.hoverStem?.end.y, 0), "top shows 400")
_ = render("Altura")
hover(233, -2)
check(near(editor.hoverStem?.length, 400) && near(editor.hoverStem?.end.y, 400), "bottom shows 400")
hover(200, 200)
check(editor.hoverStem == nil && render("Centro") == empty, "nothing drawn far from an edge")
hover(105, 200)
editor.mouseExited(with: event(.zero))
check(editor.hoverStem == nil, "leaving the canvas clears the measurement")
for zoom: CGFloat in [0.5, 1, 2] {
    editor.scale = zoom
    editor.origin = CGPoint(x: editor.bounds.midX - 200 * zoom, y: editor.bounds.midY - 200 * zoom)
    hover(100 - 18 / zoom, 200)
    check(near(editor.hoverStem?.length, 200), "fixed screen reach at zoom \(zoom)")
    hover(100 - 23 / zoom, 200)
    check(editor.hoverStem == nil, "outside screen reach at zoom \(zoom)")
}
open(0)
hover(111, 180)
let option = NSMenuItem(title: "Mostrar espessura das hastes", action: #selector(MainWindowController.toggleDisplayOption(_:)), keyEquivalent: "s")
option.tag = DisplayOption.stemThickness.rawValue
check(controller.validateMenuItem(option) && option.state == .on, "View menu checkmark")
controller.toggleDisplayOption(option)
check(editor.hoverStem == nil && !EditorView(session: session).showStemThickness, "off clears overlay and persists in the next editor")
hover(101, 100)
check(editor.hoverStem == nil && controller.validateMenuItem(option) && option.state == .off, "disabled while moving")
controller.toggleDisplayOption(option)
hover(101, 100)
check(near(editor.hoverStem?.length, 200), "on again")
func space(_ kind: NSEvent.EventType) {
    let key = NSEvent.keyEvent(with: kind, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, characters: " ", charactersIgnoringModifiers: " ",
        isARepeat: false, keyCode: 49)!
    if kind == .keyDown { editor.keyDown(with: key) } else { editor.keyUp(with: key) }
}
space(.keyDown)
hover(102, 210)
check(editor.isPreviewingDrawing && editor.hoverStem == nil, "Space preview hides pointer measurements")
space(.keyUp)
hover(101, 200)
editor.tool = .text
hover(101, 200)
check(editor.hoverStem == nil, "text tool hides pointer measurements")
editor.tool = .select
session.selection = [NodeRef(path: 0, node: 0), NodeRef(path: 0, node: 1)]
hover(215, 400)
check(near(editor.hoverStem?.length, 400) && session.selection.count == 2, "hover keeps the current selection")
open(1)
check(editor.hoverStem == nil, "switching glyphs clears the previous reading")
hover(50, 200)
check(near(editor.hoverStem?.length, 60), "round stem stops at the counter")
hover(390, 200)
check(near(editor.hoverStem?.length, 60) && near(editor.hoverStem?.end.x, 450), "inner edge measures ink instead of the hole")
hover(391.42, 341.42)
check(near(editor.hoverStem?.length, 60, accuracy: 0.1), "diagonal normal on two concentric cubics")
window.appearance = NSAppearance(named: .darkAqua)
_ = render("Curva")
window.appearance = NSAppearance(named: .aqua)
open(2)
hover(250, 100)
check(near(editor.hoverStem?.length, 100), "transformed component measures in layer units")
check(!session.canUndo && session.font == font, "hovering and menu changes never edit the document")
open(0)
hover(100, 150)
session.mutateCurrentLayer { $0.paths = [.rectangle(x0: 100, y0: 0, x1: 350, y1: 400)] }
hover(100, 150)
check(near(editor.hoverStem?.length, 250), "editing invalidates the geometry")
session.undo()
hover(100, 150)
check(near(editor.hoverStem?.length, 200), "undo restores the reading")
var shapes = rectangle
shapes.paths.append(.rectangle(x0: 310, y0: 0, x1: 380, y1: 400))
let pair = StemProbe(font: font, layer: shapes)
check(near(pair.measure(near: CGPoint(x: 301, y: 200), tolerance: 10)?.length, 200), "does not measure a narrow white gap")
shapes.paths[0].closed = false
check(StemProbe(font: font, layer: shapes).measure(near: CGPoint(x: 100, y: 200), tolerance: 10) == nil,
      "open contours have no stem")

var slanted = rectangle
for i in slanted.paths[0].nodes.indices {
    let node = rectangle.paths[0].nodes[i]
    slanted.paths[0].nodes[i].x = node.x * 0.8 - node.y * 0.6
    slanted.paths[0].nodes[i].y = node.x * 0.6 + node.y * 0.8
}
let diagonal = StemProbe(font: font, layer: slanted).measure(near: CGPoint(x: -40, y: 220), tolerance: 5)
check(near(diagonal?.length, 200) && near(diagonal?.end.x, 120) && near(diagonal?.end.y, 340),
      "uses the perpendicular of a slanted edge")
var quadratic = rectangle
quadratic.paths[0].nodes = [
    Node(x: 0, y: 0, type: .line), Node(x: 200, y: 0, type: .line), Node(x: 200, y: 100, type: .line),
    Node(x: 100, y: 200, type: .offcurve), Node(x: 0, y: 100, type: .qcurve)
]
let bowl = StemProbe(font: font, layer: quadratic)
check(near(bowl.measure(near: CGPoint(x: 100, y: 152), tolerance: 5)?.length, 150),
      "quadratic outlines use the curve rather than the control point")
var replaced = font
replaced.familyName = "Other"
replaced.glyphs[0].layers = [quadratic]
session.replace(font: replaced)
check(editor.hoverStem == nil, "a new document clears old stem geometry")
