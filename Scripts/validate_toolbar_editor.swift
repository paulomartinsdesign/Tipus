import AppKit
import TipusCore
@testable import Tipus

let _ = NSApplication.shared
func check(_ ok: Bool, _ name: String) {
    guard ok else { print("FAILED", name); exit(1) }
    print("pass", name)
}

let font = SampleFont.make()
let index = font.glyphIndex(named: "A")!
let session = FontSession(font: font)
let controller = MainWindowController(session: session)
let window = controller.window!
let editor = controller.editor!
controller.openGlyphInEditor(index)
window.contentView!.layoutSubtreeIfNeeded()
editor.glyphDidChange()
func key(_ string: String) { controller.typeInEditor(string) }
func point(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }
func event(_ type: NSEvent.EventType, _ p: CGPoint, flags: NSEvent.ModifierFlags = []) -> NSEvent {
    NSEvent.mouseEvent(with: type, location: editor.convert(editor.toView(p), to: nil), modifierFlags: flags,
                       timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
}
func stroke(_ points: [CGPoint], flags: NSEvent.ModifierFlags = []) {
    editor.mouseDown(with: event(.leftMouseDown, points[0], flags: flags))
    for p in points.dropFirst() { editor.mouseDragged(with: event(.leftMouseDragged, p, flags: flags)) }
    editor.mouseUp(with: event(.leftMouseUp, points.last!, flags: flags))
}
func reset(_ paths: [OutlinePath] = [], step: Double = 1, masters: Bool = false) {
    var document = font
    document.setGrid(length: step, subdivisions: 1)
    if masters {
        var second = document.masters[0]
        second.id = "other"
        document.masters = [document.masters[0], second]
    }
    var layer = Layer(layerId: document.masters[0].id)
    layer.paths = paths
    document.glyphs[index].layers = [layer]
    if masters {
        layer.layerId = "other"
        document.glyphs[index].layers.append(layer)
        layer.layerId = "backup"
        layer.associatedMasterId = document.masters[0].id
        document.glyphs[index].layers.append(layer)
    }
    session.editingBackground = false
    session.replace(font: document)
    session.selectGlyph(index: index)
    editor.glyphDidChange()
    editor.scale = 1
    editor.origin = point(60, 60)
    editor.tool = .select
}

check(controller.toolsStack.arrangedSubviews.count == 14 && controller.toolsStack.arrangedSubviews.allSatisfy { $0 is DrawingToolButton },
      "14 drawing buttons, independently of the document tabs")
let bar = controller.topBar!
let frames = controller.toolsStack.arrangedSubviews.map { $0.convert($0.bounds, to: bar) }
check(abs(frames[0].midX + frames[13].midX - bar.bounds.width) < 2 &&
      zip(frames, frames.dropFirst()).allSatisfy { abs($1.midX - $0.midX - 31) <= 1 }, "tools centered with 31 point pitch")
check(controller.tabStack.arrangedSubviews.count == 2 && abs(controller.fontTab.frame.width - controller.editTab!.frame.width) <= 1,
      "font and edit tabs share the row")
for group in EditorView.Tool.groups {
    let button = controller.toolButtons[group[0]]!
    check(button.image != nil && button.action != nil &&
          (group.count == 1 ? button.menu == nil : button.menu?.items.map(\.tag) == group.map(\.rawValue)),
          "toolbar image, action and variants for \(group[0])")
    button.performClick(nil)
    check(editor.tool == group[0] && button.active, "click activates \(group[0])")
    for item in button.menu?.items ?? [] {
        controller.chooseDrawingTool(item)
        check(editor.tool.rawValue == item.tag && button.tag == item.tag && button.image != nil, "group chooses \(item.title)")
    }
}
reset()
editor.tool = .eraser
editor.tool = .rectangle
editor.tool = .pencil
editor.tool = .select
for (shortcut, tool) in [("⇧v", EditorView.Tool.allLayers), ("⇧v", .lasso), ("p", .pen), ("v", .lasso), ("⇧v", .select),
                         ("e", .eraser), ("⇧e", .knife), ("f", .rectangle), ("e", .knife), ("⇧e", .eraser),
                         ("⇧f", .ellipse), ("b", .pencil), ("⇧b", .pixel), ("⇧x", .pencil), ("x", .pixel),
                         ("r", .rotate), ("s", .scale), ("a", .annotation), ("h", .hand), ("z", .zoom),
                         ("l", .measure), ("u", .superTool), ("i", .instructor), ("t", .text)] {
    key(shortcut)
    check(editor.tool == tool && controller.toolButtons[tool]?.active == true, "\(shortcut) activates \(tool)")
}
key("⎋")
check(!session.canUndo, "changing tools never changes font data")

let square = OutlinePath.rectangle(x0: 0, y0: 0, x1: 200, y1: 200)
reset([square])
let panStart = editor.origin
key("h")
controller.dragInEditor(from: point(30, 40), to: point(50, 70))
check(editor.origin == point(panStart.x + 20, panStart.y + 30), "hand pans the canvas in screen points")
key("z")
let anchor = editor.toView(point(40, 50))
controller.clickInEditor(x: 40, y: 50)
check(editor.scale == 1.25 && editor.toView(point(40, 50)) == anchor, "zoom keeps the pointer fixed")
controller.clickInEditor(x: 40, y: 50, option: true)
check(editor.scale == 1, "Option zooms out")
key("l")
stroke([point(-20, 100), point(240, 100)])
check(!session.canUndo && session.currentLayer!.paths == [square], "measurement leaves drawing unchanged")
key("r")
stroke([point(0, 0)])
stroke([point(100, 0), point(0, 100)])
check(session.currentLayer?.paths != [square] && session.canUndo, "rotation tool drags about a chosen pivot")
session.undo()
key("s")
stroke([point(0, 0)])
stroke([point(80, 80), point(160, 160)])
check(session.currentLayer?.paths != [square] && session.canUndo, "scale tool changes the drawing")
session.undo()
check(!session.canUndo && session.currentLayer!.paths == [square], "both transforms undo without extra steps")
key("e")
stroke([point(100, 200)], flags: .option)
check(session.currentLayer?.paths.first?.closed == false && session.currentLayer?.paths.first?.nodes.count == 4,
      "Option-click removes just the top edge through the event dispatcher")
session.undo()
check(session.currentLayer?.paths == [square], "undo restores the closed outline")
session.redo()
check(session.currentLayer?.paths.first?.closed == false, "redo repeats the cut")
session.undo()
editor.mouseDown(with: event(.leftMouseDown, point(100, 200), flags: .option))
check(editor.eraserGesture?.marks.isEmpty == false && session.currentLayer?.paths == [square], "eraser previews blue crosses before editing")
key("⎋")
editor.mouseUp(with: event(.leftMouseUp, point(100, 200)))
check(editor.eraserGesture == nil && session.currentLayer?.paths == [square], "Escape cancels eraser")
key("⇧e")
stroke([point(-30, 100), point(230, 100)])
check(session.currentLayer?.paths.count == 2, "knife cuts both walls of a rectangle")
session.undo()
stroke([point(250, 0), point(250, 200)])
check(!session.canUndo && session.currentLayer?.paths == [square], "knife miss creates no undo history")
stroke([point(100, 100), point(250, 100)])
let opened = session.currentLayer!.paths[0]
check(!opened.closed && opened.nodes.first!.point == opened.nodes.last!.point, "one crossing opens a seam")
key("v")
stroke([point(200, 100), point(180, 80)])
let separated = session.currentLayer!.paths[0]
check(!separated.closed && separated.nodes.first!.point != separated.nodes.last!.point, "endpoints separate by dragging")
session.undo()
session.undo()
stroke([point(-10, -10), point(215, 50)])
check(session.selection == [NodeRef(path: 0, node: 0), NodeRef(path: 0, node: 1)], "marquee selects lower edge")
key("⌥⌫")
check(session.currentLayer?.paths.first?.closed == false && session.currentLayer?.paths.first?.nodes.count == 4, "Option Delete opens selected edge")
session.undo()
key("⇧v⇧v")
stroke([point(-20, -20), point(220, -20), point(220, 220), point(140, 90), point(-20, -20)])
check(session.selection.contains(NodeRef(path: 0, node: 1)) && !session.selection.contains(NodeRef(path: 0, node: 3)),
      "lasso selects within polygon even when release coincides with start")
reset([square], masters: true)
key("⇧v")
session.selection = [NodeRef(path: 0, node: 0)]
key("→")
check(session.currentGlyph?.layers.map { $0.paths[0].nodes[0].x } == [1, 1, 0], "all-layer movement skips backup layers")
session.undo()
check(session.currentGlyph?.layers.map { $0.paths[0].nodes[0].x } == [0, 0, 0] && !session.canUndo,
      "master movements have a common undo")
stroke([point(0, 0), point(20, 20)])
check(session.currentGlyph?.layers.map { $0.paths[0].nodes[0].x } == [20, 20, 0], "drag moves compatible layers")
session.undo()
session.font.glyphs[index].layers[1].paths[0].closed = false
session.selection = [NodeRef(path: 0, node: 0)]
key("→")
check(session.currentGlyph?.layers.map { $0.paths[0].nodes[0].x } == [1, 0, 0], "incompatible master remains intact")

reset(step: 0.5)
key("p")
stroke([point(20.5, 20.5)])
stroke([point(300, 0), point(300, 120)])
let afterDrag = session.currentLayer!.paths[0].nodes
check(afterDrag.first?.x == 20.5 && afterDrag.last?.smooth == true && afterDrag.dropLast().last?.y == -120,
      "pen honors fractional grid and reflects the incoming handle")
stroke([point(420, 200)])
let next = session.currentLayer!.paths[0].nodes
check(next[afterDrag.count].x == 300 && next[afterDrag.count].y == 120 && next.last?.type == .curve,
      "the projected outgoing handle is used on the next segment")
session.undo()
check(editor.penPathIndex == nil && session.currentLayer!.paths[0].nodes == afterDrag, "undo invalidates pen continuation")
reset()
key("b")
stroke([point(0, 0)])
check(!session.canUndo, "a click with the pencil creates no orphan")
let arc = (0...40).map { i in point(Double(i * 5), sin(Double(i) * .pi / 40) * 80) }
stroke(arc)
let freehand = session.currentLayer!.paths[0]
check(!freehand.closed && freehand.nodes.contains { $0.type == .curve } && freehand.onCurveNodes.count < arc.count,
      "pencil fits editable cubics with fewer on-curve nodes than samples")
session.undo()
check(!session.canUndo && session.currentLayer!.paths.isEmpty, "pencil stroke undone as a unit")
stroke([point(0, 0), point(150, 0), point(150, 150), point(0, 150), point(1, 1)])
check(session.currentLayer?.paths.first?.closed == true, "pencil closes near start")
session.undo()
editor.mouseDown(with: event(.leftMouseDown, point(10, 10)))
editor.mouseDragged(with: event(.leftMouseDragged, point(100, 100)))
key("⎋")
editor.mouseUp(with: event(.leftMouseUp, point(100, 100)))
check(!session.canUndo && editor.sketch == nil, "Escape drops sketch without committing")
session.editingBackground = true
stroke(arc)
check(session.currentLayer!.paths.count == 1 && session.currentGlyph!.layers[0].paths.isEmpty,
      "pencil respects edit background")
reset()
key("x")
stroke([point(20, 20)])
check(!session.canUndo && session.currentLayer!.paths.isEmpty, "pixel tool protects tiny grids")
session.font.setGrid(length: 100, subdivisions: 2)
stroke([point(10, 10), point(310, 10), point(110, 10)])
check(session.currentLayer!.paths.count == 4, "pixel stroke fills skipped cells without duplicates")
stroke([point(151, 51)])
check(session.currentLayer!.paths.count == 3, "pixel click removes one occupied cell")
session.undo()
session.undo()
check(session.currentLayer!.paths.isEmpty && !session.canUndo, "pixel stroke and removal each undo in one step")

reset([square])
key("a")
for kind in 2...5 {
    editor.toolPalette.noteType = kind
    stroke([point(Double(40 * kind), 50), point(Double(40 * kind), 75)])
}
let notes = session.currentLayer!.extra["annotations"]!.array!
check(notes.map { $0.dict?["type"]?.text } == ["2", "3", "4", "5"], "four annotation primitives preserve type")
let data = Data(GlyphsFile.serialize(session.font).utf8)
let reloaded = try GlyphsFile.parse(data: data)
check(reloaded.glyphs[index].layers[0].extra["annotations"]?.array == notes, "annotations round-trip through Glyphs 3 syntax")
editor.toolPalette.noteType = 0
stroke([point(80, 50), point(85, 68)])
let moved = session.currentLayer!.extra["annotations"]!.array![0]
check(moved.dict?["pos"]?.array?.first?.text == "85", "move annotation by dragging")
key("⌫")
check(session.currentLayer!.extra["annotations"]!.array!.count == 3 && session.currentLayer!.paths == [square],
      "delete annotation preserves outline")
session.undo()
check(session.currentLayer!.extra["annotations"]!.array!.count == 4, "undo annotation removal")
key("u")
let layer = session.currentLayer!
check(editor.nearestCrossing(layer, from: square.nodes[0]) != nil, "SuperTool locates the opposite wall")
key("i")
check(editor.instructorBitmap(layer) != nil && editor.toolPalette.pixels == 12, "Instructor starts with 12 ppem sample")
let before = session.font
stroke([point(0, 0)])
let menu = editor.menu(for: event(.rightMouseDown, point(0, 0)))
check(menu?.items.contains { $0.action == #selector(MainWindowController.trueTypeHintAction(_:)) } == true,
      "Instructor exposes commands for selected nodes")
check(before == session.font, "measurement and hint preview preserve the document")
let prefID = "toolbar-qa-" + UUID().uuidString
let prefs = UserDefaults(suiteName: prefID)!
defer { prefs.removePersistentDomain(forName: prefID) }
prefs.set(try JSONEncoder().encode(["canvas.pen": ShortcutKey("b")]), forKey: "ShortcutOverridesModern.v1")
let custom = ShortcutBindings(menu: NSMenu(), preferences: prefs)
check(custom.canvas[ShortcutKey("b")] == .pen && !custom.canvas.values.contains(.pencil),
      "custom B from a previous version takes precedence over the new default")
window.orderOut(nil)
