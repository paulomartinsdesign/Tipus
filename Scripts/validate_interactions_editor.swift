import AppKit
@testable import Tipus
import TipusCore

let _ = NSApplication.shared
NSApp.appearance = NSAppearance(named: .aqua)

func check(_ value: Bool, _ message: String) {
    guard value else { print("FAILED", message); exit(1) }
    print("pass", message)
}

/// Render the real views without activating a window or sending global events.
func render(_ view: NSView, _ name: String, dark: Bool = false, zoom: Int = 1) -> CGContext {
    let w = Int(view.bounds.width) * zoom, h = Int(view.bounds.height) * zoom
    let bitmap = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                           space: CGColorSpace(name: CGColorSpace.sRGB)!,
                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)!
    appearance.performAsCurrentDrawingAppearance {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        if view.isFlipped { bitmap.translateBy(x: 0, y: CGFloat(h)) }
        bitmap.scaleBy(x: CGFloat(zoom), y: CGFloat(view.isFlipped ? -zoom : zoom))
        NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: view.isFlipped)
        UI.inspectorBackground.setFill()
        view.bounds.fill()
        view.draw(view.bounds)
    }
    if let folder = ProcessInfo.processInfo.environment["TIPUS_INTERACTION_SAMPLES"] {
        let url = URL(fileURLWithPath: folder, isDirectory: true).appendingPathComponent(name + ".png")
        let rep = NSBitmapImageRep(cgImage: bitmap.makeImage()!)
        try! rep.representation(using: .png, properties: [:])!.write(to: url)
    }
    return bitmap
}

func pixels(_ image: CGContext) -> Data {
    Data(bytes: image.data!, count: image.height * image.bytesPerRow)
}

func red(_ image: CGContext, _ x: Int, _ y: Int) -> Int {
    Int(image.data!.assumingMemoryBound(to: UInt8.self)[y * image.bytesPerRow + x * 4])
}

let panel = DimensionsPreviewView(frame: CGRect(x: 0, y: 0, width: 264, height: 100))
let regular = FontMaster(id: "R", name: "Regular")
let bold = FontMaster(id: "B", name: "Bold", capHeight: 750, descender: -240, xHeight: 545)
for dark in [false, true] {
    panel.update(master: regular)
    let drawing = render(panel, dark ? "Dimensoes-escuro" : "Dimensoes-claro", dark: dark, zoom: 2)
    let bg = red(drawing, 0, 0)
    for side in [10..<210, 235..<480] {
        let columns = side.filter { x in (10..<190).contains { y in abs(red(drawing, x, y) - bg) > 15 } }
        check(columns.count > 64, "dimension diagram and values visible, dark=\(dark)")
    }
    panel.update(master: bold, baseline: 12)
    let changed = render(panel, "Dimensoes-bold", dark: dark, zoom: 2)
    check(panel.heights == [800, 750, 545, 12, -240] && pixels(drawing) != pixels(changed)
          && panel.accessibilityLabel()?.contains("545") == true, "dimensions follow master and custom baseline")
}
panel.update(master: nil)
check(panel.heights.isEmpty, "missing master clears the previous dimensions")
panel.update(master: bold, baseline: .nan)
check(panel.heights.isEmpty, "invalid metrics are not drawn")

let original = FontDocument.newProject(familyName: "QA", sets: [])
let session = FontSession(font: original)
let controller = MainWindowController(session: session)
controller.window?.contentView?.layoutSubtreeIfNeeded()
func sections(_ view: NSView) -> [InspectorSectionView] {
    if let section = view as? InspectorSectionView { return [section] }
    return view.subviews.flatMap(sections)
}
let inspectorSections = sections(controller.inspector)
let dimensions = inspectorSections.first { $0.contentView is DimensionsPreviewView }!
check(abs(dimensions.frame.height - 127) < 1, "tall inspector doesn't stretch the dimensions panel")
check(controller.toolButtons[.rectangle]?.image != nil && controller.toolButtons[.ellipse]?.image != nil,
      "both shape buttons have system symbols")
let sheet = GenerateGlyphsSheet()
check(sheet.window?.initialFirstResponder === sheet.input && !sheet.input.isRichText,
      "names field has initial focus and accepts plain text")
controller.generateGlyphs(" \n ")
check(session.font == original && !session.canUndo, "empty input is a no-op")
controller.filter = GlyphFilter(category: .number, query: "three")
controller.refreshLists()
controller.generateGlyphs("a")
check(controller.filter.isEmpty && session.currentGlyph?.name == "a" && session.currentGlyph?.unicode == 97,
      "a is lowercase and a conflicting filter is cleared")
controller.generateGlyphs("A")
check(session.currentGlyph?.name == "A" && session.currentGlyph?.unicode == 65, "A is uppercase")
controller.generateGlyphs("ajajdi")
let custom = session.currentGlyph!
check(custom.name == "ajajdi" && custom.unicode == nil && session.font.glyphs.count == 4,
      "a custom glyph name is one unencoded cell")
check(GlyphClassifier.category(for: custom).sectionTitle(script: GlyphClassifier.script(for: custom)) == "Outros",
      "unknown names are grouped under Outros")
check(session.font.glyphs.allSatisfy { $0.layers.count == 1 && $0.layers[0].paths.isEmpty && $0.layers[0].components.isEmpty },
      "reference letters never create outlines in the document")
let generated = session.font
controller.generateGlyphs("a")
check(session.currentGlyph?.name == "a" && session.font == generated, "repeat selects the existing glyph")
session.undo()
check(session.font.glyph(named: "ajajdi") == nil && session.font.glyph(named: "A") != nil,
      "duplicate adds no undo step")
session.redo()
check(session.font == generated, "generation redo preserves case and custom name")
controller.generateGlyphs("B C\nD D")
check(session.font.glyphs.count == 7 && session.currentGlyph?.name == "D", "multiple names and newlines work")
session.undo()
check(session.font == generated, "one undo for all names")

let grid = FontGridView()
grid.font = session.font
grid.masterID = session.currentMasterID
grid.entries = [1, 2, 3]
grid.updateFrame(width: 480)
let cells = render(grid, "Grade")
grid.selectedIndex = 3
_ = render(grid, "Grade-escuro", dark: true)
func countInk(in index: Int) -> Int {
    let tile = grid.tileRects[index]!
    var count = 0
    for y in Int(tile.minY)..<Int(tile.maxY - 16) {
        for x in Int(tile.minX)..<Int(tile.maxX) where abs(red(cells, x, y) - red(cells, 0, 0)) > 20 { count += 1 }
    }
    return count
}
check(countInk(in: 1) > 200 && countInk(in: 2) > 200, "two visible muted placeholders in empty Latin cells")
check(countInk(in: 3) == 0, "unencoded custom cell has no invented character")
check(grid.tileRects[1] == CGRect(x: 10, y: 40, width: 100, height: 100)
      && grid.tileRects[2] == CGRect(x: 111, y: 40, width: 100, height: 100),
      "default tiles are 100 pt squares with one point between them")
check(grid.tileRects[3]!.minX == 10 && grid.tileRects[3]!.minY - grid.tileRects[1]!.maxY == 65,
      "a new section starts in the first column with room for its heading")

// Hit-testing, scrolling and rendering use the same squares, even after a reflow.
let gridWindow = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 600, height: 480),
                          styleMask: [.borderless], backing: .buffered, defer: false)
gridWindow.contentView?.addSubview(grid)
grid.font = .newDocument()
grid.masterID = grid.font.masters[0].id
grid.entries = Array(0..<10)
grid.selectedIndex = 1
var picked: [Int] = [], opened: [Int] = []
grid.onSelect = { picked.append($0) }
grid.onOpen = { opened.append($0) }
func gridEvent(_ type: NSEvent.EventType, at point: CGPoint, count: Int = 1) -> NSEvent {
    NSEvent.mouseEvent(with: type, location: grid.convert(point, to: nil), modifierFlags: [],
                       timestamp: 0, windowNumber: gridWindow.windowNumber, context: nil, eventNumber: 0,
                       clickCount: count, pressure: 0)!
}
for zoom: CGFloat in [0.65, 1, 1.55] {
    grid.tileScale = zoom
    for width: CGFloat in [220, 221, 425, 600, 774] {
        grid.updateFrame(width: width)
        let side = (100 * zoom).rounded()
        let rects = grid.entries.map { grid.tileRects[$0]! }
        check(rects.allSatisfy { $0.width == side && $0.height == side && grid.bounds.contains($0) }
              && zip(rects, rects.dropFirst()).allSatisfy { a, b in
                  (a.minY == b.minY && b.minX == a.maxX + 1) || (b.minX == 10 && b.minY == a.maxY + 1)
              }, "square tiles and 1 pt gutters at width \(width), zoom \(zoom)")
        picked.removeAll()
        opened.removeAll()
        let b = rects[1]
        grid.mouseDown(with: gridEvent(.leftMouseDown, at: CGPoint(x: b.midX, y: b.midY), count: 2))
        grid.mouseDown(with: gridEvent(.leftMouseDown, at: CGPoint(x: b.maxX + 0.5, y: b.midY)))
        grid.mouseDown(with: gridEvent(.leftMouseDown, at: CGPoint(x: b.midX, y: b.maxY + 0.5)))
        check(picked == [1] && opened == [1], "only the tile opens, gaps stay inactive at \(width) and \(zoom)")
    }
}
grid.tileScale = 1
grid.entries = [0, 1]
grid.updateFrame(width: 256)
grid.mouseMoved(with: gridEvent(.mouseMoved, at: CGPoint(x: 50, y: 80)))
for dark in [false, true] {
    let image = render(grid, dark ? "Quadrados-escuro" : "Quadrados-claro", dark: dark)
    let bg = red(image, 0, 0)
    let hover = red(image, 20, 50), selected = red(image, 121, 50)
    check(hover != selected && hover != bg && selected != bg && red(image, 110, 50) == bg,
          "selection and hover have distinct backgrounds separated by one empty column, dark=\(dark)")
    let width = (111..<256).filter { red(image, $0, 50) == selected }.count
    let height = (40..<150).filter { red(image, 116, $0) == selected }.count
    check(width == 100 && height == 100, "painted B selection is a 100 by 100 square, dark=\(dark)")
}
grid.removeFromSuperview()

let many = (0..<90).map { "testglyph\($0)" }.joined(separator: " ")
controller.generateGlyphs(many)
func findGrid(_ view: NSView) -> FontGridView? {
    if let grid = view as? FontGridView { return grid }
    return view.subviews.lazy.compactMap(findGrid).first
}
let liveGrid = findGrid(controller.overview)!
check(liveGrid.visibleRect.contains(liveGrid.tileRects[session.currentGlyphIndex]!) && liveGrid.visibleRect.minY > 0,
      "generation scrolls the last custom glyph into view")
session.undo()
let index = session.font.glyphIndex(named: "A")!
controller.openGlyphInEditor(index)
let editor = controller.editor!
editor.glyphDidChange()
editor.scale = 1
editor.origin = CGPoint(x: 50, y: 50)
controller.toolButtons[.rectangle]?.performClick(nil)
controller.dragInEditor(from: CGPoint(x: 100, y: 0), to: CGPoint(x: 300, y: 400))
let rectangle = session.currentLayer!
check(rectangle.paths.count == 1 && rectangle.paths[0].nodes.count == 4, "rectangle created by dragging")
let canvas = EditorView(session: session)
canvas.frame = CGRect(x: 0, y: 0, width: 480, height: 560)
canvas.scale = 1
canvas.origin = CGPoint(x: 40, y: 80)
let sides = [CGPoint(x: 100, y: 200), CGPoint(x: 300, y: 200),
             CGPoint(x: 200, y: 400), CGPoint(x: 200, y: 0)]

func checkOutlineSelections() {
    func refs(_ indices: [Int], path: Int = 0) -> Set<NodeRef> {
        Set(indices.map { NodeRef(path: path, node: $0) })
    }
    let corners = [3, 0, 1, 2]
    let whole = refs(corners)
    let pairs = [[3, 0], [1, 2], [2, 3], [0, 1]]
    editor.tool = .rectangle
    controller.dragInEditor(from: sides[1], to: CGPoint(x: 440, y: 280))
    check(editor.tool == .rectangle && session.currentLayer!.paths == rectangle.paths + [.rectangle(x0: 300, y0: 200, x1: 440, y1: 280)],
          "a second rectangle can still be drawn starting on an existing edge")
    session.undo()
    for (i, point) in sides.enumerated() {
        controller.clickInEditor(x: point.x, y: point.y)
        check(editor.tool == .select && session.selection == refs(pairs[i]), "single click selects both ends of side \(i)")
        controller.clickInEditor(x: point.x, y: point.y, double: true)
        check(session.selection == whole, "double click on side \(i) selects the whole rectangle")
    }
    controller.clickInEditor(x: 200, y: 200)
    check(session.selection.isEmpty && session.currentLayer == rectangle, "single click in empty interior clears selection")
    controller.clickInEditor(x: 300, y: 200)
    let side = render(canvas, "Lado")
    controller.clickInEditor(x: 303, y: 200, double: true)
    check(session.selection == whole, "the outside half of the stroke also selects the whole contour")
    let outline = render(canvas, "Contorno")
    func blue(_ image: CGContext, x: Int) -> Bool {
        let pixel = image.data!.assumingMemoryBound(to: UInt8.self) + 280 * image.bytesPerRow + 4 * x
        return Int(pixel[2]) - Int(pixel[0]) > 50
    }
    check(!blue(side, x: 140) && blue(side, x: 340) && blue(outline, x: 140) && blue(outline, x: 340),
          "blue stroke distinguishes one side from the whole contour")
    let dark = render(canvas, "Contorno-escuro", dark: true)
    check(blue(dark, x: 140) && blue(dark, x: 340), "selected sides are visible in dark mode")

    controller.dragInEditor(from: sides[1], to: CGPoint(x: 331, y: 218))
    check(session.selection == whole && session.currentLayer!.paths == [.rectangle(x0: 131, y0: 18, x1: 331, y1: 418)],
          "dragging by an already selected edge translates the entire contour")
    session.undo()
    check(session.currentLayer == rectangle, "one undo restores the entire contour")
    controller.clickInEditor(x: 100, y: 200, double: true)
    controller.clickInEditor(x: 300, y: 200)
    check(session.selection == refs([1, 2]), "click and release narrows a full selection to the side")
    controller.dragInEditor(from: sides[1], to: CGPoint(x: 350, y: 200))
    check(session.currentLayer!.paths == [.rectangle(x0: 100, y0: 0, x1: 350, y1: 400)],
          "dragging a single side leaves the opposite side in place")
    session.undo()
    check(session.currentLayer == rectangle, "one undo restores the side")

    // Hold the second click down and drag without a third mouse-down.
    func event(_ type: NSEvent.EventType, at x: CGFloat) -> NSEvent {
        let location = canvas.convert(canvas.toView(CGPoint(x: x, y: 200)), to: nil)
        return NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: 0,
                                 windowNumber: 0, context: nil, eventNumber: 0, clickCount: 2, pressure: 1)!
    }
    controller.clickInEditor(x: 300, y: 200)
    canvas.mouseDown(with: event(.leftMouseDown, at: 300))
    canvas.mouseDragged(with: event(.leftMouseDragged, at: 372))
    let dragging = render(canvas, "Arraste")
    canvas.mouseUp(with: event(.leftMouseUp, at: 372))
    check(session.selection == whole && session.currentLayer!.paths == [.rectangle(x0: 172, y0: 0, x1: 372, y1: 400)],
          "dragging on the second click moves the whole rectangle")
    let dropped = render(canvas, "Solto")
    check(red(dragging, 140, 280) < red(dropped, 140, 280) && blue(dragging, x: 212) && blue(dropped, x: 212),
          "only the drag shows a faint reference at the starting position")
    session.undo()
    check(session.currentLayer == rectangle, "double-click drag also undoes in one step")

    editor.scale = 0.25
    controller.clickInEditor(x: 316, y: 200)
    check(session.selection == refs([1, 2]), "four screen points from the edge at 25 percent zoom")
    controller.clickInEditor(x: 324, y: 200)
    check(session.selection.isEmpty, "six screen points miss the edge at 25 percent zoom")
    editor.scale = 1
    controller.clickInEditor(x: 100, y: 200)
    controller.clickInEditor(x: 300, y: 200, shift: true)
    check(session.selection == whole, "Shift adds the ends of another side")
    controller.clickInEditor(x: 100, y: 200, shift: true)
    check(session.selection == refs([1, 2]), "Shift removes both ends of a selected side")
    session.mutateCurrentLayer { $0.paths.append(.rectangle(x0: 150, y0: 100, x1: 250, y1: 300)) }
    controller.clickInEditor(x: 253, y: 200, double: true)
    check(session.selection == refs(corners, path: 1), "hit on an inner contour beats the surrounding filled area")
    session.undo()
    session.mutateCurrentLayer { $0.paths[0].closed = false }
    controller.clickInEditor(x: 100, y: 200)
    check(session.selection.isEmpty, "no closing edge is invented on an open path")
    controller.clickInEditor(x: 300, y: 200, double: true)
    check(session.selection == whole, "double click works on open contours")
    session.undo()
    check(session.currentLayer == rectangle, "selections leave the undo stack alone")
}
checkOutlineSelections()

for (i, point) in sides.enumerated() {
    editor.tool = i == 0 ? .rectangle : .select
    controller.clickInEditor(x: point.x, y: point.y, option: true)
    let curve = session.currentLayer!
    let nodes = curve.paths[0].nodes
    let controls = nodes.filter { $0.type == .offcurve }
    if i == 0 {
        let handles = render(canvas, "Alcas")
        for control in controls {
            let at = canvas.toView(CGPoint(x: control.x, y: control.y))
            let cx = Int(at.x.rounded()), cy = 559 - Int(at.y.rounded())
            let ring = (-3...3).contains { dy in red(handles, cx - 2, cy + dy) < 220 }
            check(ring, "Option-click reveals a visible control at y=\(control.y)")
        }
    }
    check(editor.tool == .select && curve.paths.count == 1 && nodes.count == 6 && controls.count == 2
          && nodes.filter { $0.type == .curve }.count == 1, "Option-click creates just two controls on side \(i)")
    check(controls.allSatisfy { i < 2 ? $0.x == point.x : $0.y == point.y }
          && GlyphPathBuilder.path(for: curve.paths[0])!.boundingBoxOfPath == CGRect(x: 100, y: 0, width: 200, height: 400),
          "conversion keeps side \(i) straight")
    let first = controls[0]
    let start = CGPoint(x: first.x, y: first.y)
    let end = CGPoint(x: first.x + (i == 0 ? -88 : i == 1 ? 50 : 0), y: first.y + (i < 2 ? 0 : 50))
    controller.dragInEditor(from: start, to: end)
    let moved = session.currentLayer!.paths[0].nodes
    if i == 0 { _ = render(canvas, "Curva") }
    check(zip(moved, nodes).filter { $0 != $1 }.count == 1 && moved.contains(controls[1]),
          "drag moves only one new control on side \(i)")
    session.undo()
    check(session.currentLayer == curve, "undo drag on side \(i)")
    session.undo()
    check(session.currentLayer == rectangle, "undo conversion on side \(i)")
}

editor.tool = .select
controller.clickInEditor(x: 105, y: 0, option: true)
check(session.currentLayer == rectangle && session.selection == [NodeRef(path: 0, node: 0)],
      "a corner wins over the end of the adjacent line")
controller.clickInEditor(x: 200, y: 200, option: true)
check(session.currentLayer == rectangle, "Option-click in empty space adds no controls")
controller.clickInEditor(x: 100, y: 180, option: true)
let curved = session.currentLayer!
controller.clickInEditor(x: 100, y: 180, option: true)
check(session.currentLayer == curved, "repeated Option-click never adds controls to an existing cubic")
let curveRefs = curved.paths[0].nodes.indices.map { NodeRef(path: 0, node: $0) }
controller.clickInEditor(x: 97, y: 180, double: true)
check(session.selection == Set(curveRefs), "double click on a cubic selects its contour including controls")
controller.clickInEditor(x: 100, y: 180)
check(session.selection == Set(curveRefs.filter { curved.paths[0].nodes[$0.node].type == .offcurve }),
      "single click on a cubic still selects only its handles")
let reread = try GlyphsFile.parse(data: Data(GlyphsFile.serialize(session.font).utf8))
check(reread.glyph(named: "A")!.layers[0].paths == curved.paths, "controls on closing side survive save and reopen")
session.undo()
check(session.currentLayer == rectangle, "no extra undo snapshot on the repeated click")

func key(_ view: EditorView, down: Bool, repeatKey: Bool = false) {
    let event = NSEvent.keyEvent(with: down ? .keyDown : .keyUp, location: .zero, modifierFlags: [], timestamp: 0,
                                windowNumber: view.window?.windowNumber ?? 0, context: nil, characters: " ",
                                charactersIgnoringModifiers: " ", isARepeat: repeatKey, keyCode: 49)!
    if down { view.keyDown(with: event) } else { view.keyUp(with: event) }
}

session.selection = [NodeRef(path: 0, node: 0)]
let beforePreview = session.font
let savedSelection = session.selection
let editing = render(canvas, "Edicao")
key(canvas, down: true)
key(canvas, down: true, repeatKey: true)
let filled = render(canvas, "Espaco")
check(red(editing, 240, 280) > 240 && red(filled, 240, 280) < 12,
      "Space switches from outline to solid black")
var outliers = 0
for y in 0..<560 {
    for x in 0..<480 {
        let inside = (140..<340).contains(x) && (80..<480).contains(y)
        if inside ? red(filled, x, y) > 12 : red(filled, x, y) < 252 { outliers += 1 }
    }
}
check(outliers == 0, "preview has no handles, metrics, guides, stroke or HUD")
let night = render(canvas, "Espaco-escuro", dark: true)
check(red(night, 240, 280) > 230 && red(night, 55, 55) < 45, "Space uses contrasting ink in dark mode")
key(canvas, down: false)
check(pixels(render(canvas, "Restaurado")) == pixels(editing) && !canvas.showFill,
      "release restores the exact image and fill preference")
canvas.showFill = true
key(canvas, down: true)
key(canvas, down: false)
check(canvas.showFill, "manual fill remains enabled when originally enabled")
editor.tool = .rectangle
key(editor, down: true)
check(controller.editContainer.metricsView.superview?.isHidden == true,
      "floating metrics do not cover the clean preview")
let start = editor.origin
controller.dragInEditor(from: CGPoint(x: 100, y: 200), to: CGPoint(x: 157, y: 178), steps: 1)
check(editor.origin == CGPoint(x: start.x + 57, y: start.y - 22), "Space-drag pans by the screen delta")
key(editor, down: false)
check(controller.editContainer.metricsView.superview?.isHidden == false,
      "floating metrics return on key-up")
check(editor.tool == .rectangle && session.font == beforePreview && session.selection == savedSelection,
      "Space-drag preserves tool, selection and document")
key(editor, down: true)
NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: controller.window)
check(controller.editContainer.metricsView.superview?.isHidden == false,
      "window deactivation also restores floating metrics")
controller.clickInEditor(x: 100, y: 200, option: true)
check(session.currentLayer == curved, "losing key window cancels temporary hand mode")
session.undo()
editor.tool = .text
editor.lineNames = ["A"]
editor.caret = 1
key(editor, down: true)
key(editor, down: false)
check(editor.lineNames == ["A", "space"], "Space in the text tool still types a space")

/// Compare the actual Space preview and the lower preview through a full
/// edit cycle. A direction change must leave two independently movable paths.
func checkPrimitiveDrawing() {
    var font = SampleFont.make()
    let master = font.masters[0].id
    font.masters[0].ascender = 800
    font.masters[0].descender = -200
    font.glyphs = [Glyph(name: "A", unicode: 65, layers: [Layer(layerId: master, width: 600)])]
    let session = FontSession(font: font)
    let window = MainWindowController(session: session)
    window.openGlyphInEditor(0)
    window.window?.contentView?.layoutSubtreeIfNeeded()
    let editor = window.editor!
    check(editor.bounds.width > 0 && editor.bounds.height > 0, "shape test canvas has a drawable frame")
    let canvas = EditorView(session: session)
    canvas.frame = CGRect(x: 0, y: 0, width: 600, height: 500)
    canvas.scale = 1
    canvas.origin = .zero
    let lower = EditPreviewView(frame: CGRect(x: 0, y: 0, width: 688, height: 550))
    lower.masterID = master
    func point(_ type: NSEvent.EventType, _ p: CGPoint, shift: Bool) -> NSEvent {
        let location = editor.convert(editor.toView(p), to: nil)
        return NSEvent.mouseEvent(with: type, location: location, modifierFlags: shift ? .shift : [],
                                  timestamp: 0, windowNumber: window.window!.windowNumber, context: nil,
                                  eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    func draw(_ a: CGPoint, _ b: CGPoint, shift: Bool) {
        editor.mouseDown(with: point(.leftMouseDown, a, shift: shift))
        editor.mouseDragged(with: point(.leftMouseDragged, b, shift: shift))
        editor.mouseUp(with: point(.leftMouseUp, b, shift: shift))
    }
    func ink(_ name: String, x: Int, filled: Bool) {
        lower.font = session.font
        key(canvas, down: true)
        let image = render(canvas, name)
        key(canvas, down: false)
        let strip = render(lower, name + "-faixa")
        // One 300pt cell centered at 50% scale in the 688pt preview.
        let a = red(image, x, 249)
        let b = red(strip, 194 + x / 2, 299)
        check((filled ? a < 30 : a > 245) && (filled ? b < 55 : b > 240),
              "\(name) · same ink on canvas and lower preview (\(a), \(b))")
    }
    editor.scale = 1
    editor.origin = CGPoint(x: 24, y: 48)
    editor.tool = .ellipse
    draw(CGPoint(x: 50, y: 50), CGPoint(x: 450, y: 450), shift: false)
    draw(CGPoint(x: 150, y: 150), CGPoint(x: 350, y: 350), shift: false)
    ink("01-Disco", x: 250, filled: true)
    let original = session.currentLayer!
    session.selection = [NodeRef(path: 1, node: 2)]
    let selectedPoint = original.paths[1].nodes[2].point
    window.correctPathDirection(nil)
    ink("02-Anel", x: 250, filled: false)
    check(session.selection.count == 1 && session.selection.allSatisfy {
        session.currentLayer!.paths[$0.path].nodes[$0.node].point == selectedPoint
    }, "correct direction keeps the point under selection")
    let ring = session.currentLayer!
    var stages = [original, ring]
    session.undo()
    check(session.currentLayer == original, "one undo restores the initial solid disk")
    session.redo()
    check(session.currentLayer == ring, "redo restores the counter")
    for shift in [200, -140] {
        let dx = Double(shift)
        session.mutateCurrentLayer { layer in
            for i in layer.paths[1].nodes.indices { layer.paths[1].nodes[i].x += dx }
        }
        let before = session.currentLayer!
        let x = shift > 0 ? 400 : 150
        ink(shift > 0 ? "03-Cruzamento" : "05-Cruzamento", x: x, filled: false)
        window.correctPathDirection(nil)
        ink(shift > 0 ? "04-Unidos" : "06-Unidos", x: x, filled: true)
        if shift > 0 { stages += [before, session.currentLayer!] }
        let paths = session.currentLayer!.paths
        check(paths.count == 2 && paths[0] == before.paths[0] && paths[1] == before.paths[1].reversed(),
              "partial overlap adds ink without merging geometry, dx=\(shift)")
        session.undo()
        check(session.currentLayer == before, "one undo restores crossing contours")
        session.undo()
        check(session.currentLayer == ring, "second undo returns the smaller circle to the center")
    }
    session.undo()
    session.undo()
    session.undo()
    check(session.font == font, "two independent creation steps")

    // Save and reopen the four stages before comparing their filled previews.
    var demo = FontDocument(familyName: "Direção dos vetores", masters: font.masters)
    demo.glyphs = zip("ABCD".unicodeScalars, stages).map { code, layer in
        Glyph(name: String(code), unicode: code.value, layers: [layer])
    }
    demo.extra["DisplayStrings"] = .array([.string("ABCD")])
    let data = Data(GlyphsFile.serialize(demo).utf8)
    let copy = try! GlyphsFile.parse(data: data)
    check(copy.glyphs.map { $0.layers[0].paths.map { $0.signedArea > 0 } } ==
          [[true,true], [true,false], [true,false], [true,true]], "directions survive saving and reopening")
    let proof = EditorView(session: FontSession(font: copy))
    proof.frame = CGRect(x: 0, y: 0, width: 960, height: 200)
    proof.lineNames = copy.glyphNames(inText: copy.displayStrings[0])
    proof.scale = 0.4
    proof.origin = .zero
    key(proof, down: true)
    let preview = render(proof, "Direcao")
    key(proof, down: false)
    check(red(preview, 100, 100) < 30 && red(preview, 340, 100) > 245 &&
          red(preview, 640, 100) > 245 && red(preview, 880, 100) < 30,
          "Space uses winding for the edited glyph and its three neighbours")
    if let folder = ProcessInfo.processInfo.environment["TIPUS_INTERACTION_SAMPLES"] {
        try! data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("Direcao.glyphs"))
    }
    let a = CGPoint(x: 300.3, y: 300.7)
    for tool in [EditorView.Tool.ellipse, .rectangle] {
        editor.tool = tool
        editor.scale = 0.75
        for (x, y) in [(456, 360), (240, 498), (104, 176), (348, 78)] {
            let b = CGPoint(x: x, y: y)
            draw(a, b, shift: true)
            let box = GlyphPathBuilder.path(for: session.currentLayer!.paths[0])!.boundingBoxOfPath
            let side = abs(CGFloat(x) - 300)
            check(box == CGRect(x: min(300, CGFloat(x)), y: y > 300 ? 301 : 301 - side,
                                width: side, height: side), "Shift locks \(tool) to the horizontal span in quadrant \(x),\(y)")
            session.undo()
        }
        let b = CGPoint(x: 440, y: 390)
        draw(a, b, shift: false)
        let free = GlyphPathBuilder.path(for: session.currentLayer!.paths[0])!.boundingBoxOfPath
        check(free.width == 140 && free.height == 89, "unconstrained \(tool) keeps independent dimensions")
        session.undo()
        editor.mouseDown(with: point(.leftMouseDown, a, shift: false))
        editor.mouseDragged(with: point(.leftMouseDragged, b, shift: false))
        func modifier(_ down: Bool) {
            editor.flagsChanged(with: NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: down ? .shift : [],
                timestamp: 0, windowNumber: window.window!.windowNumber, context: nil,
                characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 56)!)
        }
        let unconstrained = pixels(render(editor, "Livre-\(tool)"))
        modifier(true)
        check(pixels(render(editor, "Travado-\(tool)")) != unconstrained, "press Shift without moving redraws \(tool)")
        modifier(false)
        check(pixels(render(editor, "Solto-\(tool)")) == unconstrained, "release Shift restores exact free preview")
        modifier(true)
        editor.mouseUp(with: point(.leftMouseUp, b, shift: true))
        let locked = GlyphPathBuilder.path(for: session.currentLayer!.paths[0])!.boundingBoxOfPath
        check(locked.width == 140 && locked.height == 140, "mouse up commits constrained \(tool) after modifier change")
        session.undo()
        check(session.font == font, "changing Shift does not add undo steps")
    }
    window.window?.orderOut(nil)
}
checkPrimitiveDrawing()
