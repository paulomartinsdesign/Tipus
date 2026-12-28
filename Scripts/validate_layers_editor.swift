import AppKit
import TipusCore
@testable import Tipus

let _ = NSApplication.shared
NSApp.appearance = NSAppearance(named: .aqua)
func check(_ condition: Bool, _ label: String) {
    guard condition else { print("FAILED", label); exit(1) }
    print("pass", label)
}
func descendants<T: NSView>(_ type: T.Type, of view: NSView) -> [T] {
    (view as? T).map { [$0] } ?? view.subviews.flatMap { descendants(type, of: $0) }
}
func master(_ name: String, _ value: Double) -> FontMaster {
    var m = FontMaster(id: name, name: name)
    m.axesValues = [value]
    return m
}
func drawing(_ id: String, _ x: Double, _ width: Double, _ height: Double) -> Layer {
    var l = Layer(layerId: id, width: 500)
    l.paths = [.rectangle(x0: x, y0: 0, x1: x + width, y1: height)]
    return l
}
let light = drawing("Light", 120, 230, 690)
let medium = drawing("Medium", 77, 300, 660)
let bold = drawing("Bold", 40, 390, 720)
let glyph = Glyph(name: "B", unicode: 66, layers: [light, medium, bold])
var font = FontDocument(familyName: "Camadas", masters: [master("Light", 300), master("Medium", 500), master("Bold", 700)],
                        glyphs: [glyph, Glyph(name: "C", layers: [light, medium, bold])])
font.axes = [Axis(name: "Weight", tag: "wght")]
font.kerning = ["Light": ["B": ["C": -32]]]
if let folder = ProcessInfo.processInfo.environment["TIPUS_LAYER_SAMPLES"] {
    var demo = font
    demo.familyName = "Comparação de pesos"
    demo.glyphs = [glyph]
    demo.kerning = [:]
    let layers = zip(font.masters, [40.0, 80.0, 120.0]).map { master, weight -> Layer in
        var layer = Layer(layerId: master.id, width: 600)
        layer.paths = [.ellipse(x0: 50, y0: -12, x1: 550, y1: 712),
                       OutlinePath.ellipse(x0: 50 + weight, y0: weight - 12,
                                           x1: 550 - weight, y1: 712 - weight).reversed()]
        return layer
    }
    demo.glyphs.append(Glyph(name: "O", unicode: 79, layers: layers))
    try GlyphsFile.serialize(demo).write(to: URL(fileURLWithPath: folder).appendingPathComponent("Camadas.glyphs"),
                                         atomically: true, encoding: .utf8)
}
let session = FontSession(font: font)
let controller = MainWindowController(session: session)
let editor = controller.editor!
let window = controller.window!
controller.openGlyphInEditor(0)
func layout() { window.contentView!.layoutSubtreeIfNeeded() }
layout()
editor.scale = 0.68
editor.origin = CGPoint(x: editor.bounds.midX - 170, y: editor.bounds.midY - 238)
let initialOrigin = editor.origin
func row(_ id: String) -> LayerRowView {
    descendants(LayerRowView.self, of: controller.inspector).first { $0.masterID == id }!
}
func eye(_ id: String) {
    descendants(HoverIconButton.self, of: row(id)).first!.performClick(nil)
    layout()
}
func activate(_ id: String) {
    let view = row(id)
    let p = view.convert(NSPoint(x: 55, y: 10), to: nil)
    view.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: p, modifierFlags: [], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
    layout()
}
@discardableResult
func image(_ name: String, _ view: NSView) -> Data {
    layout()
    let b = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: b)
    let data = b.representation(using: .png, properties: [:])!
    if let folder = ProcessInfo.processInfo.environment["TIPUS_LAYER_SAMPLES"] {
        try! data.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }
    return data
}
func menu(_ id: String) -> NSMenu { row(id).makeLayerMenu!(id)! }
func perform(_ title: String, _ menu: NSMenu) {
    let i = menu.indexOfItem(withTitle: title)
    guard i >= 0 && menu.items[i].isEnabled else { print("FAILED unavailable", title); exit(1) }
    menu.performActionForItem(at: i)
    layout()
}
check(editor.showAllMasters && row("Light").selected && !row("Bold").hiddenLayer, "all masters initially visible")
eye("Medium")
let blue = image("Comparacao", editor)
image("Camadas", window.contentView!.superview!)
eye("Bold")
check(image("Oculta", editor) != blue && !row("Light").hiddenLayer, "eye removes only the requested outline")
check(session.currentLayer == light && session.font == font && !session.canUndo, "eye does not select or edit")
eye("Bold")
check(image("Visivel", editor) == blue, "second click restores the outline")
activate("Bold")
check(session.currentLayer == bold && row("Bold").selected, "row click edits that weight")
check(editor.origin == initialOrigin && editor.scale == 0.68, "same zoom and origin between masters")
check(row("Medium").hiddenLayer, "hidden third weight stays hidden")
let on = image("Bold", editor)
eye("Bold")
check(on == image("Ativa", editor), "active layer always remains editable")
activate("Light")
check(row("Bold").hiddenLayer, "active eye governs visibility after switching")
let colors = menu("Bold").item(withTitle: "Cor da referência")!.submenu!
perform("Laranja", colors)
check(!row("Bold").hiddenLayer && image("Laranja", editor) != blue, "reference tint changes overlay and enables its eye")
controller.openGlyphInEditor(1)
layout()
check(!row("Bold").hiddenLayer && row("Medium").hiddenLayer, "visibility follows master across glyphs")
controller.openGlyphInEditor(0)
layout()
editor.showAllMasters = false
check(row("Bold").hiddenLayer && row("Light").hiddenLayer, "global toggle synchronizes eyes")
editor.showAllMasters = true
check(!row("Medium").hiddenLayer && !row("Bold").hiddenLayer, "show all synchronizes eyes")
check(!session.canUndo && session.font == font, "all display changes stay outside the font")
check(menu("Medium").item(withTitle: "Reinterpolar")!.isEnabled, "three sources enable reinterpolation")
perform("Reinterpolar métricas", menu("Medium"))
let spaced = session.currentGlyph!.layer(for: "Medium")!
let margins = session.font.sidebearings(of: spaced)
check(margins.left == 80 && margins.right == 110, "spacing uses interpolated sidebearings")
check(session.font.outlineBounds(of: spaced)!.maxY == 660 && spaced.width == 490,
      "metrics preserve the custom drawing and derive advance")
check(session.currentMasterID == "Light", "context action on inactive layer does not switch masters")
session.undo()
check(session.font == font, "metrics undo restores all drawings")
perform("Reinterpolar", menu("Medium"))
let rebuilt = session.currentGlyph!.layer(for: "Medium")!
check(rebuilt.paths == drawing("Medium", 80, 310, 705).paths && rebuilt.width == 500, "rebuild excludes target and mixes neighboring masters")
check(session.font.glyphs[1] == font.glyphs[1], "only current glyph changes")
session.undo()
let copy = try session.configureMaster(id: "Light", duplicate: true, name: "Regular", coordinates: [400])
layout()
check(session.currentMasterID == copy && session.currentLayer?.paths == light.paths, "new weight copies drawing and selects the result")
check(session.font.kerning[copy] == font.kerning["Light"] && session.font.glyphs[1].layers.count == 4, "kerning and other glyphs copied")
check(session.font.masters.last?.axesValues == [400], "distinct new position")
let before = session.font
do {
    try session.configureMaster(id: copy, duplicate: false, name: "Duplicate", coordinates: [700])
    check(false, "duplicate rejected")
} catch { check(session.font == before, "duplicate position rejected before mutation") }
try session.configureMaster(id: copy, duplicate: false, name: "Book", coordinates: [410])
check(session.font.masters.last?.name == "Book" && session.font.masters.last?.axesValues == [410], "rename and reposition")
let parsed = try GlyphsFile.parse(data: Data(GlyphsFile.serialize(session.font).utf8))
check(parsed.masters.last?.name == "Book" && parsed.masters.last?.axesValues == [410], "master survives file round trip")
session.undo()
session.undo()
check(session.font == font, "undo adding and renaming")
perform("Criar cópia de segurança", menu("Light"))
let backup = session.currentLayerID!
check(row(backup).secondary && session.currentLayer?.paths == light.paths, "backup is indented and has its own editable copy")
session.mutateCurrentLayer { $0.width = 484 }
perform("Usar como mestra", menu(backup))
check(session.currentLayer?.width == 484 && session.currentGlyph!.layer(for: backup)?.width == 500,
      "restoring a backup keeps the previous master")
session.undo()
session.undo()
session.undo()
try session.addPaletteLayer(masterID: "Bold", palette: 0xFFFF)
check(session.currentLayer?.colorPaletteIndex() == 0xFFFF, "palette text color layer")
session.undo()
let types = menu("Bold").item(withTitle: "Nova camada")!.submenu!
perform("Cor", types)
check(session.currentMasterID == "Bold" && session.currentLayer?.isPaintLayer == true, "new paint layer belongs to context master")
session.undo()
var two = font
two.masters.remove(at: 1)
for i in two.glyphs.indices { two.glyphs[i].layers.remove(at: 1) }
session.replace(font: two)
layout()
check(!menu("Bold").item(withTitle: "Reinterpolar")!.isEnabled, "only two masters cannot overwrite each other")
let brace = two.addBraceLayer(glyph: "B", masterID: "Light", coordinates: [500])!
session.replace(font: two)
layout()
perform("Reinterpolar", menu(brace))
check(session.currentGlyph!.layer(for: brace)?.paths == rebuilt.paths, "intermediate layer interpolates from two masters")
var incomplete = font
incomplete.glyphs[0].layers[1].paths = []
let partial = incomplete.glyphs[0]
check(!incomplete.compatibilityIssues(of: partial).isEmpty && incomplete.compatibilityIssues(of: partial.drawnLayersForComparison).isEmpty,
      "unfinished layer suppresses only the live warning, never validation")
incomplete.glyphs[0].layers[2].paths.append(light.paths[0])
check(!incomplete.compatibilityIssues(of: incomplete.glyphs[0].drawnLayersForComparison).isEmpty,
      "incompatible drawings still reported beside a blank layer")
let rejected = incomplete.glyphs[0]
do {
    _ = try incomplete.reinterpolatedLayer(of: rejected, layerID: "Medium", metricsOnly: false)
    check(false, "incompatible shapes rejected")
} catch { check(true, "incompatible outlines reject a full rebuild") }

session.replace(font: incomplete)
layout()
check(row("Medium").pendingDrawing && !row("Light").pendingDrawing, "only the unfinished weight gets a discreet indicator")
let point = row("Bold").convert(CGPoint(x: 38, y: 11), to: row("Bold").superview)
check(row("Bold").hitTest(point) === row("Bold"), "the name receives layer clicks and its context menu")
var project = FontDocument.newProject(familyName: "Família", sets: [])
let regular = project.masters[0].id
project.glyphs = [Glyph(name: "A", unicode: 65, layers: [drawing(regular, 125, 210, 700)])]
session.replace(font: project)
controller.openGlyphInEditor(0)
layout()
let plus = descendants(HoverIconButton.self, of: controller.inspector).first { $0.toolTip == "Nova mestra…" }!
let timer = Timer(timeInterval: 0.25, repeats: true) { timer in
    guard let panel = NSApp.modalWindow, let content = panel.contentView else { return }
    let fields = descendants(NSTextField.self, of: content).filter { $0.isEditable }
    check(fields.map(\.stringValue).contains("Bold") && fields.map(\.stringValue).contains("700"),
          "plus suggests Bold 700 from a new Regular project")
    timer.invalidate()
    NSApp.stopModal(withCode: .alertFirstButtonReturn)
}
RunLoop.current.add(timer, forMode: .modalPanel)
plus.performClick(nil)
layout()
check(project.masters.count + 1 == session.font.masters.count && session.font.masters.last?.name == "Bold",
      "confirmed form adds a named weight")
check(session.font.masters.map(\.axesValues) == [[400], [700]], "new project keeps valid axis positions")
session.undo()
check(session.font == project, "one undo returns to the original project")
