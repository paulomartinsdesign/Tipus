import AppKit
import TipusCore
@testable import Tipus

let _ = NSApplication.shared
NSApp.appearance = NSAppearance(named: .aqua)
func check(_ ok: Bool, _ name: String) {
    guard ok else { print("FAILED", name); exit(1) }
    print("pass", name)
}

// Test the editor and the controls on a private window. No global mouse events.
var light = FontMaster(id: "L", name: "Light")
light.axesValues = [100]
var bold = FontMaster(id: "H", name: "Bold")
bold.axesValues = [700]
let layers = [Layer(layerId: "L", width: 600), Layer(layerId: "H", width: 600)]
var original = FontDocument(familyName: "Preview", masters: [light, bold], glyphs: [
    Glyph(name: "A", unicode: 65, layers: layers),
    Glyph(name: "B", unicode: 66, layers: layers),
])
original.axes = [Axis(name: "Weight", tag: "wght")]
let session = FontSession(font: original)
let controller = MainWindowController(session: session)
let window = controller.window!
let root = window.contentView!
controller.openGlyphInEditor(0)
root.layoutSubtreeIfNeeded()
let box = controller.editContainer!
let editor = box.editor, bar = box.bottomBar, divider = box.divider, preview = box.preview
editor.fitToView()

func sample(_ name: String) {
    guard let folder = ProcessInfo.processInfo.environment["TIPUS_PREVIEW_SAMPLES"] else { return }
    root.layoutSubtreeIfNeeded()
    let view = box
    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
    view.cacheDisplay(in: view.bounds, to: rep)
    let url = URL(fileURLWithPath: folder).appendingPathComponent(name + ".png")
    try! rep.representation(using: .png, properties: [:])!.write(to: url)
}

// Read a single row / column of ink in the actual AppKit rendering.
func render(_ view: NSView, dark: Bool = false) -> CGContext {
    let w = Int(view.bounds.width), h = Int(view.bounds.height)
    let bitmap = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                           space: CGColorSpace(name: CGColorSpace.sRGB)!,
                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    NSAppearance(named: dark ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: false)
        view.draw(view.bounds)
    }
    return bitmap
}

func bands(_ view: NSView, vertical: Bool = false, at: Double = 0.5, dark: Bool = false) -> [Int] {
    let bitmap = render(view, dark: dark)
    let w = bitmap.width, h = bitmap.height
    let px = bitmap.data!.assumingMemoryBound(to: UInt8.self)
    var widths: [Int] = []
    var inBand = false
    for i in 0..<(vertical ? h : w) {
        let x = vertical ? Int(Double(w) * at) : i
        let y = vertical ? i : Int(Double(h) * at)
        let ink = abs(Int(px[(y * w + x) * 4]) - Int(px[0])) > 16
        if ink && !inBand { widths.append(0) }
        if ink { widths[widths.count - 1] += 1 }
        inBand = ink
    }
    return widths
}

let canvas = EditorView(session: session)
canvas.frame = CGRect(x: 0, y: 0, width: 600, height: 1000)
canvas.origin = CGPoint(x: 0, y: 200)
canvas.scale = 1
canvas.showMetrics = false
canvas.showData = false
func guide(_ dark: Bool = false) -> Bool {
    bands(canvas, at: 0.4, dark: dark).filter { $0 > 16 }.count == 2
}
check(guide() && guide(true) && session.font == original && !session.canUndo, "empty A has two faint strokes, without editing the font")
check(GlyphGuide.line(for: Glyph(name: "customQA"), size: 20, opacity: 1) == nil &&
      GlyphGuide.line(for: Glyph(name: "space", unicode: 32), size: 20, opacity: 1) == nil, "no invented guide for custom names or space")
sample("Guia")
editor.tool = .rectangle
func drawEvent(_ type: NSEvent.EventType, x: CGFloat, y: CGFloat) -> NSEvent {
    mouse(type, editor.convert(editor.toView(CGPoint(x: x, y: y)), to: nil))
}
let row = 1 - editor.toView(CGPoint(x: 0, y: 610)).y / editor.bounds.height
let strokes = bands(editor, at: row)
editor.mouseDown(with: drawEvent(.leftMouseDown, x: 120, y: 130))
editor.mouseDragged(with: drawEvent(.leftMouseDragged, x: 480, y: 580))
check(bands(editor, at: row) == strokes && session.currentLayer!.paths.isEmpty, "guide remains behind a provisional rectangle")
sample("Arraste")
editor.mouseUp(with: drawEvent(.leftMouseUp, x: 480, y: 580))
editor.tool = .select
check(!guide() && bands(editor, at: row) != strokes, "committing the rectangle hides the guide")
session.undo()
check(guide(), "clearing the drawing restores the guide")
session.redo()
check(!guide(), "redo hides the guide again")

func mouse(_ type: NSEvent.EventType, _ point: CGPoint, clicks: Int = 1) -> NSEvent {
    NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                       context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
}
func drag(_ dx: CGFloat, _ dy: CGFloat) {
    let p = divider.convert(CGPoint(x: divider.bounds.midX, y: divider.bounds.midY), to: nil)
    let q = CGPoint(x: p.x + dx, y: p.y + dy)
    divider.mouseDown(with: mouse(.leftMouseDown, p))
    divider.mouseDragged(with: mouse(.leftMouseDragged, q))
    divider.mouseUp(with: mouse(.leftMouseUp, q))
    root.layoutSubtreeIfNeeded()
}
func press(_ b: NSButton) {
    b.performClick(nil)
    root.layoutSubtreeIfNeeded()
}
session.mutate { $0.glyphs[0].layers[1].paths = [.rectangle(x0: 45, y0: 130, x1: 555, y1: 580)] }
let openSize = editor.bounds.size, origin = editor.origin, zoom = editor.scale
check(!box.previewVisible && preview.frame.height == 0 && divider.isHidden && bar.text.isHidden, "preview starts collapsed")
check([bar.eye, bar.source, bar.invert, bar.fill, bar.features, bar.automatic, bar.ltr, bar.rtl, bar.vertical, bar.minus, bar.plus]
    .allSatisfy { $0.image != nil }, "all icon buttons have symbols on this macOS")
press(bar.eye)
check(box.previewVisible && bar.eye.active && !bar.text.isHidden && preview.frame.height == 186 &&
      editor.frame.minY == divider.frame.maxY && preview.frame.maxY == divider.frame.minY, "eye opens a lower pane")
check(box.makeInstanceMenu().items.first?.state == .on && preview.instances.isEmpty && bands(preview).count == 1,
      "without instances a single rectangle appears exactly once")
drag(5, 42)
check(preview.frame.height == 228 && editor.scale == zoom, "divider tracks the vertical distance, without changing zoom")
let before = bands(preview)
let savedDrawing = session.font
func firstPixel() -> UInt8 {
    let bitmap = render(preview)
    return bitmap.data!.assumingMemoryBound(to: UInt8.self)[0]
}
let upperRow = bands(preview, at: 0.3)
let lowerRow = bands(preview, at: 0.7)
check(firstPixel() > 240 && upperRow != lowerRow, "asymmetric drawing starts on light paper")
press(bar.invert)
check(firstPixel() < 60 && bar.invert.active && bands(preview) == before, "invert changes contrast and preserves geometry")
press(bar.flip)
check(bar.flip.active && bands(preview, at: 0.3) == lowerRow && bands(preview, at: 0.7) == upperRow,
      "F flips the preview vertically")
bar.slider.doubleValue = 6
bar.slider.sendAction(bar.slider.action, to: bar.slider.target)
check(preview.blurRadius == 6 && bands(preview)[0] > before[0] && editor.scale == zoom,
      "slider softens only the preview edge")
sample("Desfoque")
bar.slider.doubleValue = 0
bar.slider.sendAction(bar.slider.action, to: bar.slider.target)
press(bar.flip)
press(bar.invert)
let sizeMenu = preview.menu(for: mouse(.rightMouseDown, .zero))!
choose(sizeMenu.item(withTag: 50)!)
check(preview.zoom == 0.5 && bands(preview)[0] < before[0] && editor.scale == zoom, "preview size is independent")
choose(sizeMenu.item(withTag: 100)!)
check(session.font == savedDrawing && bands(preview) == before, "all preview effects are reversible and leave the document untouched")
press(bar.eye)
check(!box.previewVisible && editor.bounds.size == openSize && editor.origin == origin, "closing reclaims all space and preserves the drawing position")
press(bar.eye)
check(preview.frame.height == 228, "reopening keeps the chosen height")
sample("Inferior")
press(bar.vertical)
check(bar.vertical.active && editor.verticalText && preview.direction == .topToBottom &&
      preview.frame.width == 220 && preview.frame.minX == divider.frame.maxX && editor.frame.maxX == divider.frame.minX &&
      preview.frame.height == editor.frame.height, "vertical writing moves the preview to the right")
drag(-39, 12)
check(preview.frame.width == 259 && bands(preview).count == 1, "horizontal drag widens the right preview")
sample("Vertical")
press(bar.rtl)
check(bar.rtl.active && !bar.vertical.active && preview.direction == .rightToLeft && preview.frame.height == 228,
      "RTL restores the bottom height")
press(bar.vertical)
check(preview.frame.width == 259, "the right pane has its own size")
drag(-4000, 0)
check(preview.frame.width <= box.bounds.width * 0.6 + 1 && editor.bounds.width > 0, "split leaves room for editing")
divider.mouseDown(with: mouse(.leftMouseDown, .zero, clicks: 2))
check(preview.frame.width == 220, "double click restores the default width")
press(bar.automatic)
check(editor.automaticDirection && preview.automaticDirection && bar.automatic.active && preview.frame.height == 228, "auto direction restores horizontal preview")
press(bar.ltr)
check(!editor.automaticDirection && bar.ltr.active && preview.direction == .leftToRight, "explicit LTR")
press(bar.kerning)
check(editor.kerningMode == .locked && bar.kerning.image != nil && preview.showKerning, "To locks spacing but keeps kerning")
press(bar.kerning)
check(editor.kerningMode == .off && !preview.showKerning && !bar.kerning.active, "To disables kerning")
press(bar.kerning)
check(editor.kerningMode == .on && preview.showKerning && bar.kerning.active, "To restores kerning")

func type(_ text: String) {
    bar.text.stringValue = text
    bar.text.sendAction(bar.text.action, to: bar.text.target)
}
func choose(_ item: NSMenuItem) {
    guard let action = item.action, NSApp.sendAction(action, to: item.target, from: item) else {
        print("FAILED menu action", item.title)
        exit(1)
    }
    root.layoutSubtreeIfNeeded()
}

session.mutate { font in
    font.instances = [Instance(name: "Regular", axesValues: [200]),
                      Instance(name: "Regular", axesValues: [600]),
                      Instance(name: "Hidden", active: false, axesValues: [300]),
                      Instance(name: "Variable")]
    font.instances[3].extra["type"] = .string("variable")
}
let saved = session.font
type("AAAAAAAAAAAA")
check(editor.lineNames.count == 12 && bands(preview).count == 12, "repetitions explicitly entered in the tab stay visible")
type("AA")
let menu = box.makeInstanceMenu()
let styles = menu.items.filter { $0.title == "Regular" }
check(styles.count == 2 && menu.item(withTitle: "Hidden") == nil && menu.item(withTitle: "Variable") == nil,
      "menu excludes inactive and variable instances but preserves duplicate names")
choose(styles[1])
let heavy = bands(preview)
check(box.previewMode == .instance(1) && heavy.count == 2, "one instance renders the entire tab")
choose(styles[0])
let thin = bands(preview)
check(thin.count == 2 && thin[0] < heavy[0], "different coordinates interpolate visibly different widths")
choose(menu.item(withTitle: "Mostrar todas as instâncias")!)
let together = bands(preview)
check(preview.comparesInstances && preview.instances.count == 2 && together.count == 2 && together[0] < together[1],
      "comparison shows the active glyph once for each style, even in a text tab")
press(bar.zoom)
sample("Comparacao")
press(bar.vertical)
check(bands(preview, vertical: true).count == 2, "the comparison stacks in the right pane")
press(bar.ltr)
func visibility() -> [NSMenuItem] {
    box.makeInstanceMenu().item(withTitle: "Visíveis na comparação")!.submenu!.items
}
choose(visibility()[0])
check(preview.instances == [saved.instances[1]] && bands(preview).count == 1 && !visibility()[1].isEnabled,
      "one visible style stays in comparison mode and can't be hidden")
choose(visibility()[0])
choose(box.makeInstanceMenu().items[0])
check(box.previewMode == .current && bands(preview).count == 2 && session.currentMasterID == "L" && session.font == saved,
      "returning to the master restores the tab without mutating the source")
let second = preview.convert(CGPoint(x: preview.bounds.midX + 0.6 * (preview.bounds.height - 50), y: preview.bounds.midY), to: nil)
preview.mouseDown(with: mouse(.leftMouseDown, second, clicks: 2))
check(editor.activePosition == 1 && window.firstResponder === editor, "double click activates the second occurrence of the same glyph")
box.focusKerning(cursor: 1)
press(bar.eye)
check(window.firstResponder === editor && !box.previewVisible, "closing the focused preview returns keyboard focus to the editor")
press(bar.vertical)
check(editor.frame.width == box.bounds.width && !box.previewVisible, "direction changes do not open a closed pane")
press(bar.eye)
check(preview.frame.width == 220, "opening after a direction change respects the new axis")
choose(box.makeInstanceMenu().items.first { $0.title == "Regular" }!)
session.mutate { $0.instances.removeAll() }
check(box.previewMode == .current && preview.instances.isEmpty, "deleting the instance restores the current master")
