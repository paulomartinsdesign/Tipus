import AppKit
import TipusCore
@testable import Tipus

let _ = NSApplication.shared
func verify(_ ok: Bool, _ message: String) {
    guard ok else { print("FAILED", message); exit(1) }
    print("pass", message)
}

func glyph(_ name: String, _ code: UInt32, _ width: Double, _ anchors: [Anchor] = []) -> Glyph {
    var l = Layer(layerId: "M", width: width)
    l.anchors = anchors
    l.paths = [.rectangle(x0: 0, y0: 0, x1: width == 0 ? 100 : 400, y1: width == 0 ? 60 : 600)]
    return Glyph(name: name, unicode: code, layers: [l])
}
let base = [Anchor(name: "top", x: 300, y: 700), Anchor(name: "bottom", x: 230, y: 0)]
let above = [Anchor(name: "_top", x: 50, y: 0), Anchor(name: "top", x: 70, y: 100)]
let below = [Anchor(name: "_bottom", x: 40, y: 80)]
let master = FontMaster(id: "M", name: "Regular")
var font = FontDocument(familyName: "Anchor QA", masters: [master], glyphs: [
    glyph("A", 65, 600, base), glyph("V", 86, 550),
    glyph("myAcute", 0x301, 0, above), glyph("macroncomb", 0x304, 0, above),
    glyph("uni0323", 0x323, 0, below), glyph("acute", 0xb4, 300, above),
    glyph("uni05D0", 0x5d0, 500, base), glyph("uni05D1", 0x5d1, 450),
    glyph("uni05B0", 0x5b0, 0, below),
    glyph("uni0628", 0x628, 520, [Anchor(name: "exit", x: 30, y: 90)]),
    glyph("uni062A", 0x62a, 500, [Anchor(name: "entry", x: 480, y: 70),
                                  Anchor(name: "exit", x: 10, y: 110)] + base),
    glyph("uni064E", 0x64e, 0, above)
])
font.setKerning(master: "M", left: "A", right: "V", value: -60)
font.setKerning(master: "M", left: "uni05D1", right: "uni05D0", value: -35, direction: .rightToLeft)
let stack = "A\u{301}\u{304}V"
let mixed = "Aא\u{5b0}בV"
let arabic = "بت\u{64e}ت"
func layout(_ text: String, kern: Bool = true) -> [EditLineItem] {
    font.editLine(names: font.editNames(inText: text), masterID: "M", kerning: kern, automaticDirection: true)
}
let line = layout(stack)
verify(line.map(\.drawX) == [0, 250, 270, 540] && line.map(\.drawY) == [0, 700, 800, 0],
       "mark and mkmk use the source anchors, including a custom glyph name")
verify(line.map(\.x) == [0, 600, 600, 540] && line[2].positionedInk == CGRect(x: 270, y: 800, width: 100, height: 60),
       "separate ink positions and insertion cells")
verify(line.kerningPredecessor(at: 3) == 0 && line.kerningSuccessor(after: 0) == 3
       && line.pairDirection(at: 1) == nil && line.pairDirection(at: 2) == nil, "kern only the bases")
let plain = layout(stack, kern: false)
verify(plain[3].x == 600 && plain[2].drawY == 800, "turning kerning off preserves attachment")
let both = layout("A\u{301}\u{323}\u{304}")
verify(both[2].drawY == -80 && both[2].drawX == 190 && both[3].drawY == 800, "above and below stacks are independent")
let hebrew = layout(mixed)
verify(hebrew[2].attachmentBase == 1 && hebrew[2].drawX == hebrew[1].x + 190 && hebrew[2].drawY == -80
       && hebrew[3].kerning == -35 && hebrew[3].maxX == hebrew[1].x + 35, "Hebrew vowel in a mixed run with RTL kerning")
let joined = layout(arabic)
verify(joined[1].isCursiveJoin && joined[3].isCursiveJoin && joined[1].drawX + 480 == joined[0].drawX + 30
       && joined[3].drawX + 480 == joined[1].drawX + 10 && joined.map(\.drawY) == [-60, -40, 660, 0],
       "connected RTL origins, including mark above the middle glyph")
verify(joined.pairDirection(at: 1) == nil && joined.pairDirection(at: 3) == nil
       && joined[3].x == -1440, "connected pairs cannot receive accidental kerning")
verify(layout("A\n\u{301}")[2].attachmentBase == nil && layout("V\u{301}")[1].attachmentBase == nil
       && layout("A´")[1].width == 300, "line breaks, unmatched marks and spacing accents remain independent")
let session = FontSession(font: font)
let controller = MainWindowController(session: session)
let editor = controller.editor!
let container = controller.editContainer!
func load(_ text: String) {
    controller.editTexts = [text]
    controller.selectEditText(0)
    editor.tool = .text
    editor.caret = 0
    editor.setFrameSize(NSSize(width: 880, height: 700))
    editor.origin = CGPoint(x: 180, y: 250)
    editor.scale = 0.25
}
func toggle(_ feature: EditLineFeatures) {
    let menu = container.makeFeaturesMenu()
    let i = menu.items.firstIndex(where: { !$0.isSeparatorItem && $0.tag == feature.rawValue })!
    menu.performActionForItem(at: i)
}
load(stack)
verify(editor.lineItems.map(\.drawY) == [0, 700, 800, 0], "manual LTR canvas positions marks")
toggle(.mkmk)
verify(editor.lineItems[2].drawY == 700 && editor.lineItems[1].drawY == 700, "OpenType menu toggles stacking alone")
toggle(.mark)
verify(editor.lineItems[1].attachmentBase == nil && !container.makeFeaturesMenu().item(withTag: EditLineFeatures.mkmk.rawValue)!.isEnabled,
       "turning off marks disables stacking")
toggle(.mark)
toggle(.mkmk)
toggle([])
verify(editor.lineItems.last?.x == 600 && editor.kerningMode == .off, "OpenType kerning command")
toggle([])
verify(editor.kerningMode == .on && editor.lineItems == line && session.font == font, "changes affect preview only")
let hit = CGPoint(x: 310, y: 835)
verify(editor.linePosition(at: hit) == 2, "hit testing prefers stacked ink above the ascender")
editor.activate(position: 2)
verify(editor.origin == CGPoint(x: 247.5, y: 450) && editor.linePosition(at: CGPoint(x: 40, y: 35)) == 2
       && session.currentGlyph?.name == "macroncomb", "active glyph follows its positioned origin without moving the line")
editor.activate(position: 3)
verify(editor.kerningPair?.left == "A" && editor.kerningPair?.right == "V", "inspector targets bases across the stack")
controller.applyMetricEdit(.kerning, "-90")
verify(editor.lineItems[3].x == 510 && editor.lineItems[2].drawY == 800, "editing kerning leaves attachment intact")
session.undo()
verify(editor.lineItems == line, "undo restores the physical pair")
load(mixed)
container.setWritingDirection(.leftToRight, automatic: true)
editor.activate(position: 3)
verify(editor.kerningPair?.left == "uni05D1" && editor.kerningPair?.right == "uni05D0", "mixed inspector uses physical RTL sides")
load(arabic)
toggle(.curs)
verify(editor.lineItems[1].drawY == 0 && editor.lineItems[2].drawY == 700, "cursive placement can be disabled independently")
toggle(.curs)
verify(editor.lineItems == joined, "automatic RTL connections restored")
container.setWritingDirection(.topToBottom)
verify(editor.lineItems.allSatisfy { !$0.isCursiveJoin && $0.attachmentBase == nil }
       && !container.makeFeaturesMenu().item(withTag: EditLineFeatures.mark.rawValue)!.isEnabled, "vertical layout remains independent")
container.setWritingDirection(.rightToLeft)
verify(editor.lineItems == joined, "manual RTL uses the same positioning")

load(stack)
container.setWritingDirection(.leftToRight, automatic: true)
editor.placeCaret(at: hit)
verify(editor.caret == 2 && session.currentGlyph?.name == "macroncomb", "single click places caret on a mark")
func key(_ code: UInt16, flags: NSEvent.ModifierFlags = []) {
    editor.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                         windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                                         isARepeat: false, keyCode: code)!)
}
key(124, flags: [.shift])
verify(editor.textSelection.indices == [2], "visual selection can contain only the second accent")
key(51)
verify(editor.lineNames == ["A", "myAcute", "V"] && editor.lineItems[2].x == 540, "delete one accent and keep pair")
load(stack)
editor.activate(position: 0)
key(124, flags: [.option, .command])
verify(editor.lineItems[3].kerning == -59 && session.font.kerning["M"]?["A"]?["myAcute"] == nil,
       "right spacing shortcut traverses marks")
session.undo()
let preview = EditPreviewView(frame: NSRect(x: 0, y: 0, width: 720, height: 280))
preview.font = font
preview.masterID = "M"
preview.text = stack
var changed: [String] = []
preview.onKern = { left, right, _, _, _ in changed = [left, right] }
let image = NSImage(size: preview.bounds.size)
image.lockFocus()
preview.draw(preview.bounds)
image.unlockFocus()
let arrow = "\u{F703}"
preview.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.option], timestamp: 0,
                                       windowNumber: 0, context: nil, characters: arrow, charactersIgnoringModifiers: arrow,
                                       isARepeat: false, keyCode: 124)!)
verify(preview.cursor == 3 && changed == ["A", "V"], "preview keyboard edits the same pair as the canvas")

let demo = try GlyphsFile.parse(url: URL(fileURLWithPath: "docs/verificacoes/Marcas.glyphs"))
let examples = demo.displayStrings.reversed().joined(separator: "\n")
let demoItems = demo.editLine(names: demo.editNames(inText: examples), masterID: "Regular", automaticDirection: true)
verify(demoItems.filter { $0.attachmentBase != nil }.count == 7
       && demoItems.filter { $0.kerning == -95 }.count == 6 && demoItems.contains { $0.kerning == -22 }
       && demoItems.contains { $0.drawY == 860 }, "both saved example tabs retain combining scalars and kerning")
preview.font = demo
preview.masterID = "Regular"
preview.automaticDirection = true
preview.text = examples
preview.setFrameSize(NSSize(width: 900, height: 330))
func renderDemo(_ features: EditLineFeatures) -> Data {
    preview.positioningFeatures = features
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 900, pixelsHigh: 330, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    preview.draw(preview.bounds)
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}
let rendered = renderDemo(.all)
verify(rendered != renderDemo([.mark]) && rendered != renderDemo([]),
       "preview renders distinct stacks, simple marks and unpositioned glyphs")
if let png = ProcessInfo.processInfo.environment["TIPUS_MARK_PREVIEW"] {
    try rendered.write(to: URL(fileURLWithPath: png), options: .atomic)
}

if CommandLine.arguments.count > 1 {
    let url = URL(fileURLWithPath: CommandLine.arguments[1])
    try GlyphsFile.write(font, to: url)
    // Give the independent reader absolute origins in left-to-right screen
    // order, normalized to a common left edge for RTL and LTR.
    let tests = ["AV", stack, "A\u{323}V", "א\u{05b0}ב", arabic]
    var cases: [String: [[Double]]] = [:]
    for text in tests {
        let items = layout(text).sorted { $0.visualIndex < $1.visualIndex }
        let start = items.first!.x
        cases[text] = items.map { [$0.drawX - start, $0.drawY] }
    }
    try JSONEncoder().encode(cases).write(to: url.appendingPathExtension("json"))
}
