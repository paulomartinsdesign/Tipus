import AppKit
import TipusCore
@testable import Tipus

let _ = NSApplication.shared
func check(_ ok: Bool, _ label: String) {
    guard ok else { print("FAILED", label); exit(1) }
    print("pass", label)
}

var original = SampleFont.make()
original.masters.append(FontMaster(id: "second", name: "Heavy"))
for i in original.glyphs.indices {
    var second = original.glyphs[i].layers[0]
    second.layerId = "second"
    original.glyphs[i].layers.append(second)
}
let session = FontSession(font: original)
let controller = MainWindowController(session: session)
let app = AppDelegate()
NSApp.delegate = app
let preferencesID = "Tipus.ShortcutTests." + UUID().uuidString
let prefs = UserDefaults(suiteName: preferencesID)!
app.buildMenu(for: controller, preferences: prefs)
let bindings = app.shortcutBindings!
let menu = NSApp.mainMenu!
let editor = controller.editor!
let overview = controller.overview!
let window = controller.window!
window.contentView?.layoutSubtreeIfNeeded()
let a = original.glyphIndex(named: "A")!, b = original.glyphIndex(named: "B")!
let d = original.glyphIndex(named: "D")!
func event(_ code: UInt16, _ text: String, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
    NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber,
                     context: nil, characters: flags.contains(.shift) ? text.uppercased() : text,
                     charactersIgnoringModifiers: flags.contains(.shift) ? text.uppercased() : text, isARepeat: false, keyCode: code)!
}
func key(_ code: UInt16, _ text: String = "", _ flags: NSEvent.ModifierFlags = []) {
    editor.keyDown(with: event(code, text, flags))
}
func command(_ chars: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = [.command]) {
    check(menu.performKeyEquivalent(with: event(code, chars, flags)), "menu handles \(chars) \(flags.rawValue)")
}
func item(_ selector: Selector) -> NSMenuItem {
    KeyboardShortcuts.items(in: menu).first { $0.action == selector }!
}
// Route actual menu bindings through a spy so testing a shortcut never
// saves, quits, opens a dialog or triggers a whole-font modification.
final class KeyReceiver: NSObject {
    var tag: Int?
    @objc func receive(_ sender: NSMenuItem) { tag = sender.tag }
}
func verifyLetters(_ bindings: [NSMenuItem]) {
    let temp = NSMenu()
    let target = KeyReceiver()
    let codes: [Character: UInt16] = Dictionary(uniqueKeysWithValues: zip("abcdefghijklmnopqrstuvwxyz",
        [0,11,8,2,14,3,5,4,34,38,40,37,46,45,31,35,12,15,1,17,32,9,13,7,16,6]))
    for (index, binding) in bindings.enumerated() {
        let test = NSMenuItem(title: binding.title, action: #selector(KeyReceiver.receive(_:)), keyEquivalent: binding.keyEquivalent)
        test.keyEquivalentModifierMask = binding.keyEquivalentModifierMask
        test.tag = index
        test.target = target
        temp.addItem(test)
    }
    var count = 0
    for (index, binding) in bindings.enumerated() {
        let key = binding.keyEquivalent.lowercased()
        guard let letter = key.first, let code = codes[letter] else { continue }
        target.tag = nil
        let ok = temp.performKeyEquivalent(with: event(code, key, binding.keyEquivalentModifierMask))
        if !ok || target.tag != index {
            check(false, "\(KeyboardShortcuts.label(binding)) expected \(binding.title), got \(target.tag.map { bindings[$0].title } ?? "none")")
        }
        count += 1
    }
    check(count > 40, "correct AppKit dispatch for \(count) menu letter combinations")
}
for classic in [true, false] {
    bindings.useProfile(classic: classic)
    let bindings = KeyboardShortcuts.items(in: menu).filter { !$0.keyEquivalent.isEmpty }
    verifyLetters(bindings)
    let collisions = Dictionary(grouping: bindings, by: KeyboardShortcuts.label).filter { $0.value.count > 1 }
    check(collisions.isEmpty, "no duplicate menu bindings classic=\(classic) \(collisions.keys)")
    check(KeyboardShortcuts.label(item(#selector(AppDelegate.nextMasterByNumber(_:)))) == (classic ? "⌥⌘1" : "⌘1"),
          "master keys follow the selected profile")
    check(KeyboardShortcuts.label(item(#selector(AppDelegate.reversePaths(_:)))) == (classic ? "⌥⇧⌘R" : "⌃⌥⌘R"),
          "reverse contours follows the selected profile")
    check(KeyboardShortcuts.label(item(#selector(AppDelegate.componentFromSelection(_:)))) == (classic ? "⌥⇧⌘C" : "⌃⇧⌘C"),
          "component creation follows the selected profile")
    command("2", 19, classic ? [.option, .command] : [.command])
    check(session.currentMasterID == "second", "number switches to second master without editing a node")
    command("1", 18, classic ? [.option, .command] : [.command])
    check(session.currentMasterID == original.masters[0].id, "switch back to first master")
}
command(",", 43)
let panel = NSApp.windows.compactMap { $0.windowController as? ShortcutPanel }.first!
check(panel.window?.isVisible == true, "Cmd comma opens the shortcuts panel")
let rowCount = panel.rows.count
panel.filter("mestra")
check(rowCount > 80 && panel.rows.count >= 9 && panel.rows.count < rowCount, "searchable list of \(rowCount) keyboard actions")
panel.filter("⌘J")
check(panel.rows.contains { $0.action == "Seleção para o plano de fundo" }, "shortcut search works by symbols")
for term in ["Cmd+Shift+G", "⌘⇧G", "shift+command+g"] {
    panel.filter(term)
    check(panel.rows.contains { $0.action == "Adicionar glifos…" }, "menu lookup by key names and symbols")
}
panel.filter("")
if let output = ProcessInfo.processInfo.environment["TIPUS_SHORTCUT_SAMPLE"], let view = panel.window?.contentView?.superview {
    view.layoutSubtreeIfNeeded()
    let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: bitmap)
    try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output))
}

// Use a throwaway preferences suite, including for simulated relaunches.
let unique = Set(bindings.actions.map(\.id))
check(unique.count == bindings.actions.count, "\(unique.count) stable action IDs including tags, aliases and hint commands")
let pen = bindings.actions.first { $0.command == .pen }!
let next = bindings.actions.first { $0.command == .next }!
let master2 = bindings.actions.first { $0.item?.action == #selector(AppDelegate.nextMasterByNumber(_:)) && $0.item?.tag == 2 }!
let open = bindings.actions.first { $0.item?.action == #selector(AppDelegate.openSelectedGlyphs(_:)) }!
let rename = bindings.actions.first { $0.id == ShortcutBindings.renameID }!
let noKey = bindings.actions.first { $0.item?.action == #selector(AppDelegate.showTextPreview(_:)) }!
let recorder = panel.window as! ShortcutWindow
panel.filter("", scope: .menu)
check(panel.rows.count == bindings.actions.filter { $0.item != nil }.count, "all static menu actions including ones with no shortcut")
check(panel.rows.contains { $0.binding?.id == noKey.id && $0.key.isEmpty }, "unassigned menu command is recordable")
panel.filter("", scope: .commands)
check(panel.rows.contains { $0.binding?.id == pen.id } && panel.rows.allSatisfy { $0.binding?.item == nil },
      "commands filter separates editor shortcuts and gestures from the menu")
panel.filter("", scope: .customized)
check(panel.rows.isEmpty, "customized starts empty")
panel.filter("", scope: .all)
panel.select(id: pen.id)
panel.toggleRecording()
check(recorder.capture != nil, "record shortcut button starts the recorder")
check(recorder.performKeyEquivalent(with: event(1, "s", .command)) && recorder.capture != nil &&
      bindings.current(pen) == ShortcutKey("p"), "recording Cmd S captures the conflict before Save")
recorder.sendEvent(event(53, "\u{1b}"))
check(recorder.capture == nil && bindings.overrides.isEmpty, "Escape cancels recording and keeps the original")
panel.toggleRecording()
recorder.sendEvent(event(12, "q"))
check(recorder.capture == nil && bindings.canvas[ShortcutKey("q")] == .pen && bindings.canvas[ShortcutKey("p")] == nil,
      "plain letter recorded for the canvas replaces the old one")
check(controller.toolButtons[.pen]?.toolTip?.contains("(Q)") == true, "toolbar hints follow the actual shortcut")
panel.filter("Caneta", scope: .customized)
check(panel.rows.count == 1 && panel.rows.first?.key == "Q", "customized and search filters combine")
panel.select(id: pen.id)
panel.removeKey()
check(bindings.current(pen) == .none && bindings.canvas[ShortcutKey("q")] == nil,
      "remove disables the shortcut without restoring the default")
panel.restoreKey()
check(bindings.overrides.isEmpty && bindings.current(pen) == ShortcutKey("p"), "restore one shortcut from the panel")
panel.filter("", scope: .all)
panel.select(id: master2.id)
panel.toggleRecording()
let custom = ShortcutKey("h", [.command, .shift])
check(recorder.performKeyEquivalent(with: event(4, "h", [.command, .shift])) &&
      bindings.current(master2) == custom && master2.item?.keyEquivalent == "H", "record Shift and Command in a numbered menu entry")
command("h", 4, [.command, .shift])
check(session.currentMasterID == "second", "new shortcut actually selects master 2")
command("1", 18)
check(bindings.set(custom, for: pen)?.contains("Mestra 2") == true, "conflict identifies the command holding the key")
check(bindings.set(ShortcutKey("k", .command), for: noKey) != nil, "hidden legacy aliases are protected from duplicates")
check(bindings.set(ShortcutKey(" "), for: pen) != nil && bindings.set(ShortcutKey("v"), for: pen) != nil,
      "fixed gesture and another canvas tool cannot be overwritten")
check(bindings.set(ShortcutKey("a"), for: noKey) != nil, "unmodified menu key cannot consume text input")
check(bindings.set(ShortcutKey("q"), for: pen) == nil && bindings.set(ShortcutKey("p"), for: next) == nil,
      "an explicitly freed key can be reassigned")
check(bindings.set(bindings.original(pen), for: pen) != nil && bindings.current(pen) == ShortcutKey("q"),
      "restoring a default cannot displace a different command")
check(bindings.set(.none, for: open) == nil, "remove Cmd Down menu equivalent")
window.makeFirstResponder(overview)
check(!overview.performKeyEquivalent(with: event(125, "\u{f701}", .command)), "grid no longer intercepts removed Cmd Down")
check(bindings.set(ShortcutKey("u", [.control, .command]), for: noKey) == nil && noKey.item?.keyEquivalent == "u",
      "assign a previously unbound menu command")
check(bindings.set(ShortcutKey("q"), for: rename) == nil, "reuse the same letter in the grid and canvas")
bindings.useProfile(classic: true)
check(bindings.overrides.isEmpty && bindings.current(master2).label == "⌥⌘2" &&
      bindings.current(pen).label == "P", "classic profile remains independent")
check(bindings.set(ShortcutKey("y"), for: pen) == nil, "customize second profile independently")
bindings.useProfile(classic: false)
check(bindings.current(master2) == custom && bindings.canvas[ShortcutKey("p")] == .next &&
      bindings.current(open) == .none && bindings.current(pen).key == "q", "switch back restores remaps, removals and reused keys")
let miniMenu = NSMenu()
let group = NSMenu(title: "Mestras")
let parent = NSMenuItem()
miniMenu.addItem(parent)
parent.submenu = group
let newMaster = NSMenuItem(title: "Master 2", action: #selector(AppDelegate.nextMasterByNumber(_:)), keyEquivalent: "2")
newMaster.tag = 2
group.addItem(newMaster)
let reloaded = ShortcutBindings(menu: miniMenu, preferences: UserDefaults(suiteName: preferencesID)!)
check(ShortcutKey(newMaster) == custom && reloaded.canvas[ShortcutKey("q")] == .pen,
      "remaps survive a fresh menu, different language and a new defaults instance")
bindings.reset()
check(bindings.current(master2).label == "⌘2" && bindings.canvas == CanvasCommand.original &&
      bindings.openSelection.label == "⌘↓", "reset restores the full active profile")
bindings.useProfile(classic: true)
check(bindings.current(pen).key == "y", "reset preserves the other profile")
bindings.reset()
bindings.useProfile(classic: false)
panel.refresh()
panel.select(id: pen.id)
panel.toggleRecording()
recorder.close()
check(recorder.capture == nil, "closing the panel always ends recording")

controller.switchToFontView()
command("f", 3)
check(controller.mode == .font && window.firstResponder is NSTextView, "Cmd F focuses search without opening the canvas")
window.makeFirstResponder(overview)
overview.pick(a, flags: [])
overview.pick(b, flags: [.command])
check(overview.selectedGlyphs == [a, b], "Command extends grid selection")
overview.pick(d, flags: [.shift])
check(overview.selectedGlyphs == [b, b+1, d], "Shift selects a visible range from the anchor")
overview.pick(a, flags: [])
overview.pick(b, flags: [.command])
let board = NSPasteboard.withUniqueName()
controller.copyGridGlyphs(to: board)
controller.pasteGridGlyphs(from: board)
board.releaseGlobally()
check(session.font.glyphs.count == original.glyphs.count + 2 && session.font.glyph(named: "A.001")?.layers == original.glyphs[a].layers
      && session.font.glyph(named: "B.001")?.unicodes.isEmpty == true, "copy and paste keep both masters and avoid duplicate Unicode")
session.undo()
check(session.font == original, "one undo for batch paste")
overview.pick(a, flags: [])
overview.pick(b, flags: [.command])
command("d", 2)
check(overview.selectedGlyphs.count == 2 && session.font.glyph(named: "B.001") != nil, "Cmd D duplicates the whole selection")
controller.removeGlyphs(at: overview.selectedGlyphs)
check(session.font == original, "batch deletion leaves the originals intact")
session.undo()
session.undo()
check(session.font == original, "batch duplicate and deletion are individually reversible")
overview.pick(a, flags: [])
overview.pick(b, flags: [.command])
window.makeFirstResponder(overview)
check(overview.performKeyEquivalent(with: event(125, "\u{f701}", [.command, .numericPad, .function])),
      "Cmd Down is dispatched in the grid")
check(editor.lineNames == ["A", "B"] && controller.mode == .edit, "one tab with both glyphs")
command("1", 18, [.command,.option])
check(controller.mode == .font, "Option Cmd 1 selects font view")
command("2", 19, [.command,.option])
check(controller.mode == .edit && editor.lineNames == ["A","B"], "Option Cmd 2 returns to the tab")
window.makeFirstResponder(editor)
editor.tool = .text
let rightTen = bindings.actions.first { $0.id == "text.right.10" }!
let kernOne = bindings.actions.first { $0.id == "text.kernRight.1" }!
let widthBefore = session.currentLayer!.width
check(bindings.set(ShortcutKey("q"), for: rightTen) != nil, "typing plain letters cannot be stolen by a spacing command")
check(bindings.set(ShortcutKey("y", [.control, .command]), for: rightTen) == nil,
      "assign a command for ten-unit spacing")
key(124, "", [.shift, .command])
check(session.currentLayer!.width == widthBefore, "previous spacing shortcut no longer fires")
check(editor.performKeyEquivalent(with: event(16, "y", [.control, .command])) &&
      session.currentLayer!.width == widthBefore + 10, "custom text command retains side and step size")
session.undo()
check(bindings.set(ShortcutKey("y", [.control, .option]), for: kernOne) == nil, "custom kerning command")
key(16, "y", [.control, .option])
check(session.font.kerning(master: session.currentMasterID, left: "A", right: "B")?.value == 1,
      "text shortcut changes the right pair by one")
session.undo()
bindings.reset()
check(session.font == original, "custom text adjustments undo independently")
editor.tool = .select
controller.openGlyphInEditor(d)
window.makeFirstResponder(editor)
check(bindings.set(ShortcutKey("q"), for: pen) == nil, "assign canvas letter before live dispatch")
key(12,"q")
check(editor.tool == .pen, "custom tool letter reaches the pen")
key(17, "t")
check(!editor.performKeyEquivalent(with: event(12, "q")), "tool shortcut yields to text input")
key(53)
check(bindings.set(ShortcutKey("h", [.command, .shift]), for: pen) == nil &&
      editor.performKeyEquivalent(with: event(4, "h", [.command, .shift])) && editor.tool == .pen,
      "canvas handles a custom chord with modifiers")
bindings.reset()
editor.scale = 1
editor.origin = CGPoint(x: 30, y: 40)
let first = NodeRef(path: 0, node: 0)
let joint = NodeRef(path: 0, node: 5)
for (letter, tool) in [("v",EditorView.Tool.select),("p",.pen),("e",.eraser),("f",.rectangle),("r",.rotate),
                       ("s",.scale),("h",.hand),("l",.measure),("z",.zoom),("t",.text)] {
    key(0,letter)
    check(editor.tool == tool, "tool \(letter)")
}
key(53)
check(editor.tool == .select, "Escape leaves text mode")
key(3,"f",[.shift])
check(editor.tool == .ellipse, "Shift F changes shape")
key(0,"v")
key(3,"f")
check(editor.tool == .ellipse, "F recalls the last shape")
key(0,"v")
command("a", 0)
check(session.selection.count == session.currentLayer!.paths.reduce(0) { $0 + $1.nodes.count }
      && session.selectedAnchors.isEmpty, "first Cmd A selects paths only")
command("a", 0)
check(session.selectedAnchors.count == 2, "second Cmd A includes anchors")
controller.deselectAllNodes(nil)
session.selection = [joint]
key(48)
check(session.selection == [NodeRef(path: 0, node: 6)], "Tab reaches the next handle")
key(48,"\t",[.shift])
check(session.selection == [joint], "Shift Tab returns to the node")
key(36,"\r")
check(session.currentLayer!.paths[0].nodes[5].smooth == false, "Return switches smooth to corner")
session.undo()
session.selection = [joint]
key(124,"", [.option])
let shifted = session.currentLayer!.paths[0].nodes
check(shifted[5].x == 521 && shifted[4].x == 520 && shifted[6].x == 520, "Option arrow moves the point only")
session.undo()
session.selection = [first]
key(124,"", [.shift])
check(session.currentLayer!.paths[0].nodes[0].x == 90, "Shift arrow moves by ten")
session.undo()
session.selection = [first]
check(editor.performKeyEquivalent(with: event(124,"\u{f703}",[.command,.numericPad,.function]))
      && session.currentLayer!.paths[0].nodes[0].x == 180, "Cmd arrow moves by one hundred")
session.undo()
let baseWidth = session.currentLayer!.width
controller.applyFilter(allGlyphs: false) { layer, _ in layer.width += 9 }
check(session.currentLayer!.width == baseWidth + 9, "first filter changes the current layer")
command("r", 15)
check(session.currentLayer!.width == baseWidth + 18, "Cmd R repeats last confirmed parameters")
session.undo()
session.undo()
for (letter, code, flags) in [("j", UInt16(38), NSEvent.ModifierFlags.command), ("k", 40, .command), ("b", 11, [.command, .option])] {
    session.selection = [first]
    command(letter, code, flags)
    check(session.currentLayer!.background?.paths.count == 1, "modern and historical aliases copy one path to the background")
    session.undo()
}
controller.applyToMasters { $0.width += 12 }
check(session.currentGlyph!.layers.allSatisfy { $0.width == 612 }, "all-master changes reach both layers")
session.undo()
check(session.font == original, "one undo for both masters")
session.selection = [first]
check(controller.extractComponent(named: "_piece") && session.currentLayer!.components.last?.ref == "_piece"
      && session.font.glyph(named: "_piece")?.layers[0].paths.count == 1, "component from selected path")
let alignment = bindings.actions.first { $0.command == .alignComponent }!
let wasAligned = session.currentLayer!.components.last!.automaticAlignment
check(bindings.set(ShortcutKey("q"), for: alignment) == nil, "assign context command")
key(12,"q")
check(session.currentLayer!.components.last!.automaticAlignment != wasAligned, "selection command acts on the component")
session.undo()
bindings.reset()
session.undo()
check(session.font == original, "undo extraction restores the whole font")
controller.deselectAllNodes(nil)
editor.tool = .pen
controller.clickInEditor(x: 80, y: 0)
check(session.currentLayer!.paths[0].closed == false && session.currentLayer!.paths[0].nodes.count == 10, "pen opens a contour at its node")
editor.tool = .select
controller.dragInEditor(from: CGPoint(x: 80,y: 0), to: CGPoint(x: 120,y: 50))
controller.dragInEditor(from: CGPoint(x: 120,y: 50), to: CGPoint(x: 80,y: 0))
check(session.currentLayer!.paths[0].closed && session.currentLayer!.paths[0].nodes.count == 9, "dragging the ends together closes the contour")
session.undo()
session.undo()
session.undo()
check(session.font == original, "path gestures undo without extra snapshots")
session.mutate { font in
    var mark = Layer(layerId: font.masters[0].id, width: 0)
    mark.anchors = [Anchor(name: "_top", x: 10, y: 20)]
    mark.paths = [.rectangle(x0: 10, y0: 20, x1: 50, y1: 70)]
    font.glyphs.append(Glyph(name: "acutecomb", layers: [mark]))
}
session.selectedAnchors = [0]
check(editor.accentPreview(layer: session.currentLayer!)?.boundingBoxOfPath.origin == CGPoint(x: 300, y: 700),
      "accent follows the selected top anchor")
session.selectedAnchors.removeAll()
session.undo()
command("t",17)
check(editor.tool == .text && editor.lineNames.isEmpty, "Cmd T creates an empty text tab")
key(3,"f")
check(editor.lineNames == ["f"] && editor.tool == .text, "text input stays text instead of activating shapes")
key(36,"\r")
check(editor.lineNames.last == FontDocument.lineBreakName, "Return in text inserts a line break")
command("f", 3)
check(controller.glyphSearchSheet != nil && controller.glyphSearchSheet?.window === window.attachedSheet,
      "Cmd F opens the insert sheet while editing")
if let sheet = window.attachedSheet { window.endSheet(sheet) }
controller.glyphSearchSheet?.onInsert?(["A"])
check(editor.lineNames.last == "A", "search inserts a glyph into the current tab")
controller.switchToFontView()
window.makeFirstResponder(overview)
command("n", 45, [.shift, .option, .command])
check(session.currentGlyph?.name == "novoGlifo" && window.firstResponder is NSTextView,
      "new glyph has a unique editable name")

(window.firstResponder as? NSTextView)?.insertText("meuGlifo", replacementRange: NSRange(location: NSNotFound, length: 0))
window.makeFirstResponder(overview)
check(session.currentGlyph?.name == "meuGlifo", "renaming the new glyph updates the document")
overview.keyDown(with: event(36, "\r"))
let edit = window.firstResponder as? NSTextView
edit?.insertText("cancelar", replacementRange: NSRange(location: NSNotFound, length: 0))
edit?.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
check(session.currentGlyph?.name == "meuGlifo" && window.firstResponder === overview, "Esc cancels inline renaming")
prefs.removePersistentDomain(forName: preferencesID)
window.orderOut(nil)
