import AppKit
import TipusCore
@testable import Tipus

let _ = NSApplication.shared
NSApp.appearance = NSAppearance(named: .aqua)
func check(_ value: Bool, _ message: String) {
    guard value else { print("FAILED", message); exit(1) }
    print("pass", message)
}
func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.00001 }
func same(_ b: SelectionBox?, _ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Bool {
    guard let b else { return false }
    return near(b.minX, x) && near(b.minY, y) && near(b.width, w) && near(b.height, h)
}

let circle = OutlinePath.ellipse(x0: 100, y0: 100, x1: 500, y1: 500)
let square = OutlinePath.rectangle(x0: 100, y0: 100, x1: 500, y1: 500)
func glyph(_ name: String, _ code: UInt32, _ path: OutlinePath?) -> Glyph {
    var layer = Layer(layerId: "M", width: 600)
    if let path { layer.paths = [path] } else { layer.components = [Component(ref: "B")] }
    return Glyph(name: name, unicode: code, layers: [layer])
}
let font = FontDocument(familyName: "Resize", masters: [FontMaster(id: "M", name: "Regular")], glyphs: [
    glyph("A", 65, circle), glyph("B", 66, square), glyph("C", 67, nil)
])
let session = FontSession(font: font)
let controller = MainWindowController(session: session)
let window = controller.window!, editor = controller.editor!, box = controller.editContainer!
func open(_ i: Int, zoom: CGFloat = 0.8) {
    controller.openGlyphInEditor(i)
    window.contentView!.layoutSubtreeIfNeeded()
    window.makeFirstResponder(editor)
    editor.glyphDidChange()
    editor.scale = zoom
    editor.origin = CGPoint(x: editor.bounds.midX - 300 * zoom, y: editor.bounds.midY - 300 * zoom)
}
func frame() -> ResizeFrame? { editor.resizeFrame(for: editor.resizeGesture?.preview ?? session.currentLayer!) }
func sample(_ name: String) {
    guard let folder = ProcessInfo.processInfo.environment["TIPUS_RESIZE_SAMPLES"] else { return }
    window.contentView!.layoutSubtreeIfNeeded()
    let rep = editor.bitmapImageRepForCachingDisplay(in: editor.bounds)!
    editor.cacheDisplay(in: editor.bounds, to: rep)
    let url = URL(fileURLWithPath: folder).appendingPathComponent(name + ".png")
    try! rep.representation(using: .png, properties: [:])!.write(to: url)
}
typealias Flags = NSEvent.ModifierFlags
func mouse(_ type: NSEvent.EventType, _ p: CGPoint, _ flags: Flags = []) -> NSEvent {
    NSEvent.mouseEvent(with: type, location: editor.convert(p, to: nil), modifierFlags: flags, timestamp: 0,
                       windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
}
func key(_ code: UInt16, _ type: NSEvent.EventType = .keyDown, _ flags: Flags = []) {
    let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: 0,
                                 windowNumber: window.windowNumber, context: nil, characters: code == 49 ? " " : "",
                                 charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
    if type == .flagsChanged { editor.flagsChanged(with: event) }
    else if type == .keyUp { editor.keyUp(with: event) }
    else { editor.keyDown(with: event) }
}

func drag(_ grip: ResizeFrame.Grip, _ dx: CGFloat, _ dy: CGFloat, _ flags: Flags = []) {
    let start = frame()!.center(grip)
    let end = CGPoint(x: start.x + dx * editor.scale, y: start.y + dy * editor.scale)
    editor.mouseDown(with: mouse(.leftMouseDown, start, flags))
    for i in 1...5 {
        let t = CGFloat(i) / 5
        editor.mouseDragged(with: mouse(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * t,
                                                                   y: start.y + (end.y - start.y) * t), flags))
    }
    editor.mouseUp(with: mouse(.leftMouseUp, end, flags))
}

open(0)
check(frame() == nil, "no handles without a selection")
controller.clickInEditor(x: 500, y: 300)
check(session.selection.count == 1 && frame() == nil, "a single node has no degenerate handles")
controller.clickInEditor(x: 441.42, y: 158.58)
check(session.selection.count == 2 && same(frame()?.box, 300, 100, 200, 200),
      "click on a cubic sizes the whole selected quarter, including its ends across the contour seam")
sample("Arco")
drag(.bottomRight, 40, -20)
let arc = session.currentLayer!.paths[0]
check(same(frame()?.box, 300, 80, 240, 220) && arc.nodes[2].x == 540 && near(arc.nodes[11].y, 80),
      "only the arc and its controls resize about the opposite corner")
check(arc.nodes[3...10] == circle.nodes[3...10] && near(arc.nodes[0].x, 300 + 1.2 * (circle.nodes[0].x - 300)),
      "the other eight points stay unchanged")
session.undo()
check(session.font == font && !session.canUndo, "one undo restores the entire arc drag")
controller.clickInEditor(x: 441.42, y: 158.58, double: true)
check(session.selection.count == 12 && frame()?.grips.count == 8 && same(frame()?.box, 100, 100, 400, 400),
      "double click selects all twelve nodes and displays eight grips")
sample("Circulo")
for z: CGFloat in [0.25, 0.8, 2.4] {
    editor.scale = z
    let f = frame()!
    check(near(f.center(.right).x - f.rect.maxX, 8) && f.grips.allSatisfy { editor.resizeHandle(at: f.center($0))?.grip == $0 },
          "every knob remains hittable eight points outside at zoom \(z)")
    check(editor.resizeHandle(at: editor.toView(CGPoint(x: 500, y: 300))) == nil, "knob never steals the right node at zoom \(z)")
}
editor.scale = 0.8
let first = frame()!.center(.topLeft)
editor.mouseDown(with: mouse(.leftMouseDown, first))
editor.mouseUp(with: mouse(.leftMouseUp, first))
check(!session.canUndo && session.selection.count == 12, "click on a knob neither edits nor changes the selection")
let end = CGPoint(x: first.x - 80, y: first.y + 16)
editor.mouseDown(with: mouse(.leftMouseDown, first))
editor.mouseDragged(with: mouse(.leftMouseDragged, end))
check(same(frame()?.box, 0, 100, 500, 420) && session.font == font && !session.canUndo,
      "preview scales independently without mutating the font")
sample("Arraste")
key(56, .flagsChanged, .shift)
check(same(frame()?.box, 0, 100, 500, 500), "press Shift without moving to keep the circle round")
key(58, .flagsChanged, [.shift, .option])
check(same(frame()?.box, 0, 0, 600, 600), "Option and Shift together keep the center and proportions")
key(56, .flagsChanged)
check(same(frame()?.box, 0, 100, 500, 420), "releasing modifiers restores the exact free preview")
key(53)
editor.mouseUp(with: mouse(.leftMouseUp, end))
check(session.font == font && editor.resizeGesture == nil && !session.canUndo, "Escape discards the entire gesture")
drag(.bottomRight, 60, -15, .shift)
check(same(controller.selectionBox(), 100, 40, 460, 460), "Shift-corner drag keeps aspect ratio and the opposing corner")
session.undo()
check(session.font == font && !session.canUndo, "the five drag updates make one undo step")
session.redo()
check(same(controller.selectionBox(), 100, 40, 460, 460), "redo restores the scaled circle")
session.undo()
key(49)
check(frame() == nil && editor.resizeHandle(at: first) == nil, "Space suppresses frame and hit targets")
key(49, .keyUp)
check(frame()?.grips.count == 8, "releasing Space restores the selection")
editor.showBounds = false
check(frame() == nil && editor.resizeHandle(at: first) == nil, "view toggle suppresses frame and hit targets")
editor.showBounds = true

open(1)
controller.clickInEditor(x: 300, y: 500)
check(frame()?.grips == [.left, .right] && same(frame()?.box, 100, 500, 400, 0),
      "horizontal line offers just two length handles")
sample("Reta")
drag(.right, 40, -100)
check(same(controller.selectionBox(), 100, 500, 440, 0), "dragging a line end changes only its length")
let trapezoid = session.currentLayer!.paths[0]
check(trapezoid.nodes.filter { $0.y == 100 } == square.nodes.filter { $0.y == 100 }, "other edge stays fixed")
session.undo()
controller.clickInEditor(x: 100, y: 300)
check(frame()?.grips == [.top, .bottom], "vertical line offers top and bottom handles")
drag(.bottom, 120, 50, .option)
check(same(controller.selectionBox(), 100, 150, 0, 300), "Option resizes the vertical segment about its center")
session.undo()
controller.clickInEditor(x: 300, y: 500, double: true)
check(frame()?.grips.count == 8 && session.selection.count == 4, "double click includes all sides of a rectangle")
sample("Retangulo")
drag(.left, 60, 80)
check(same(controller.selectionBox(), 160, 100, 340, 400), "left side only resizes width")
session.undo()
drag(.top, 80, 100, .option)
check(same(controller.selectionBox(), 100, 0, 400, 600), "Option on an edge changes height symmetrically")
session.undo()
drag(.right, 80, 60, .shift)
check(same(controller.selectionBox(), 100, 60, 480, 480), "Shift on a side scales about the opposite midpoint")
session.undo()
drag(.bottomLeft, 110, 40)
check(same(controller.selectionBox(), 210, 140, 290, 360), "bottom left keeps top right fixed")
drag(.topRight, 145, 60, .shift)
check(same(controller.selectionBox(), 210, 140, 435, 540), "Shift preserves a non-square ratio")
session.undo()
session.undo()
drag(.topRight, -1000, -1000)
check(same(controller.selectionBox(), 100, 100, 1, 1), "crossing fixed point keeps the geometry recoverable")
session.undo()
controller.clickInEditor(x: 300, y: 500)
check(session.selection.count == 2, "clicking the real edge still narrows the selection")
controller.clickInEditor(x: 300, y: 500, option: true)
check(session.currentLayer!.paths[0].nodes.count == 6, "Option click on the real edge still creates handles")
session.undo()
controller.clickInEditor(x: 300, y: 500, double: true)
let active = frame()!.center(.topRight)
let target = CGPoint(x: active.x + 80, y: active.y)
box.setPreviewVisible(true)
let startPreview = frame()!.center(.topRight)
let endPreview = CGPoint(x: startPreview.x + 80, y: startPreview.y)
editor.mouseDown(with: mouse(.leftMouseDown, startPreview))
editor.mouseDragged(with: mouse(.leftMouseDragged, endPreview))
check(box.preview.font != session.font && box.preview.font.glyphs[1].layers[0] == editor.resizeGesture?.preview,
      "the preview pane follows the uncommitted drawing")
key(53)
check(box.preview.font == session.font && session.font == font, "cancel also restores the preview pane")
box.setPreviewVisible(false)

editor.mouseDown(with: mouse(.leftMouseDown, active))
editor.mouseDragged(with: mouse(.leftMouseDragged, target))
controller.openGlyphInEditor(0)
editor.mouseUp(with: mouse(.leftMouseUp, target))
check(!session.canUndo && session.font == font && editor.resizeGesture == nil, "switching glyphs cancels stale resize events")
open(2)
controller.clickInEditor(x: 300, y: 300)
check(session.selectedComponents == [0] && same(frame()?.box, 100, 100, 400, 400), "component outline provides bounds")
drag(.right, 100, 0)
check(same(controller.selectionBox(), 100, 100, 500, 400) && session.font.glyphs[1] == font.glyphs[1],
      "component scales without editing the base glyph")
session.undo()
check(session.font == font && !session.canUndo, "undo restores the component and alignment")
open(1)
controller.clickInEditor(x: 100, y: 100)
controller.clickInEditor(x: 500, y: 500, shift: true)
check(session.selection.count == 2 && frame()?.grips.count == 8, "two separately picked diagonal nodes can resize")
drag(.topRight, 25, -50)
check(same(controller.selectionBox(), 100, 100, 425, 350) &&
    zip(square.nodes, session.currentLayer!.paths[0].nodes).filter { $0 != $1 }.count == 1,
    "only the movable selected point changes")
session.undo()
check(session.font == font && !session.canUndo, "clean undo history after all gestures")

open(0)
let a = circle.nodes[0], b = circle.nodes[1]
controller.clickInEditor(x: a.x, y: a.y)
controller.clickInEditor(x: b.x, y: b.y, shift: true)
check(session.sizingNodes(in: session.currentLayer!).count == 2 && same(frame()?.box, a.x, a.y, b.x - a.x, b.y - a.y),
      "explicitly choosing two controls leaves both curve endpoints outside the selection")
drag(.topRight, 20, 50)
check(session.currentLayer!.paths[0].nodes[2...] == circle.nodes[2...], "resizing isolated controls does not move the endpoints")
session.undo()
session.selection.removeAll()
let spline = [Node(x: 100, y: 100, type: .line),
              Node(x: 100, y: 500, type: .offcurve),
              Node(x: 500, y: 500, type: .offcurve),
              Node(x: 500, y: 100, type: .qcurve),
              Node(x: 570, y: 100, type: .line)]
for closed in [false, true] {
    let points = closed ? Array(spline[2...]) + Array(spline.prefix(2)) : spline
    session.mutateCurrentLayer { $0.paths = [OutlinePath(closed: closed, nodes: points)] }
    controller.clickInEditor(x: 300, y: 500)
    check(session.selection.count == 4 && same(frame()?.box, 100, 100, 400, 400), "quadratic span picked at implied midpoint, closed=\(closed)")
    drag(.topRight, 50, -25)
    let result = session.currentLayer!.paths[0]
    check(same(controller.selectionBox(), 100, 100, 450, 375) && result.nodes.map(\.type) == points.map(\.type) &&
          result.nodes.contains(spline[4]), "quadratic resize keeps implicit points, node types and untouched neighbour, closed=\(closed)")
    session.undo()
    session.undo()
    session.selection.removeAll()
}
open(1)
controller.clickInEditor(x: 300, y: 500, double: true)
editor.tool = .hand
check(frame() == nil, "hand tool hides resize grips")
editor.tool = .select
let targetKnob = frame()!.center(.right)
editor.mouseDown(with: mouse(.leftMouseDown, targetKnob))
editor.mouseDragged(with: mouse(.leftMouseDragged, CGPoint(x: targetKnob.x + 20, y: targetKnob.y)))
editor.mouseDragged(with: mouse(.leftMouseDragged, targetKnob))
editor.mouseUp(with: mouse(.leftMouseUp, targetKnob))
check(!session.canUndo && session.font == font, "dragging back to the original position creates no undo entry")
editor.appearance = NSAppearance(named: .darkAqua)
sample("Escuro")
