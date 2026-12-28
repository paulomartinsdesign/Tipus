import AppKit
@testable import Tipus
import TipusCore

let _ = NSApplication.shared
let source = """
{ .formatVersion = 3; familyName = Vertical; unitsPerEm = 1000;
  metrics = ({type = ascender;}, {type = descender;});
  fontMaster = ({id = Light; name = Light; metricValues = ({pos = 800;}, {pos = -200;});});
  glyphs = (
    {glyphname = A; unicode = 65; layers = ({layerId = Light; width = 600; vertOrigin = 40; vertWidth = 1100;});},
    {glyphname = B; unicode = 66; layers = ({layerId = Light; width = 600;});});
}
"""
let font = try GlyphsFile.parse(data: Data(source.utf8))
let session = FontSession(font: font)
let controller = MainWindowController(session: session)
let editor = controller.editor!
editor.glyphDidChange()
editor.setFrameSize(NSSize(width: 820, height: 720))
editor.origin = CGPoint(x: 600, y: 490)
editor.scale = 0.21
editor.lineNames = ["A", "B", "\n", "A", "B"]
editor.activePosition = 0
editor.tool = .text
editor.caret = 0
controller.editContainer.setWritingDirection(.topToBottom)

func verify(_ condition: Bool, _ note: String) {
    guard condition else {
        print("FAILED", note, editor.caret, editor.lineNames, editor.activePosition)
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

verify(editor.verticalText && editor.lineItems[1].y == -1900, "vertical direction")
verify(editor.linePosition(at: CGPoint(x: -900, y: -850)) == 4, "second column hit")
key(125)
verify(editor.caret == 1 && editor.activePosition == 1, "down")
key(123)
verify(editor.caret == 4 && editor.activePosition == 4, "left")
key(124)
verify(editor.caret == 1, "right")
key(126)
verify(editor.caret == 0, "up")
key(125, [.shift])
verify(editor.textSelection.range == 0..<1, "extend down")
key(11, [], "B")
verify(editor.lineNames == ["B", "B", "\n", "A", "B"] && editor.caret == 1, "replace selection")
key(36)
verify(editor.lineNames == ["B", "\n", "B", "\n", "A", "B"] && editor.caret == 2, "new column")
key(51)
verify(editor.lineNames == ["B", "B", "\n", "A", "B"] && editor.caret == 1, "join columns")
// Coordinates are relative to the baseline of the second B.
editor.placeCaret(at: CGPoint(x: -900, y: 1700))
verify(editor.caret == 3, "click next column")
key(125)
verify(editor.kerningPair?.left == "A" && editor.kerningPair?.right == "B", "pair order")
key(126, [.control, .option, .shift])
verify(editor.lineItems[4].kerning == -10 && editor.lineItems[4].topY == -1090, "vertical kerning")
verify(session.font.kerning.isEmpty && session.font.extra["kerningRTL"] == nil, "other directions isolated")
session.undo()
verify(editor.lineItems[4].kerning == 0, "undo")
session.redo()
verify(editor.lineItems[4].kerning == -10, "redo")
controller.editContainer.setWritingDirection(.rightToLeft)
verify(!editor.verticalText && editor.lineItems[4].kerning == 0 && editor.lineItems[4].x == -1200, "RTL")
controller.editContainer.setWritingDirection(.leftToRight)
verify(editor.lineItems[4].x == 600, "LTR")
