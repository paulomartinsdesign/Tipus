import AppKit
import TipusCore
@testable import Tipus

let _ = NSApplication.shared
func check(_ result: Bool, _ message: String) {
    guard result else { print("FAILED", message); exit(1) }
    print("pass", message)
}

func point(_ x: Double, _ y: Double, _ type: NodeType = .line) -> Node {
    Node(x: x, y: y, type: type)
}

var square = OutlinePath(closed: true, nodes: [point(0, 0), point(120, 0), point(120, 120), point(0, 120)])
square.extra["sample"] = .string("keep")
let cubic = OutlinePath(nodes: [point(0, 0), point(0, 120, .offcurve), point(120, 120, .offcurve),
                                point(120, 0, .curve), point(200, 0)])
let quadratic = OutlinePath(nodes: [point(0, 0), point(60, 120, .offcurve), point(120, 0, .qcurve), point(200, 0)])
let chain = OutlinePath(nodes: [point(0, 0), point(60, 0), point(120, 0), point(180, 0)])
let original = SampleFont.make()
let index = original.glyphIndex(named: "A")!
let session = FontSession(font: original)
let editor = EditorView(session: session)
editor.frame = NSRect(x: 0, y: 0, width: 650, height: 480)
editor.tool = .eraser

func reset(_ shape: OutlinePath) {
    var font = original
    var layer = Layer(layerId: font.masters[0].id)
    layer.paths = [shape]
    layer.anchors = [Anchor(name: "top", x: 60, y: 150)]
    layer.components = [Component(ref: "B")]
    layer.shapeOrder = "CP"
    font.glyphs[index].layers = [layer]
    session.editingBackground = false
    session.replace(font: font)
    session.selectGlyph(index: index)
    editor.scale = 1
    editor.origin = CGPoint(x: 45, y: 60)
}

func erase(_ x: Double, _ y: Double, option: Bool = false) {
    let p = CGPoint(x: x, y: y)
    editor.eraserDown(p, option: option)
    editor.eraserUp(p)
}

func paths() -> [OutlinePath] { session.currentLayer!.paths }

reset(square)
let before = session.font
erase(60, 60)
check(!session.canUndo && session.font == before, "eraser misses do not create transactions")
erase(0, 0)
check(paths().first?.nodes == Array(square.nodes.dropFirst()) && paths().first?.closed == true,
      "erasing a node keeps its contour closed")
check(paths().first?.extra == square.extra && session.currentLayer!.validShapeOrder == "CP",
      "node deletion preserves contour attributes and shape order")
session.undo()
check(session.font == before && !session.canUndo, "undo eraser click")
erase(60, 0, option: true)
check(paths().first?.nodes == [square.nodes[1], square.nodes[2], square.nodes[3], square.nodes[0]]
      && paths()[0].closed == false, "Option click removes one edge and opens its path")
session.undo()
erase(0, 60, option: true)
check(paths()[0].nodes == square.nodes && !paths()[0].closed, "closing edge can be erased")
session.undo()
editor.eraserDown(CGPoint(x: -20, y: 60), option: true)
editor.eraserDrag(CGPoint(x: 145, y: 60))
check(editor.eraserGesture?.preview?.paths.count == 2 && editor.eraserGesture?.marks.count == 2,
      "a single fast sweep previews both crossed segments")
check(session.font == before && !session.canUndo, "preview leaves document and undo stack intact")
editor.eraserUp(CGPoint(x: 145, y: 60))
check(paths().count == 2 && paths().allSatisfy { !$0.closed && $0.nodes.count == 2 },
      "crossing opposite sides splits one contour into two open paths")
check(session.currentLayer?.validShapeOrder == "CPP" && session.currentLayer?.anchors.count == 1 &&
      session.currentLayer?.components.first?.ref == "B", "split preserves mixed components and anchors")
session.undo()
check(session.font == before && !session.canUndo, "whole sweep is undone in one step")
editor.eraserDown(CGPoint(x: -20, y: 0), option: false)
editor.eraserUp(CGPoint(x: 145, y: 0))
check(paths()[0].nodes == Array(square.nodes.suffix(2)), "sweep catches intermediate nodes")
session.undo()
editor.scale = 2
erase(4, 0)
check(!session.canUndo, "eraser radius measured in screen points")
erase(2, 0)
check(session.canUndo, "same radius catches nearby node")
session.undo()

reset(cubic)
erase(60, 90, option: true)
check(paths().first?.nodes == [point(120, 0), point(200, 0)], "erase cubic removes both handles and starts a clean open line")
session.undo()
erase(0, 120)
check(paths()[0].nodes == [point(0, 0), point(120, 0), point(200, 0)], "remove one handle to straighten the curve")
session.undo()
erase(120, 0)
check(paths()[0].nodes == [point(0, 0), point(0, 120, .offcurve), point(200, 0, .qcurve)],
      "deleting a cubic-to-line join leaves a valid quadratic")
reset(quadratic)
erase(60, 60, option: true)
check(paths()[0].nodes == [point(120, 0), point(200, 0)], "Option click finds a quadratic at its true midpoint")
session.undo()
erase(60, 120)
check(paths()[0].nodes == [point(0, 0), point(120, 0), point(200, 0)], "straightened quadratic has no orphan controls")

reset(chain)
erase(90, 0, option: true)
check(paths().map(\.nodes) == [Array(chain.nodes.prefix(2)), Array(chain.nodes.suffix(2))],
      "erase middle edge of open path preserves both pieces")
session.undo()
session.selection = [NodeRef(path: 0, node: 1), NodeRef(path: 0, node: 2)]
check(editor.eraseSelectedSegments() && paths().count == 2 && session.selection.isEmpty,
      "Option Delete on selected pair removes the segment between them")
session.undo()
session.selection = [NodeRef(path: 0, node: 1)]
check(editor.eraseSelectedSegments() && paths().first?.nodes == Array(chain.nodes.suffix(2)),
      "Option Delete on one node removes its two surrounding segments")
session.undo()
session.selection = Set(chain.nodes.indices.map { NodeRef(path: 0, node: $0) })
check(editor.eraseSelectedSegments() && paths().isEmpty && session.currentLayer?.validShapeOrder == "C",
      "deleting every segment retains components")

reset(square)
editor.eraserDown(.zero, option: false)
session.selectGlyph(index: original.glyphIndex(named: "B")!)
editor.eraserUp(.zero)
check(session.font == before && !session.canUndo && editor.eraserGesture == nil, "switching glyph cancels stale erasure")
reset(square)
session.mutateCurrentLayer { layer in layer.selectionToBackground() }
session.editingBackground = true
erase(60, 0, option: true)
check(!paths()[0].closed && session.currentForegroundLayer?.paths == [square], "background erasure leaves foreground untouched")
session.undo()
check(paths() == [square], "undo background erasure")
