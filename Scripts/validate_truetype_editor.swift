import AppKit
@testable import Tipus
import TipusCore

let _ = NSApplication.shared
func verify(_ condition: Bool, _ message: String) {
    guard condition else { print("FAILED", message); exit(1) }
    print("pass", message)
}
let sample = """
{ .formatVersion = 3; familyName = "TT Proof"; unitsPerEm = 1000;
fontMaster = ({id = m; name = Regular;});
glyphs = ({glyphname = A; unicode = 65; layers = ({layerId = m; width = 600;
shapes = ({closed = 1; nodes = ((50,0,l),(50,700,l),(250,350,l),(450,700,l),(450,0,l),(200,100,l));});
hints = ({type = Stem; origin = (0,0); target = (0,4);});
});}); }
"""
let font = try GlyphsFile.parse(data: Data(sample.utf8))
let session = FontSession(font: font)
let controller = MainWindowController(session: session)
controller.openGlyphInEditor(0)
let editor = controller.editor!
editor.tool = .select
editor.showHints = false
let menu = TrueTypeHintCommand.menuItem().submenu!
func select(_ nodes: [Int]) {
    session.selection = Set(nodes.map { NodeRef(path: 0, node: $0) })
}
func run(_ label: String, _ nodes: [Int], enabled: Bool = true) {
    select(nodes)
    let item = menu.item(withTitle: label)!
    verify(controller.validateMenuItem(item) == enabled, "\(label) availability with \(nodes)")
    if enabled { controller.trueTypeHintAction(item) }
}
run("Shift · Y", [1, 3], enabled: false)
run("Snap · Y", [0])
verify(editor.showHints && session.currentLayer!.trueTypeHints.count == 1, "Snap enables canvas overlay")
run("Snap · Y", [0], enabled: false)
run("Stem · Y", [1, 0])
run("Shift · Y", [1, 3])
run("Interpolate · Y", [2, 1, 0])
run("Snap · X", [4])
let before = session.currentLayer!
verify(before.trueTypeHints.map { $0.hint.kind } == [.snap, .stem, .shift, .interpolate, .snap],
       "four instruction kinds and independent X and Y axes")
select([5])
let context = TrueTypeHintCommand.menuItem(layer: before, selection: session.selection).submenu!
let move = context.items.first { $0.title.hasPrefix("Mover Interpolate") }!
verify(controller.validateMenuItem(move), "context menu can change target")
controller.trueTypeHintAction(move)
let moved = session.currentLayer!
verify(moved.trueTypeHints[3].hint.target?.node == 5, "retarget interpolation")
session.undo()
verify(session.currentLayer == before, "undo retarget")
session.redo()
verify(session.currentLayer == moved, "redo retarget")
select([1])
let rounding = menu.item(withTitle: "Arredondamento · Y")!.submenu!
let up = rounding.item(withTitle: "Para cima")!
let off = rounding.item(withTitle: "Sem arredondamento")!
verify(!controller.validateMenuItem(off) && off.state == .on && controller.validateMenuItem(up),
       "rounding menu identifies the active mode")
controller.trueTypeHintAction(up)
verify(session.currentLayer!.trueTypeRounding(at: 2) == .up
       && session.currentLayer!.trueTypeRounding(at: 3) == .off, "rounding affects the stem destination only")
select([1, 3])
verify(controller.validateMenuItem(up) && up.state == .mixed, "multiple selection reports mixed modes")
session.undo()
verify(session.currentLayer == moved, "undo rounding restores original instruction fields")
let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: dir) }
for ext in ["glyphs", "glyphspackage"] {
    let file = dir.appendingPathComponent("Instructions." + ext)
    try FontFile.write(session.font, to: file)
    let saved = try FontFile.read(url: file).glyphs[0].layers[0]
    verify(saved.extra["hints"] == moved.extra["hints"], "exact instruction records after reopening \(ext)")
}
if CommandLine.arguments.count > 1 {
    try FontFile.write(session.font, to: URL(fileURLWithPath: CommandLine.arguments[1]))
}
let image = NSImage(size: NSSize(width: 760, height: 800))
editor.origin = CGPoint(x: 40, y: 40)
editor.scale = 0.85
image.lockFocus()
NSColor.white.setFill()
NSRect(origin: .zero, size: image.size).fill()
editor.drawTrueTypeHints(moved)
image.unlockFocus()
let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
let changed = (0..<bitmap.pixelsWide).contains { x in
    (0..<bitmap.pixelsHigh).contains { y in
        let pixel = bitmap.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
        return abs(pixel.redComponent - pixel.blueComponent) > 0.18
    }
}
verify(changed, "TrueType overlay draws colored links")
run("Remover da seleção", [5])
verify(session.currentLayer!.trueTypeHints.count == 4 && session.currentLayer!.postScriptHints.count == 1,
       "removal affects only the selected TrueType instruction")
run("Remover da seleção", [], enabled: false)
