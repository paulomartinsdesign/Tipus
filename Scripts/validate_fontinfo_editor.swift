import AppKit
@testable import Tipus
import TipusCore

let _ = NSApplication.shared
NSApp.appearance = NSAppearance(named: .aqua)
let folder = ProcessInfo.processInfo.environment["TIPUS_INFO_SAMPLES"].map { URL(fileURLWithPath: $0) }
func check(_ passed: Bool, _ message: String) {
    guard passed else { print("FAILED", message); exit(1) }
    print("pass", message)
}

func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }

func snapshot(_ view: NSView, _ name: String) {
    guard let folder, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
    view.cacheDisplay(in: view.bounds, to: bitmap)
    try! bitmap.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name + ".png"))
}

var font = SampleFont.make()
font.familyName = "Estudo de curvas"
font.extra["DisplayStrings"] = .array([.string("O")])
var other = font.masters[0]
other.name = "Bold"
other.id = "BOLD"
other.axesValues = [700]
font.masters.append(other)
var layer = Layer(layerId: font.masters[0].id, width: 600)
layer.paths = [.ellipse(x0: 60, y0: -15, x1: 540, y1: 730), .ellipse(x0: 142, y0: 52, x1: 458, y1: 663).reversed()]
var bold = layer
bold.layerId = other.id
font.glyphs = [Glyph(name: "O", unicode: 79, layers: [layer, bold])]
let session = FontSession(font: font)
let canvas = EditorView(session: session)
canvas.frame = CGRect(x: 0, y: 0, width: 800, height: 1100)
canvas.scale = 1
canvas.origin = CGPoint(x: 100, y: 250)

func pixels(_ name: String, dark: Bool = false) -> [UInt8] {
    let bitmap = CGContext(data: nil, width: 800, height: 1100, bitsPerComponent: 8, bytesPerRow: 3200,
                           space: CGColorSpace(name: CGColorSpace.sRGB)!,
                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)!
    canvas.appearance = appearance
    appearance.performAsCurrentDrawingAppearance {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: false)
        canvas.draw(canvas.bounds)
        NSGraphicsContext.restoreGraphicsState()
    }
    if let folder {
        let rep = NSBitmapImageRep(cgImage: bitmap.makeImage()!)
        try! rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name + ".png"))
    }
    return Array(UnsafeBufferPointer(start: bitmap.data!.assumingMemoryBound(to: UInt8.self), count: 3200 * 1100))
}

func makePanel() -> FontInfoSheet {
    let p = FontInfoSheet(font: session.font, activeMaster: session.currentMasterID)
    p.onPreview = { draft, id in
        canvas.metricPreviewMaster = id
        canvas.metricPreview = draft
    }
    p.onApply = { edited in
        if session.font != edited { session.mutate { $0 = edited } }
    }
    return p
}

func page(_ p: FontInfoSheet, _ id: Int, _ name: String) -> [NSView] {
    p.selectTab(id)
    let view = p.window!.contentView!
    view.layoutSubtreeIfNeeded()
    snapshot(view.superview ?? view, name)
    let views = descendants(view)
    check(views.contains { ($0 as? NSSegmentedControl)?.segmentCount == 6 }, "visible sections on \(name)")
    return views
}

func setField(_ view: NSView, _ id: String, _ value: String) {
    guard let field = descendants(view).first(where: { $0.identifier?.rawValue == id }) as? NSTextField else {
        return check(false, "missing field \(id)")
    }
    field.stringValue = value
    field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
}

let original = pixels("initial")
let night = pixels("initial-dark", dark: true)
let cancelled = makePanel()
_ = page(cancelled, 2, "before")
setField(cancelled.masters, "over.0", "20")
check(canvas.metricPreview?.alignmentZone(ofMaster: 0, metric: "ascender") == 20, "preview while typing")
cancelled.cancel()
check(canvas.metricPreview == nil && session.font == font, "cancel discards the draft")

let panel = makePanel()
for (tab, name) in [(0, "Fonte"), (1, "Eixos"), (5, "Parametros"), (3, "Estilos"), (6, "Recursos"),
                    (4, "Paletas"), (7, "Outros"), (8, "Notas")] {
    let views = page(panel, tab, name)
    if tab == 1 {
        let box = panel.axesTable.enclosingScrollView!
        check(box.frame.height > 250 && box.frame.width > 600 && panel.axesTable.numberOfRows == 1,
              "axis table fills the available area and stays clear of the buttons")
    }
    if tab == 6 {
        let code = views.compactMap { $0 as? NSTextView }.first { !$0.isFieldEditor }
        check((code?.enclosingScrollView?.frame.width ?? 0) > 510, "feature code uses the full detail column")
    }
    if tab == 8 {
        let notes = views.compactMap { $0 as? NSTextView }.first { $0.identifier?.rawValue == "font.notes" }
        check(notes != nil, "notes editor")
        notes?.string = "Revisar as curvas\nComparar com a mestra Bold."
    }
    if tab == 3 {
        setField(panel.styles, "weightClass", "410")
        setField(panel.styles, "linkStyle", "Book")
    }
}
_ = page(panel, 2, "Mestra")
check(panel.masters.selectedRow == 0, "select current master")
setField(panel.masters, "over.0", "20")
setField(panel.masters, "over.1", "30")
setField(panel.masters, "over.3", "-15")
setField(panel.masters, "over.2", "nan")
check(panel.font.alignmentZone(ofMaster: 0, metric: "x-height") == 0, "invalid overshoot stays out of the model")
setField(panel.masters, "over.2", "0")
check(session.font == font, "no undo step while typing")
snapshot(panel.window!.contentView!.superview!, "Dados")
for (dark, before) in [(false, original), (true, night)] {
    let after = pixels(dark ? "Bandas-escuro" : "Bandas", dark: dark)
    func changed(_ x: Int, _ y: Int) -> Bool {
        let offset = 3200 * (1099 - y - 250) + 4 * x
        return (0..<3).contains { abs(Int(after[offset + $0]) - Int(before[offset + $0])) > 4 }
    }
    for (lo, hi) in [(800,820), (700,730), (-15,0)] {
        let mid = (lo + hi) / 2
        check(changed(126, mid) && changed(680, mid), "band \(lo)…\(hi) has ink at both sides, dark=\(dark)")
        check(!changed(90, mid) && !changed(710, mid), "no overshoot beyond glyph width, dark=\(dark)")
        check(!changed(126, lo - 2) && !changed(126, hi + 2), "band stops at correct signed height, dark=\(dark)")
    }
}
panel.masters.reload(at: 1)
check(canvas.metricPreviewMaster == other.id && pixels("other") == original && session.currentMasterID == font.masters[0].id,
      "selecting another master previews its bands without changing the edited layer")
panel.masters.reload(at: 0)
check(canvas.metricPreviewMaster == session.currentMasterID && pixels("first") != original, "switching back restores the edited bands")
canvas.showMetrics = false
let noLines = pixels("off")
canvas.metricPreview = nil
check(pixels("off-base") == noLines, "turning off metrics hides all bands")
canvas.showMetrics = true
panel.preview()
let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                             context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)!
canvas.keyDown(with: event)
let space = pixels("space")
canvas.metricPreview = nil
check(pixels("space-base") == space, "Space preview omits alignment zones")
canvas.keyUp(with: event)
panel.apply()
check(session.font.alignmentZone(ofMaster: 0, metric: "cap height") == 30 &&
      session.font.alignmentZone(ofMaster: 1, metric: "cap height") == 0, "overshoots are per master")
check(session.font.instances.first?.extra["weightClass"]?.text == "410" &&
      session.font.instances.first?.extra["linkStyle"]?.text == "Book", "style fields persist across tabs")
check(session.font.extra["note"]?.text?.contains("Bold") == true, "source notes survive across tabs")
let data = Data(GlyphsFile.serialize(session.font).utf8)
if let folder { try! data.write(to: folder.appendingPathComponent("Overshoot.glyphs")) }
let read = try! GlyphsFile.parse(data: data)
check(read.alignmentZones(of: read.masters[0]).map { [$0.position,$0.size] } == [[800,20],[700,30],[0,-15]],
      "reopened metric positions and overshoots")
session.undo()
check(session.font == font, "one undo restores the source")
session.redo()
session.selectMaster(id: other.id)
let second = makePanel()
_ = page(second, 2, "Bold")
check(second.masters.selectedRow == 1, "opening the panel follows master selection")
setField(second.masters, "position.1", "720")
setField(second.masters, "over.1", "12,5")
check(second.font.masters[1].capHeight == 720 && second.font.alignmentZone(ofMaster: 1, metric: "cap height") == 12.5,
      "independent second master with decimal comma")
second.masters.appendMaster(from: second.font, row: 1)
check(second.font.masters.count == 3 && second.font.glyphs[0].layers.count == 3 &&
      second.font.masters[2].axesValues == [800] && second.font.alignmentZone(ofMaster: 2, metric: "cap height") == 12.5,
      "duplicate a master with its drawing, zones and independent coordinates")
second.cancel()
check(session.font.masters.count == 2 && canvas.metricPreview == nil, "cancel duplication restores previous master list")

// Exercise the native menu, the text field editor and the close button on a
// disposable document. Posting directly to the menu keeps input local.
let owner = MainWindowController(session: session)
let app = AppDelegate()
NSApp.delegate = app
let prefsID = "Tipus.FontInfoTests." + UUID().uuidString
let prefs = UserDefaults(suiteName: prefsID)!
app.buildMenu(for: owner, preferences: prefs)
let window = owner.window!
window.contentView?.layoutSubtreeIfNeeded()
owner.openGlyphInEditor(0)
let menu = NSApp.mainMenu!
let file = menu.items.compactMap(\.submenu).first { $0.title == "Arquivo" }
check(file?.items.contains { $0.title == "Dados da fonte…" && $0.keyEquivalent == "i" } == true, "Arquivo contains Cmd I")
let shortcut = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                                windowNumber: window.windowNumber, context: nil, characters: "i",
                                charactersIgnoringModifiers: "i", isARepeat: false, keyCode: 34)!
check(menu.performKeyEquivalent(with: shortcut) && owner.fontInfoSheet != nil, "Cmd I opens the panel")
let active = owner.fontInfoSheet!
active.selectTab(2)
let activeWindow = active.window!
let overshoot = descendants(active.masters).compactMap { $0 as? NSTextField }.first { $0.identifier?.rawValue == "over.1" }!
check(activeWindow.makeFirstResponder(overshoot), "focus the editable overshoot")
guard let fieldEditor = overshoot.currentEditor() as? NSTextView else { fatalError("missing AppKit field editor") }
fieldEditor.selectAll(nil)
fieldEditor.insertText("21", replacementRange: fieldEditor.selectedRange())
check(owner.editor.metricPreview?.alignmentZone(ofMaster: 1, metric: "cap height") == 21,
      "native field editor sends preview before Tab")
check(session.font.alignmentZone(ofMaster: 1, metric: "cap height") == 0, "draft is not committed during preview")
activeWindow.performClose(nil)
check(owner.fontInfoSheet == nil && owner.editor.metricPreview == nil, "closing clears the panel and preview")
check(session.font.alignmentZone(ofMaster: 1, metric: "cap height") == 21, "red close button commits the field being edited")
session.undo()
check(session.font.alignmentZone(ofMaster: 1, metric: "cap height") == 0, "undo after closing the panel")
owner.infoButton.performClick(nil)
check(owner.fontInfoSheet != nil, "toolbar info button opens the same window")
owner.fontInfoSheet?.cancel()
prefs.removePersistentDomain(forName: prefsID)
window.orderOut(nil)

// Drag one isolated node near the free end of each signed alignment zone.
session.selectMaster(id: font.masters[0].id)
session.mutateCurrentLayer { layer in
    layer.paths = [OutlinePath(closed: false, nodes: [Node(x: 90, y: 200, type: .line),
        Node(x: 300, y: 400, type: .line), Node(x: 510, y: 200, type: .line)])]
}
owner.editor.tool = .select
owner.editor.scale = 1
owner.editor.origin = CGPoint(x: 10, y: 30)
for (cursor, expected) in [(818.0, 820.0), (728, 730), (-13, -15), (710, 710)] {
    owner.dragInEditor(from: CGPoint(x: 300, y: 400), to: CGPoint(x: 300, y: cursor))
    let y = session.currentLayer!.paths[0].nodes[1].y
    check(y == expected, "signed overshoot snap at \(cursor) yields \(expected), found \(y)")
    session.undo()
}
let features = makePanel()
let controls = page(features, 6, "Features")
let addItem = controls.compactMap { $0 as? NSPopUpButton }.first { $0.itemTitles.contains("Classe") }!
addItem.selectItem(at: 2)
_ = addItem.sendAction(addItem.action, to: addItem.target)
let code = controls.compactMap { $0 as? NSTextView }.first { !$0.isFieldEditor }!
code.string = "O"
code.didChangeText()
features.selectTab(0)
features.apply()
check(session.font.classes.last?.code == "O", "embedded OpenType class survives tab change and commit")
session.undo()
check(session.font.classes.isEmpty, "undo embedded feature edit")
