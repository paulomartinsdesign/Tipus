import AppKit
@testable import Tipus
import TipusCore

let _ = NSApplication.shared
let glyphs = "ABá 12אבגبت".unicodeScalars.map { scalar in
    Glyph(name: "u" + String(scalar.value, radix: 16), unicode: scalar.value,
          layers: [Layer(layerId: "M", width: 500)])
}
let font = FontDocument(masters: [FontMaster(id: "M", name: "Regular")], glyphs: glyphs)
let session = FontSession(font: font)
let controller = MainWindowController(session: session)
let editor = controller.editor!
let container = controller.editContainer!
func load(_ text: String) {
    controller.editTexts = [text]
    controller.selectEditText(0)
    editor.tool = .text
    editor.caret = 0
    editor.setFrameSize(NSSize(width: 900, height: 750))
    editor.origin = CGPoint(x: 200, y: 500)
    editor.scale = 0.15
}

func verify(_ condition: Bool, _ note: String) {
    guard condition else {
        print("FAILED", note, editor.caret, editor.lineNames, editor.activePosition, editor.textSelection.indices)
        exit(1)
    }
    print("pass", note)
}

func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = [], _ text: String = "") {
    let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                 windowNumber: 0, context: nil, characters: text, charactersIgnoringModifiers: text,
                                 isARepeat: false, keyCode: code)!
    editor.keyDown(with: event)
}

func click(_ x: Double, _ y: Double = 300, extend: Bool = false, count: Int = 1) {
    let base = editor.activeOffset(editor.lineItems)
    let viewPoint = editor.toView(CGPoint(x: x - base.x, y: y - base.y))
    let point = editor.convert(viewPoint, to: nil)
    func mouse(_ type: NSEvent.EventType) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: point, modifierFlags: extend ? [.shift] : [], timestamp: 0,
                           windowNumber: controller.window!.windowNumber, context: nil, eventNumber: 0,
                           clickCount: count, pressure: 1)!
    }
    editor.mouseDown(with: mouse(.leftMouseDown))
    editor.mouseUp(with: mouse(.leftMouseUp))
}

var here: MixedCaret {
    editor.mixedCaret(editor.caret, trailing: editor.trailingCaret, items: editor.lineItems)
}

load("AאבB")
container.setWritingDirection(.leftToRight, automatic: true)
verify(editor.automaticDirection && editor.lineItems.map(\.x) == [0, 1000, 500, 1500], "mixed canvas")
for x in [500, 1000, 1500, 2000] {
    key(124)
    verify(here.x == Double(x), "right to \(x)")
}
for x in [1500, 1000, 500, 0] {
    key(123)
    verify(here.x == Double(x), "left to \(x)")
}
click(490)
verify(editor.caret == 1 && here.x == 500, "trailing Latin edge")
click(1490)
verify(editor.caret == 1 && here.x == 1500, "leading Hebrew edge at same logical offset")
click(510)
verify(editor.caret == 3 && here.x == 500, "trailing Hebrew edge")
key(124, [.shift])
verify(editor.textSelection.indices == [2], "select one RTL glyph visually")
key(0, [], "ג")
verify(controller.editTexts == ["AאגB"] && editor.caret == 3, "type Hebrew into selection")
key(51)
verify(controller.editTexts == ["AאB"], "backspace in logical order")
load("AאבB")
key(124, [.shift])
key(124, [.shift])
verify(editor.textSelection.indices == [0, 2], "visual selection crosses two logical ranges")
key(0, [], "á")
verify(controller.editTexts == ["áאB"], "replace only selected glyphs")
load("AאבB")
click(10)
click(990, extend: true)
verify(editor.textSelection.indices == [0, 2], "extend by mouse across direction boundary")
key(117)
verify(controller.editTexts == ["אB"], "forward delete split selection")
load("AאבB")
click(1001)
verify(editor.kerningPair?.direction == .rightToLeft && editor.kerningPair?.left == "u5d1", "RTL pair in LTR paragraph")
controller.applyMetricEdit(.kerning, "-67")
verify(editor.lineItems[2].kerning == -67 && session.font.kerning.isEmpty, "kerning field updates only RTL")
session.undo()
verify(editor.lineItems[2].kerning == 0, "undo kerning")
click(1490)
verify(editor.kerningPair == nil, "no pair across direction change")
click(780, count: 2)
verify(editor.tool == .select && session.currentGlyph?.unicode == 0x05D1, "double click edits the visual glyph")
load("á بت 12")
verify(editor.lineItems.map(\.visualIndex) == [0, 1, 6, 5, 4, 2, 3], "Arabic and digits")
click(1500)
key(124, [.control, .option, .shift])
verify(editor.lineItems[6].kerning == 10 && session.font.extra["kerningRTL"] == nil, "LTR digit pair in mixed text")
load("Aאב\n\nאבA")
key(125)
verify(editor.caret == 4 && here.y == -1200, "down to blank paragraph")
key(125)
verify(editor.caret == 5 && here.x == 0 && here.y == -2400, "down to RTL line")
key(123)
verify(here.x == -500, "RTL arrow")
key(36)
verify(controller.editTexts == ["Aאב\n\nא\nבA"], "split Hebrew paragraph")
key(51)
verify(controller.editTexts == ["Aאב\n\nאבA"], "join Hebrew paragraph")
load("אבA")
key(123, [.shift])
key(123, [.shift])
verify(editor.textSelection.indices == [0, 1], "select backward in RTL paragraph")
key(124, [.shift])
verify(editor.textSelection.indices == [0], "shrink selection toward RTL anchor")
key(124, [.shift])
verify(editor.textSelection.indices.isEmpty, "return to selection anchor")
load("AאבB")
click(1490)
key(0, [], "ג")
var saved = session.font
saved.extra["DisplayStrings"] = .array(controller.editTexts.map { .string($0) })
let reopened = try GlyphsFile.parse(data: Data(GlyphsFile.serialize(saved).utf8))
verify(reopened.displayStrings == ["AגאבB"] && reopened.editNames(inText: reopened.displayStrings[0]) == editor.lineNames,
       "DisplayStrings preserves logical order after typing")
container.setWritingDirection(.rightToLeft)
verify(!editor.automaticDirection && editor.lineItems[0].x == -500, "explicit RTL restored")
container.setWritingDirection(.leftToRight)
verify(editor.lineItems[1].x == 500, "explicit LTR restored")

// The lower preview edits the same pairs but uses its own keyboard handling.
let preview = EditPreviewView(frame: NSRect(x: 0, y: 0, width: 800, height: 400))
preview.font = font
preview.masterID = "M"
preview.automaticDirection = true
preview.text = "AאבB\n12"
var changed = [String]()
preview.onKern = { left, right, _, _, direction in
    changed = [left, right, direction == .rightToLeft ? "rtl" : "ltr"]
}
func renderPreview() {
    let image = NSImage(size: preview.bounds.size)
    image.lockFocus()
    preview.draw(preview.bounds)
    image.unlockFocus()
}
func rightArrow(_ flags: NSEvent.ModifierFlags = []) {
    let arrow = "\u{F703}"
    preview.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                          windowNumber: 0, context: nil, characters: arrow,
                                          charactersIgnoringModifiers: arrow, isARepeat: false, keyCode: 124)!)
}
renderPreview()
verify(preview.cursor == 2, "preview skips the first run boundary")
rightArrow([.option])
verify(changed == ["u5d1", "u5d0", "rtl"], "preview routes Hebrew pair to RTL")
rightArrow()
verify(preview.cursor == 6, "preview skips line break and direction boundaries")
rightArrow([.option])
verify(changed == ["u31", "u32", "ltr"], "preview routes digits to LTR")
preview.text = "AאB"
renderPreview()
changed = []
rightArrow([.option])
verify(changed.isEmpty, "no preview adjustment across isolated runs")
