import AppKit
@testable import Tipus
import TipusCore

let _ = NSApplication.shared
func verify(_ condition: Bool, _ message: String) {
    guard condition else { print("FAILED", message); exit(1) }
    print("pass", message)
}

let regular = FontMaster(id: "r", name: "Text", ascender: 820, capHeight: 705,
                         descender: -210, xHeight: 505)
let heavy = FontMaster(id: "h", name: "Black", ascender: 870, capHeight: 732,
                       descender: -240, xHeight: 542)
var layer = Layer(layerId: "r", width: 600)
layer.paths = [
    .rectangle(x0: 20, y0: 100, x1: 80, y1: 200),
    .rectangle(x0: 100, y0: 225, x1: 130, y1: 280),
    .rectangle(x0: 460, y0: 20, x1: 480, y1: 180)
]
layer.anchors = [Anchor(name: "top", x: 25, y: 300)]
layer.components = [Component(ref: "part", transform: [0, 1, -1, 0, 300, 40])]
layer.background = LayerBackground(paths: [layer.paths[1]])
var bold = layer
bold.layerId = "h"
bold.width = 730
var part = Layer(layerId: "r", width: 300)
part.paths = [.rectangle(x0: 10, y0: 5, x1: 160, y1: 55)]
let font = FontDocument(familyName: "Alignment",
                        masters: [regular, heavy],
                        glyphs: [Glyph(name: "A", unicode: 65, layers: [layer, bold]),
                                 Glyph(name: "part", export: false, layers: [part])])
let session = FontSession(font: font)
let controller = MainWindowController(session: session)
controller.openGlyphInEditor(0)
controller.editor.tool = .select
let picker = controller.inspector.originPicker
verify(picker.reference.numberOfItems == 10 && picker.reference.indexOfSelectedItem == 0,
       "nine-position picker retained alongside metric presets")
let metric = NSMenuItem(title: "Alinhar", action: #selector(MainWindowController.alignToMetricAction(_:)), keyEquivalent: "")
verify(!controller.validateMenuItem(metric), "align to metric requires a selection")
func select(_ ids: [Int]) {
    session.selection = Set(ids.flatMap { p in layer.paths[p].nodes.indices.map { NodeRef(path: p, node: $0) } })
}
func moved(_ original: OutlinePath, _ after: OutlinePath, dx: Double, dy: Double) -> Bool {
    var expected = original
    for i in expected.nodes.indices { expected.nodes[i].x += dx; expected.nodes[i].y += dy }
    return expected == after
}
select([0, 1, 2])
verify(controller.validateMenuItem(metric), "align to metric enabled on paths")
controller.alignSelection(.left)
let left = session.currentLayer!
verify(left.paths[0] == layer.paths[0] && moved(layer.paths[1], left.paths[1], dx: -80, dy: 0)
       && moved(layer.paths[2], left.paths[2], dx: -440, dy: 0), "left alignment translates intact contours")
controller.alignSelection(.left)
session.undo()
verify(session.font == font, "a redundant alignment adds no undo step")
session.redo()
verify(session.currentLayer == left, "redo restores the alignment")
session.undo()
select([0, 1, 2])
controller.distributeSelection(horizontal: true)
let distributed = session.currentLayer!
verify(distributed.paths[0] == layer.paths[0] && distributed.paths[2] == layer.paths[2]
       && moved(layer.paths[1], distributed.paths[1], dx: 145, dy: 0), "distribution keeps outlines and outer centers fixed")
session.undo()
select([0])
session.selectedComponents = [0]
session.selectedAnchors = [0]
verify(controller.alignToMetric(.capHeight, edge: .top), "mixed alignment accepted")
let mixed = session.currentLayer!
verify(moved(layer.paths[0], mixed.paths[0], dx: 0, dy: 405)
       && mixed.paths[1] == layer.paths[1] && mixed.anchors[0].y == 705
       && mixed.components[0].transform == [0, 1, -1, 0, 300, 445] && !mixed.components[0].automaticAlignment,
       "nodes, anchor and rotated component move as a group")
session.undo()
verify(session.font == font, "undo restores the automatic state and the geometry together")
session.selection = []
session.selectedAnchors = []
session.selectedComponents = [0]
verify(controller.alignToMetric(.baseline, edge: .bottom)
       && session.currentLayer!.components[0].transform[5] == -10,
       "rotated outline aligns to baseline by its actual lower bound")
session.undo()
var locked = layer
locked.components[0].extra["locked"] = .number("1")
let before = locked
let boxes = [0: SelectionBox(minX: 245, minY: 50, maxX: 295, maxY: 200)]
let refused = !locked.alignToMetric(.ascender, master: regular, edge: .centerY,
                                     nodes: [(0, 0)], components: [0], anchors: [0], componentBounds: boxes)
verify(refused && before == locked, "a locked component prevents partial movement")
let stale = !locked.alignToMetric(.descender, master: regular, edge: .top,
                                  nodes: [(99, 0)], components: [], anchors: [0], componentBounds: [:])
verify(stale && locked == before, "invalid node references reject a mixed operation")

var curved = Layer(layerId: "r")
curved.paths = [OutlinePath(closed: true, nodes: [
    Node(x: 0, y: 0, type: .line), Node(x: 0, y: 400, type: .offcurve),
    Node(x: 100, y: 400, type: .offcurve), Node(x: 100, y: 0, type: .curve)
])]
let arch = curved.paths[0]
let refs = arch.nodes.indices.map { (0, $0) }
let aligned = curved.alignToMetric(.xHeight, master: regular, edge: .top, nodes: refs,
                                   components: [], anchors: [], componentBounds: [:])
verify(aligned && moved(arch, curved.paths[0], dx: 0, dy: 205),
       "align at cubic extremum 300 rather than handle height 400")
curved.paths[0] = arch
curved.align(.bottom, nodes: refs, components: [], anchors: [], componentBounds: [:])
verify(curved.paths[0] == arch, "single closed contour cannot collapse")
let partial = curved.alignToMetric(.halfXHeight, master: regular, edge: .centerY,
                                   nodes: [(0, 0), (0, 1)], components: [], anchors: [], componentBounds: [:])
verify(partial && curved.paths[0].nodes.map(\.y) == [252.5, 652.5, 400, 0],
       "selected tangent travels exactly once with its node")
var quadratic = Layer(layerId: "r")
quadratic.paths = [OutlinePath(closed: false, nodes: [
    Node(x: 10, y: 20, type: .line), Node(x: 90, y: 220, type: .offcurve),
    Node(x: 120, y: 20, type: .qcurve)
])]
let raised = quadratic.alignToMetric(.capHeight, master: regular, edge: .bottom,
                                     nodes: [(0, 0), (0, 2)], components: [], anchors: [], componentBounds: [:])
verify(raised && quadratic.paths[0].nodes.map(\.y) == [705, 905, 705],
       "a shared quadratic control point moves once for both endpoints")
picker.chooseMetric(.halfCapHeight)
verify(controller.transformationReference == CGPoint(x: 300, y: 352.5),
       "metric pivot uses the middle of the layer width and fractional half height")
session.selectMaster(id: "h")
verify(controller.transformationReference == CGPoint(x: 365, y: 366), "pivot recomputed after master change")
picker.chooseMetric(.layerCenter)
verify(controller.transformationReference == CGPoint(x: 365, y: 315), "layer center uses ascender and descender")
picker.freePoint = CGPoint(x: 14, y: -11)
verify(controller.transformationReference == picker.freePoint && picker.metric == nil,
       "free pivot replaces the metric")
picker.chooseMetric(.xHeight)
verify(picker.freePoint == nil && controller.transformationOrigin().1 == 542, "metric replaces the free pivot")
session.selectMaster(id: "r")
select([0])
controller.flipCurrentLayer(horizontal: false)
let flipped = session.currentLayer!.paths[0]
verify(flipped.reversed().nodes.map(\.y) == layer.paths[0].nodes.map { 1010 - $0.y }, "flip uses the selected master's metric")
session.undo()
session.editingBackground = true
select([0])
let shifted = controller.alignToMetric(.descender, edge: .bottom)
verify(shifted && session.currentForegroundLayer!.paths == layer.paths
       && moved(layer.paths[1], session.currentLayer!.paths[0], dx: 0, dy: -435),
       "alignment while editing the background leaves foreground paths alone")
session.undo()
verify(session.font == font, "background edit also undoes atomically")
