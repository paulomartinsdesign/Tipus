import AppKit
import TipusCore
@testable import Tipus

let _ = NSApplication.shared
func check(_ ok: Bool, _ label: String) {
    guard ok else { print("FAILED", label); exit(1) }
    print("pass", label)
}

var font = SampleFont.make()
let a = font.glyphIndex(named: "A")!
font.masters.append(FontMaster(id: "second", name: "Heavy"))
for i in font.glyphs.indices {
    var second = font.glyphs[i].layers[0]
    second.layerId = "second"
    font.glyphs[i].layers.append(second)
}
let app = AppDelegate()
NSApp.delegate = app
let prefsID = "MenuTests." + UUID().uuidString
let prefs = UserDefaults(suiteName: prefsID)!
let session = FontSession(font: font)
let controller = MainWindowController(session: session)
app.buildMenu(for: controller, preferences: prefs)
let menu = NSApp.mainMenu!
let editor = controller.editor!
let window = controller.window!
window.contentView?.layoutSubtreeIfNeeded()
window.makeKeyAndOrderFront(nil)
window.makeFirstResponder(controller.overview)
let all = KeyboardShortcuts.items(in: menu)
func item(_ title: String) -> NSMenuItem {
    guard let item = all.first(where: { !$0.isHidden && $0.title == title }) else {
        fatalError("missing command \(title)")
    }
    return item
}

func perform(_ title: String) {
    let entry = item(title)
    check(NSApp.sendAction(entry.action!, to: entry.target, from: entry), "responder for \(title)")
}

let top = menu.items.compactMap { $0.submenu?.title }
check(Array(top.dropFirst()) == ["Arquivo", "Editar", "Glifo", "Vetores", "Filtro", "Visualizar", "Script", "Janela", "Ajuda"],
      "main menu order \(top)")
check(NSApp.windowsMenu?.title == "Janela" && NSApp.helpMenu?.title == "Ajuda", "native window and help roles")
for (title, section) in [("Adicionar glifos…", "Glifo"), ("Criar compósito", "Glifo"), ("Mostrar métricas", "Visualizar"),
                         ("Limpar contornos", "Vetores"), ("Adicionar hint vertical", "Outro"),
                         ("Painel de macros", "Janela"), ("Atalhos de teclado…", ProductIdentity.name),
                         ("Caneta", "Ferramentas"), ("Features…", "Fonte"), ("Expandir vetores…", "Filtro"),
                         ("Importar", "Arquivo"), ("Validar fonte…", "Editar"), ("Copiar diagnósticos", "Ajuda")] {
    let sub = menu.items.first { $0.submenu?.title == section }?.submenu
    check(sub?.item(withTitle: title) != nil || item(title).menu?.title == section, "location of \(title)")
}
let windows = NSApp.windowsMenu!
let automatic = windows.items.filter { $0.action == #selector(NSApplication.miniaturizeAll(_:)) }
check(automatic.count <= 1, "one native Minimize All command")
if #available(macOS 15, *) {
    check(!windows.items.contains { $0.action == #selector(MainWindowController.centerWindow(_:)) },
          "system owns centering on tiling-capable macOS")
}
let plist = try Data(contentsOf: URL(fileURLWithPath: "Support/Info.plist"))
let info = try PropertyListSerialization.propertyList(from: plist, format: nil) as! [String: Any]
check((info["CFBundleLocalizations"] as? [String])?.contains("pt-BR") == true &&
      info["CFBundleDevelopmentRegion"] as? String == "pt-BR", "bundle requests Portuguese system menu items")
let name = ProductIdentity.name
check(info["CFBundleDisplayName"] as? String == name && info["CFBundleName"] as? String == name,
      "Finder and application share a display name")
check(top.first == name && ["Sobre", "Ocultar", "Encerrar"].allSatisfy { command in
    menu.items.first?.submenu?.item(withTitle: "\(command) \(name)") != nil
} && NSApp.helpMenu?.item(withTitle: "Ajuda do \(name)") != nil, "product name in app and help menus")
check(window.title.hasSuffix(" — \(name)") && MainWindowController.diagnostics.hasPrefix(name + " "),
      "document title and diagnostics use the display name")
let files = menu.items.first { $0.submenu?.title == "Arquivo" }!.submenu!
let recents = files.item(withTitle: "Abrir recentes")!.submenu!
check(recents.delegate === app && recents.items.isEmpty, "dynamic recents excluded from static commands")
check(item("Novo").image != nil && item("Imprimir…").image != nil, "native symbols")
check(KeyboardShortcuts.label(item("Criar compósito")) == "⌃⌘C" && KeyboardShortcuts.label(item("Definir âncoras")) == "⌘U",
      "glyph shortcuts")
for classic in [true, false] {
    app.shortcutBindings.useProfile(classic: classic)
    check(KeyboardShortcuts.label(item("Kerning")) == (classic ? "⌥⇧⌘K" : "⌥⌘K"), "kerning shortcut profile")
    check(KeyboardShortcuts.label(item(classic ? "Retângulo" : "Executar último script")) == "⌥⌘R", "repeat script key profile")
    check(KeyboardShortcuts.label(item(classic ? "Caneta" : "Paleta")) == "⌥⌘P", "palette key profile")
}
let oldKey = ShortcutKey("y", [.command, .shift])
let pen = app.shortcutBindings.actions.first { $0.command == .pen }!
prefs.set(try JSONEncoder().encode([pen.id: oldKey]), forKey: "ShortcutOverridesModern.v1")
app.shortcutBindings.useProfile(classic: false)
check(app.shortcutBindings.current(pen) == oldKey && item("Abrir pasta de scripts").keyEquivalent.isEmpty,
      "previous user shortcut wins over newly introduced default")
app.shortcutBindings.reset()
check(KeyboardShortcuts.label(item("Abrir pasta de scripts")) == "⇧⌘Y", "reset restores script key")
check(!controller.validateMenuItem(item("Executar último script")), "repeat script disabled at startup")
check(!controller.validateMenuItem(item("Reverter…")), "unmodified font cannot revert")
check(!controller.validateMenuItem(item("Mostrar âncoras")), "edit controls disabled in overview")
controller.overview.pick(a, flags: [])
let visible = Set(controller.overview.glyphIndicesInDisplayOrder)
perform("Inverter seleção")
check(Set(controller.overview.selectedGlyphs) == visible.subtracting([a]), "invert visible glyphs only")
controller.overview.pick(a, flags: [])
let clip = NSPasteboard.withUniqueName()
controller.cutGridGlyphs(to: clip)
check(session.font.glyph(named: "A") == nil && clip.string(forType: .string) == "A", "cut copies before removal")
controller.pasteGridGlyphs(from: clip)
clip.releaseGlobally()
check(session.font.glyph(named: "A")?.layers == font.glyphs[a].layers, "paste restores drawings of cut glyph")
session.undo()
session.undo()
check(session.font == font, "grid changes undo")
controller.openGlyphInEditor(a)
window.makeFirstResponder(editor)
editor.layoutSubtreeIfNeeded()
let stemKey = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .control, timestamp: 0,
                              windowNumber: window.windowNumber, context: nil, characters: "s",
                              charactersIgnoringModifiers: "s", isARepeat: false, keyCode: 1)!
let originalStems = editor.showStemThickness
check(menu.performKeyEquivalent(with: stemKey) && editor.showStemThickness != originalStems,
      "Control-S toggles pointer thickness")
check(menu.performKeyEquivalent(with: stemKey) && editor.showStemThickness == originalStems,
      "Control-S restores pointer thickness")
for option in DisplayOption.allCases {
    let entry = all.first { $0.action == #selector(MainWindowController.toggleDisplayOption(_:)) && $0.tag == option.rawValue }!
    let value = editor[keyPath: option.property]
    perform(entry.title)
    let enabled = controller.validateMenuItem(entry)
    check(enabled && editor[keyPath: option.property] != value && entry.state == (value ? .off : .on), "state of \(entry.title)")
    perform(entry.title)
}
check(session.font == font && !session.canUndo, "view settings do not edit the document")
editor.zoom(by: 2)
perform("Zoom para tamanho real")
check(abs(editor.zoomPercent - 100) < 0.001, "actual size uses the editor scale")
let node = NodeRef(path: 0, node: 0)
session.selection = [node]
session.selectMaster(id: "second")
check(session.selection == [node], "selection follows compatible layer")
perform("Manter as seleções sincronizadas nas camadas")
session.selectLayer(id: font.masters[0].id)
check(session.selection.isEmpty, "sync off clears selection")
perform("Manter as seleções sincronizadas nas camadas")
session.selection = [node]
session.font.glyphs[a].layers[1].paths.removeAll()
session.selectMaster(id: "second")
check(session.selection.isEmpty, "incompatible paths discard selection")
session.replace(font: font)
session.selectGlyph(index: a)
session.mutateCurrentLayer { $0.paths[0].nodes[0].x = 20.7; $0.paths[0].nodes[1].x = 53.2 }
let fractional = session.font
session.selection = [node]
perform("Arredondar coordenadas")
check(session.currentLayer!.paths[0].nodes[0].x == 21 && session.currentLayer!.paths[0].nodes[1].x == 53.2, "round only selected")
session.undo()
check(session.font == fractional && controller.validateMenuItem(item("Reverter…")), "rounding is undoable")
session.revertChanges()
check(session.font == font && !session.hasUnsavedChanges, "revert saved snapshot")
session.undo()
check(session.font == fractional, "revert itself is undoable")
session.selection = []
session.mutateCurrentLayer { $0.anchors = [Anchor(name: "top", x: 13, y: 47), Anchor(name: "custom", x: 1, y: 3)] }
perform("Definir âncoras")
check(session.currentLayer!.anchors.map(\.name) == ["top", "custom", "bottom"] && session.currentLayer!.anchors[0].x == 13,
      "add only missing anchors")
perform("Resetar âncoras")
check(session.currentLayer!.anchors[0].x != 13 && session.currentLayer!.anchors[1].name == "custom", "preserve non-standard anchors")
session.undo()
session.undo()
session.undo()
check(session.font == fractional, "anchor operations each undo once")
var layer = session.currentLayer!
var back = layer
back.paths[0].nodes[0].x += 20
layer.setBackground(from: back)
let blendedX = MainWindowController.blend(layer, amount: 0.5)?.paths[0].nodes[0].x ?? .nan
check(abs(blendedX - layer.paths[0].nodes[0].x - 10) < 0.00001,
      "interpolate matching outlines")
back.paths[0].nodes.removeLast()
layer.setBackground(from: back)
check(MainWindowController.blend(layer, amount: 0.5) == nil, "reject incompatible background")
func line(_ x: Double, _ y: Double) -> Node { Node(x: x, y: y, type: .line) }
let one = OutlinePath(nodes: [line(0,0), line(80,0)])
let two = OutlinePath(nodes: [line(100,20), line(100,100)])
session.mutateCurrentLayer { $0.paths = [one, two] }
session.selection = [NodeRef(path: 0, node: 1), NodeRef(path: 1, node: 0)]
check(controller.validateMenuItem(item("Reconectar nós")), "two open ends enable reconnect")
perform("Reconectar nós")
check(session.currentLayer!.paths.count == 1 && session.currentLayer!.paths[0].nodes.count == 4, "connect without dropping distinct endpoints")
session.selection = [NodeRef(path: 0, node: 1), NodeRef(path: 0, node: 2)]
check(controller.validateMenuItem(item("Afiar canto")), "select the two sides of a chamfer")
perform("Afiar canto")
check(session.currentLayer!.paths[0].nodes == [line(0,0),line(100,0),line(100,100)], "intersect adjacent lines")
session.undo()
session.undo()
check(session.currentLayer!.paths == [one, two], "reconnect and sharpen undo independently")
session.undo()
let q = OutlinePath(closed: true, nodes: [Node(x: 0, y: 0, type: .qcurve), Node(x: 120, y: 0, type: .line),
                                        Node(x: 120, y: 90, type: .offcurve), Node(x: 0, y: 90, type: .offcurve)])
let c = MenuCurveConversion.convert(q, toCubic: true)!
check(c.nodes.count == 7 && c.nodes[0].type == .curve && c.nodes[4].x == 60 && c.nodes[4].y == 90,
      "closing quadratic with implied on-curve promoted to two cubic segments")
let result = MenuCurveConversion.convert(c, toCubic: false)!
check(result.closed && result.nodes.filter { $0.type == .qcurve }.count == 2, "quadratic approximation preserves closure")
let open = OutlinePath(nodes: [Node(x: 0, y: 0, type: .line), Node(x: 50, y: 150, type: .offcurve), Node(x: 100, y: 0, type: .qcurve)])
check(MenuCurveConversion.convert(open, toCubic: true)?.nodes[1].y == 100, "exact degree elevation for open quadratic")
var protected = open
protected.nodes[1].extra = .string("meta")
check(MenuCurveConversion.convert(protected, toCubic: true) == nil, "preserve handle metadata by refusing unsafe conversion")
session.mutateCurrentLayer { $0.paths = [q] }
perform("Converter para cúbico")
check(session.currentLayer?.paths == [c], "cubic command edits active layer")
perform("Converter para quadrático")
check(session.currentLayer?.paths == [result], "quadratic command edits active layer")
session.undo()
session.undo()
check(session.currentLayer?.paths == [q], "curve conversion undo")
var test = Layer(layerId: "test")
test.paths = [open]
test.components = [Component(ref: "A")]
MainWindowController.orderShapes(&test, by: 1)
check(test.validShapeOrder == "CP", "order components before paths")
MainWindowController.extrude(&test, dx: 20, dy: 35)
check(test.paths.count == 2 && test.paths[1].closed && test.paths[1].nodes.count == 6 && test.validShapeOrder == "CPP",
      "extrude curved face keeps component order")
let fromQ = GlyphPathBuilder.path(for: q)!.boundingBoxOfPath
let fromC = GlyphPathBuilder.path(for: c)!.boundingBoxOfPath
check(abs(fromQ.height - fromC.height) < 0.001 && abs(fromQ.height - 90) < 0.001, "implied point rendered at the closing seam")
var lines = Layer(layerId: "test")
lines.paths = [open]
MainWindowController.makeLines(&lines, length: 10)
check(lines.paths.count == 1 && lines.paths[0].nodes.count > 5 && lines.paths[0].nodes.allSatisfy { $0.type == .line },
      "linearize curved outlines")
lines.paths = [open, q]
MainWindowController.roundedStrokes(&lines, width: 16)
check(lines.paths.count == 2 && lines.paths[0].closed && lines.paths[1] == q, "rounded strokes affect only open paths")
check(GlyphSample.bitmap(Layer(layerId: "empty"), font: font, masterID: "test", pixels: 64, ink: .black) == nil,
      "skip empty preview")
let picture = GlyphSample.bitmap(session.currentLayer!, font: session.font, masterID: session.currentMasterID,
                                 pixels: 1024, ink: .black)!
check(max(picture.width, picture.height) == 1024 && NSBitmapImageRep(cgImage: picture).representation(using: .png, properties: [:]) != nil,
      "rasterize a bounded transparent PNG")
let repeatItem = item("Re-executar último filtro")
check(!controller.validateMenuItem(repeatItem), "repeat disabled before filter")
controller.lastFilterTitle = "Extrudar"
controller.applyFilter(allGlyphs: false) { layer, _ in MainWindowController.extrude(&layer, dx: 10, dy: -10) }
let once = session.font
check(controller.validateMenuItem(repeatItem) && repeatItem.title == "Re-executar: Extrudar", "repeat names accepted filter")
perform("Re-executar: Extrudar")
check(session.font != once, "repeat applies filter to active layer")
session.undo()
check(session.font == once, "repeated filter is undoable")
var invalid = font
invalid.glyphs[0].layers[0].components.append(Component(ref: "missing.test"))
check(MainWindowController.fontIssues(invalid).contains { $0.contains("missing.test") }, "validation detects missing references")
check(MainWindowController.compare(font, invalid).contains { $0.contains("Desenho diferente") && $0.contains("(1)") },
      "comparison detects artwork differences")
session.replace(font: font)
session.selectGlyph(index: a)
session.font.glyphs[a].layers[0].extra["annotations"] = .array([.dict(["text": .string("A"),
    "pos": .array([.number("120"), .number("300")])])])
session.font.glyphs[a].leftKerningGroup = "sample"
session.font.glyphs[a+1].leftKerningGroup = "sample"
session.selection = [node, NodeRef(path: 0, node: 1)]
editor.fitToView()
func rendered() -> Data {
    let rep = editor.bitmapImageRepForCachingDisplay(in: editor.bounds)!
    editor.cacheDisplay(in: editor.bounds, to: rep)
    return rep.representation(using: .png, properties: [:])!
}
for option in [DisplayOption.annotations, .nodes, .bounds, .distance, .measurement, .metricNames,
               .pixelPreview, .centerStems, .groupMembers, .allMasters, .previewFill] {
    let before = rendered()
    editor[keyPath: option.property].toggle()
    check(before != rendered(), "canvas output responds to \(option)")
    editor[keyPath: option.property].toggle()
}
perform("Painel de visualização")
check(controller.glyphPreview?.isVisible == true && (controller.glyphPreview?.contentView as? NSImageView)?.image != nil,
      "live glyph panel shows the artwork")
session.selectGlyph(index: a+1)
check(controller.glyphPreview?.title == session.currentGlyph?.name, "floating preview follows selection")
perform("Painel de visualização")
check(controller.glyphPreview?.isVisible == false, "toggle closes the floating preview")
let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: folder) }
let file = folder.appendingPathComponent("check.glyphs")
let bitmap = folder.appendingPathComponent("image.png")
session.replace(font: font)
session.selectGlyph(index: a)
controller.fileURL = file
editor.imageDocumentURL = file
controller.linkImage(bitmap)
check(GlyphsReferenceImage(layer: session.currentLayer!)?.path == "image.png", "relative image link")
session.undo()
check(session.font == font, "undo image insertion")
session.mutateCurrentLayer { $0.width += 37 }
perform("Salvar Tudo")
let read = try FontFile.read(url: file)
check(read.glyphs[a].layers.first?.width == session.currentLayer?.width && !session.hasUnsavedChanges, "saved document round trip")
app.menuNeedsUpdate(recents)
check(recents.items.first?.representedObject as? URL == file, "current recent files on demand")
check(!MainWindowController.diagnostics.contains(folder.path) && !MainWindowController.diagnostics.contains(NSHomeDirectory()),
      "diagnostics contain no home directory or document path")
window.orderOut(nil)
prefs.removePersistentDomain(forName: prefsID)
