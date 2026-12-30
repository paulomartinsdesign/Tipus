import AppKit
import TipusCore
@testable import Tipus

let _ = NSApplication.shared
NSApp.setActivationPolicy(.regular)
let board = NSPasteboard.withUniqueName()
let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("tipus-clip-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
let domain = "Tipus.VectorPaste.\(UUID().uuidString)"
let preferences = UserDefaults(suiteName: domain)!

func finish(_ status: Int32) -> Never {
    board.releaseGlobally()
    preferences.removePersistentDomain(forName: domain)
    try? FileManager.default.removeItem(at: scratch)
    exit(status)
}

func check(_ ok: Bool, _ label: String) {
    guard ok else { print("FAILED", label); finish(1) }
    print("pass", label)
}

// Small one-page PDF with a nested, transformed Form XObject. No file access.
func pdf(_ program: String) -> Data {
    let form = "0 0 m 10 0 20 10 20 20 c 0 20 l h f"
    let objects = [
        "<< /Type /Catalog /Pages 2 0 R >>",
        "<< /Type /Pages /Count 1 /Kids [3 0 R] >>",
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 900 900] /Resources << /XObject << /Shape 5 0 R >> >> /Contents 4 0 R >>",
        "<< /Length \(program.utf8.count) >>\nstream\n\(program)\nendstream",
        "<< /Type /XObject /Subtype /Form /BBox [0 0 20 20] /Matrix [1 0 0 1 30 5] /Resources << >> /Length \(form.utf8.count) >>\nstream\n\(form)\nendstream"
    ]
    var doc = "%PDF-1.6\n", xref = "0000000000 65535 f \n"
    for (idx, object) in objects.enumerated() {
        xref += String(format: "%010d 00000 n \n", doc.utf8.count)
        doc += "\(idx + 1) 0 obj\n\(object)\nendobj\n"
    }
    let offset = doc.utf8.count
    doc += "xref\n0 6\n\(xref)trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n\(offset)\n%%EOF\n"
    return Data(doc.utf8)
}

func put(_ bytes: Data, type: NSPasteboard.PasteboardType = .pdf) {
    board.clearContents()
    check(board.setData(bytes, forType: type), "set isolated clipboard")
}

let sample = pdf("""
q 0 0 900 900 re W n
2 0 0 3 40 60 cm
0 0 20 20 re f
/Shape Do
Q
40 150 m 50 160 60 155 v 65 151 70 150 y S
""")
put(sample)
board.setString("Ignored Illustrator description", forType: .string)
let original = SampleFont.make()
let session = FontSession(font: original)
let controller = MainWindowController(session: session)
controller.recovery = RecoveryStore(folder: scratch.appendingPathComponent("recovery"))
let delegate = AppDelegate()
delegate.buildMenu(for: controller, preferences: preferences)
let window = controller.window!
window.contentView?.layoutSubtreeIfNeeded()
window.makeKeyAndOrderFront(nil)
let a = original.glyphIndex(named: "A")!
controller.openGlyphInEditor(a)
let editor = controller.editor!
editor.editPasteboard = board
window.makeFirstResponder(editor)
func commandV() {
    window.makeFirstResponder(editor)
    check(NSApp.target(forAction: #selector(NSText.paste(_:))) as? EditorView === editor, "active paste responder")
    let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                                windowNumber: window.windowNumber, context: nil, characters: "v",
                                charactersIgnoringModifiers: "v", isARepeat: false, keyCode: 9)!
    check(NSApp.mainMenu!.performKeyEquivalent(with: event), "Command-V via the app menu")
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))
}
func exercise() throws {
    editor.tool = .pen
    let before = session.currentLayer!
    let stamp = board.changeCount
    commandV()
    let pasted = session.currentLayer!
    let additions = Array(pasted.paths.dropFirst(before.paths.count))
    check(board.changeCount == stamp && additions.count == 3 && pasted.width == before.width &&
          Array(pasted.paths.prefix(before.paths.count)) == before.paths, "append artwork without page clip, old paths and width intact")
    check(additions[0].nodes.map(\.x) == [0, 40, 40, 0] && additions[0].nodes.map(\.y) == [0, 0, 60, 60],
          "scale, translation, lower-left origin")
    check(additions[1].closed && additions[1].nodes.map(\.x) == [60, 80, 100, 100, 60] &&
          additions[1].nodes.map(\.y) == [15, 15, 45, 75, 75] &&
          additions[1].nodes.map(\.type) == [.line, .offcurve, .offcurve, .curve, .line],
          "form matrix, cubic controls and closing line")
    check(!additions[2].closed && additions[2].nodes.count == 7 &&
          additions[2].nodes[0].point == additions[2].nodes[1].point &&
          additions[2].nodes[5].point == additions[2].nodes[6].point, "open stroke with v and y shorthand")
    check(editor.tool == .select && session.selection.count == 16 &&
          session.selection.allSatisfy { $0.path >= before.paths.count }, "only the new nodes are selected")
    session.nudgeSelection(dx: 10, dy: 0)
    check(session.currentLayer!.paths[before.paths.count].nodes[0].x == 10 &&
          session.currentLayer!.paths.first == before.paths.first, "pasted nodes can be moved independently")
    session.undo()
    let project = scratch.appendingPathComponent("Paste.glyphs")
    try FontFile.write(session.font, to: project)
    let saved = try FontFile.read(url: project)
    check(saved.glyphs[a].layers[0].paths.map(\.nodes) == pasted.paths.map(\.nodes), "saved nodes survive reopening")
    session.undo()
    check(session.font == original, "one undo removes the entire paste")
    session.redo()
    check(session.currentLayer == pasted, "redo restores artwork")
    put(pdf("100 100 50 50 re 110 110 30 30 re f*"))
    let ring = VectorPaste.external(from: board)!
    check(ring.paths.count == 2 && ring.paths[0].signedArea * ring.paths[1].signedArea < 0, "even-odd counter")
    put(pdf("10 10 m 15 10 l 25 15 15 30 10 10 c h B"))
    let closed = VectorPaste.external(from: board)!.paths[0]
    check(closed.nodes.count == 4 && closed.nodes.first?.type == .curve && closed.nodes.last?.type == .offcurve,
          "no duplicate endpoint when closing with a cubic")
    put(pdf("0 0 900 900 re W n BT (abc) Tj ET"))
    check(VectorPaste.external(from: board) == nil, "text and clipping rectangles are not outlines")
    put(Data("invalid".utf8))
    check(VectorPaste.external(from: board) == nil, "invalid data rejected")
    put(pdf("q 10 20 30 40 re f"))
    check(VectorPaste.external(from: board) == nil, "unbalanced graphics state rejects partial artwork")
    put(pdf("20 10 m 20 160 l S"))
    let vertical = VectorPaste.external(from: board)
    check(vertical?.paths.first?.nodes.map(\.x) == [0, 0] &&
          vertical?.paths.first?.nodes.map(\.y) == [0, 150], "vertical stroke with zero width")
    put(sample)
    let native = LayerClip(paths: before.paths)
    board.setData(native.data()!, forType: .init(LayerClip.pasteboardType))
    let old = session.currentLayer!.paths.count
    commandV()
    check(Array(session.currentLayer!.paths.dropFirst(old)) == before.paths, "internal clip wins over PDF")
    session.undo()
    controller.switchToFontView()
    let b = original.glyphIndex(named: "B")!
    controller.overview.setSelection([b], primary: b)
    put(sample)
    let preGrid = session.font
    controller.pasteGridGlyphs(from: board)
    check(session.currentGlyphIndex == b && session.font.glyphs[b].layers[0].paths.count ==
          preGrid.glyphs[b].layers[0].paths.count + 3 && session.font.glyphs[a] == preGrid.glyphs[a],
          "single selected grid cell receives the paths")
    session.undo()
    check(session.font == preGrid, "grid paste is one undo")

    // The system SVG renderer feeds the same PDF operator reader. Geometry is
    // upside-down in SVG, with the group's origin independent of the artboard.
    let svg = """
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 400 300">
    <g transform="translate(30 0)"><path d="M0 0 H100 V100 C50 160 0 130 0 100 Z"/>
    <rect x="138" y="60" width="60" height="10"/></g></svg>
    """
    for type in [NSPasteboard.PasteboardType("public.svg-image"), .string] {
        put(Data(svg.utf8), type: type)
        let clip = VectorPaste.external(from: board)
        check(clip?.paths.count == 2 && clip?.paths[0].nodes.filter({ $0.type == .offcurve }).count == 2 &&
              clip?.paths[1].nodes[0].x == 138 && clip!.paths[0].nodes[0].y > clip!.paths[0].nodes[2].y,
              "editable SVG curves, direction and spacing (\(type.rawValue))")
    }
    board.setData(sample, forType: .pdf)
    check(VectorPaste.external(from: board)?.paths.count == 3, "PDF wins over SVG text")
    for bad in ["hello", "<svg><image href='file:///nothing'/></svg>",
                "<svg><script>test</script><rect width='30' height='40'/></svg>",
                "<svg><rect width='30' height='40' fill='url(https://example.invalid/a)'/></svg>"] {
        put(Data(bad.utf8), type: .string)
        check(VectorPaste.external(from: board) == nil, "unrelated or non-standalone input rejected")
    }

    editor.tool = .text
    editor.lineNames = ["B"]
    editor.caret = 1
    board.clearContents()
    board.setString("A", forType: .string)
    let beforeText = session.font
    commandV()
    check(editor.lineNames == ["B", "A"] && session.font == beforeText, "text tool still inserts text at the caret")
    editor.tool = .select
    check(NSPasteboard.general.name != editor.editPasteboard.name, "system clipboard unused")
    window.orderOut(nil)
}

Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { _ in
    do { try exercise() }
    catch { print("FAILED", error); finish(1) }
    finish(0)
}
NSApp.activate(ignoringOtherApps: true)
NSApp.run()
