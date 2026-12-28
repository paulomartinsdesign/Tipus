import AppKit
@testable import Tipus
import TipusCore

let _ = NSApplication.shared
NSApp.appearance = NSAppearance(named: .aqua)

func verify(_ condition: Bool, _ message: String) {
    guard condition else { print("FAILED", message); exit(1) }
    print("pass", message)
}

let original = SampleFont.make()
let session = FontSession(font: original)
let controller = MainWindowController(session: session)
controller.openGlyphInEditor(original.glyphIndex(named: "D")!)
controller.editor.tool = .select
controller.editor.glyphDidChange()
let joint = NodeRef(path: 0, node: 5)
func nodes() -> [Node] { session.currentLayer!.paths[0].nodes }

/// Draw the real editor at a fixed size, independently of window size and display scale.
func render(_ name: String, zoom: CGFloat = 1, metrics: Bool = false) -> CGContext {
    let view = EditorView(session: session)
    view.frame = NSRect(x: 0, y: 0, width: 720, height: 864)
    view.scale = zoom
    view.origin = CGPoint(x: 60, y: 80)
    view.showMetrics = metrics
    let bitmap = CGContext(data: nil, width: 720, height: 864, bitsPerComponent: 8, bytesPerRow: 720 * 4,
                           space: CGColorSpace(name: CGColorSpace.sRGB)!,
                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: false)
    view.draw(view.bounds)
    NSGraphicsContext.restoreGraphicsState()
    if let output = ProcessInfo.processInfo.environment["TIPUS_NODE_SAMPLES"] {
        let file = URL(fileURLWithPath: output, isDirectory: true).appendingPathComponent(name + ".png")
        let rep = NSBitmapImageRep(cgImage: bitmap.makeImage()!)
        try! rep.representation(using: .png, properties: [:])!.write(to: file)
    }
    return bitmap
}

func rgb(_ bitmap: CGContext, _ x: Int, _ y: Int) -> [Int] {
    let offset = (bitmap.height - 1 - y) * bitmap.bytesPerRow + x * 4
    let bytes = bitmap.data!.assumingMemoryBound(to: UInt8.self)
    return (0..<3).map { Int(bytes[offset + $0]) }
}

let idle = render("D")
_ = render("Canvas", metrics: true)

// Check the midpoints of the two former control-to-control diagonals, and
// the real arms. Coordinates below include the viewport origin.
func darkest(_ bitmap: CGContext, _ x: Int, _ y: Int) -> Int {
    (-1...1).flatMap { dx in (-1...1).map { dy in rgb(bitmap, x + dx, y + dy)[0] } }.min()!
}
verify(darkest(idle, 520, 150) > 250 && darkest(idle, 450, 235) > 250,
       "D has no diagonal between control handles, outer or inner")
verify(darkest(idle, 580, 320) < 245 && darkest(idle, 420, 80) < 245,
       "each control still has its arm to its own on-curve point")
verify(darkest(idle, 180, 385) > 250 && !controller.editor.showFill, "plain drawings start unfilled")
func stemInk(_ image: CGContext, at x: Int) -> Double {
    ((x - 3)...(x + 3)).reduce(0.0) { $0 + Double(255 - rgb(image, $1, 205)[0]) / 255 }
}
let smaller = render("Half", zoom: 0.5)
let width = stemInk(idle, at: 140)
verify(width > 0.45 && width < 0.85 && abs(width - stemInk(smaller, at: 100)) < 0.05,
       "thin outline keeps its screen weight at two zoom levels")
let editor = controller.editor!
editor.showFill = true
verify(editor.showFill, "manual fill remains available")
editor.showFill = false
editor.tool = .text
verify(editor.showFill, "text keeps its own fill")
editor.tool = .select
verify(!editor.showFill, "returning to drawing restores the outline preference")

let before = session.currentLayer!
let initialNodes = nodes()
controller.clickInEditor(x: 520, y: 350)
verify(session.selection == [joint] && !session.canUndo && nodes()[5].smooth, "single click only selects")
let smoothView = render("Suave", metrics: true)
let green = rgb(smoothView, 580, 430)
verify(green[1] > green[0] + 50 && green[1] > green[2] + 30, "selected smooth join is green")

// The same gesture as the recording: free the upper control, move it, then
// rejoin it to the untouched vertical handle.
controller.clickInEditor(x: 520, y: 350, double: true)
var expected = before
expected.paths[0].nodes[5].smooth = false
verify(session.currentLayer == expected && session.selection == [joint], "double click changes only the join")
let cornerView = render("Canto", metrics: true)
let blue = rgb(cornerView, 580, 430)
verify(blue[2] > blue[1] + 50 && blue[2] > blue[0] + 70, "selected corner is blue")
// Sample inside the four corners of the filled square, away from its white outline.
let corners = [(577, 427), (577, 432), (582, 427), (582, 432)]
verify(corners.allSatisfy { x, y in rgb(smoothView, x, y)[0] > rgb(cornerView, x, y)[0] + 30 },
       "corner is square and smooth join is round")
session.undo()
verify(session.currentLayer == before && !session.canUndo, "one undo restores the original join")
session.redo()
verify(session.currentLayer == expected, "redo restores the independent corner")
controller.dragInEditor(from: CGPoint(x: 520, y: 560), to: CGPoint(x: 640, y: 440))
expected.paths[0].nodes[4].x = 640
expected.paths[0].nodes[4].y = 440
verify(session.currentLayer == expected, "dragging the upper handle leaves the lower handle and node fixed")
_ = render("CantoLivre", metrics: true)
func reopened() throws -> OutlinePath {
    let doc = try GlyphsFile.parse(data: Data(GlyphsFile.serialize(session.font).utf8))
    return doc.glyph(named: "D")!.layers[0].paths[0]
}
let freeCopy = try reopened()
verify(!freeCopy.nodes[5].smooth && freeCopy.nodes[5].type == .curve && freeCopy.nodes[4].x == 640,
       "a cubic corner survives save and reload")
controller.clickInEditor(x: 520, y: 350, double: true)
let joined = nodes()
verify(joined[5] == initialNodes[5] && joined[6] == initialNodes[6] && joined[4].x == 520 && joined[4].y == 500,
       "rejoining respects the vertical tangent and unequal lengths 150 and 210")
session.undo()
verify(session.currentLayer == expected, "undo restores both free tangents")
session.redo()
controller.dragInEditor(from: CGPoint(x: 520, y: 500), to: CGPoint(x: 430, y: 470))
let moved = nodes()
verify(moved[4].x == 430 && moved[4].y == 470 && moved[5] == joined[5]
       && abs(moved[6].x - 646) < 0.001 && abs(moved[6].y - 182) < 0.001,
       "smooth drag rotates the opposite handle without changing its length")
_ = render("SuaveLigado", metrics: true)
let smoothCopy = try reopened()
verify(smoothCopy.nodes[5].smooth && smoothCopy.nodes[5].type == .curve, "smooth flag survives save and reload")
session.undo()
verify(nodes() == joined, "all drag steps form one undo entry")
session.undo()
session.undo()
session.undo()
verify(session.currentLayer == before && !session.canUndo, "the complete gesture sequence is reversible")

controller.clickInEditor(x: 520, y: 560, double: true)
verify(!session.canUndo && session.currentLayer == before, "double click on a control does not toggle a join")
controller.clickInEditor(x: 120, y: 350, double: true)
let whole = Set(initialNodes.indices.map { NodeRef(path: 0, node: $0) })
verify(session.selection == whole && !session.canUndo, "double click inside still selects a contour")
controller.clickInEditor(x: 520, y: 350, double: true)
verify(session.selection == [joint] && !nodes()[5].smooth, "whole-path selection narrows to the clicked node")
let menu = NSMenuItem(title: "Tornar suave", action: nil, keyEquivalent: "")
menu.tag = 1
editor.toggleSmoothItem(menu)
verify(nodes() == initialNodes, "context menu and mouse share the same join operation")
var renamed: Int?
editor.onRenameAnchor = { renamed = $0 }
editor.scale = 0.25
controller.clickInEditor(x: 280, y: 700, double: true)
verify(renamed == nil && nodes()[2].smooth && nodes()[2].type == .line,
       "at 25 percent zoom the node wins a click five points away from the top anchor")
session.undo()
let top = before.anchors.firstIndex(where: { $0.name == "top" })!
controller.clickInEditor(x: before.anchors[top].x, y: before.anchors[top].y, double: true)
verify(renamed == top && session.currentLayer == before, "double click on an anchor still renames it")
try session.createColorLayer()
verify(editor.showFill, "color layers stay filled by default")
session.selectLayer(id: before.layerId)
verify(!editor.showFill, "returning from a color layer restores the outline view")

// Repeat the circle from the first part of the recording, including the
// seam between the last on-curve point and the first off-curve point.
let circle = OutlinePath.ellipse(x0: 100, y0: 51.5, x1: 751, y1: 702.5)
session.mutateCurrentLayer { layer in
    layer.paths = [circle]
    layer.width = 851
    layer.anchors = []
}
editor.scale = 1.25
controller.clickInEditor(x: 751, y: 377, double: true)
let arm = circle.nodes[3]
controller.dragInEditor(from: CGPoint(x: arm.x, y: arm.y), to: CGPoint(x: 900, y: 442))
let loose = nodes()
verify(!loose[2].smooth && loose[1] == circle.nodes[1] && loose[3].x == 900,
       "ellipse corner allows its upper arm to cross the original right edge independently")
controller.clickInEditor(x: 751, y: 377, double: true)
let aligned = nodes()
verify(aligned[2] == circle.nodes[2] && aligned[1] == circle.nodes[1] && aligned[3].x == 751
       && abs(aligned[3].y - 377 - hypot(loose[3].x - 751, loose[3].y - 377)) < 1e-7,
       "ellipse reuses the fixed vertical arm when restoring the smooth point")
let bottom = circle.nodes[11]
controller.clickInEditor(x: bottom.x, y: bottom.y, double: true)
let firstArm = circle.nodes[0]
controller.dragInEditor(from: CGPoint(x: firstArm.x, y: firstArm.y),
                        to: CGPoint(x: firstArm.x + 30, y: firstArm.y + 60))
verify(!nodes()[11].smooth && nodes()[10] == circle.nodes[10] && nodes()[0].y == firstArm.y + 60,
       "the first handle moves independently at the contour seam")
controller.clickInEditor(x: bottom.x, y: bottom.y, double: true)
verify(nodes()[11].smooth && nodes()[0].y == bottom.y && nodes()[10] == circle.nodes[10],
       "the last node can be rejoined horizontally to the first handle")

// A single click on the lower bowl of B selects its handles. Check the
// actual stroke between the endpoints, away from any control or node.
func blueStroke(_ image: CGContext, _ x: Double, _ y: Double, zoom: Double = 1) -> Bool {
    let px = 60 + Int((x * zoom).rounded()), py = 80 + Int((y * zoom).rounded())
    return (-1...1).contains { dx in
        (-1...1).contains { dy in
            let color = rgb(image, px + dx, py + dy)
            return color[2] - color[0] > 50
        }
    }
}

controller.openGlyphInEditor(original.glyphIndex(named: "B")!)
editor.glyphDidChange()
editor.tool = .select
editor.scale = 1
let sampleB = session.currentLayer!
controller.clickInEditor(x: 425, y: 112.5)
let bowl = render("CurvaB")
verify(session.selection == [NodeRef(path: 0, node: 12), NodeRef(path: 0, node: 13)] && session.currentLayer == sampleB,
       "single click on B keeps just the two controls selected without editing the letter")
verify(blueStroke(bowl, 465.625, 210.9375) && blueStroke(bowl, 425, 112.5) && blueStroke(bowl, 361.875, 32.8125),
       "blue stroke follows B's cubic at a quarter, halfway and three quarters")
verify(!blueStroke(bowl, 446, 396) && !blueStroke(bowl, 80, 350) && !blueStroke(bowl, 380, 150),
       "neighbouring curve, stem and straight chord stay unhighlighted")
let smallBowl = render("CurvaB-metade", zoom: 0.5)
verify(blueStroke(smallBowl, 425, 112.5, zoom: 0.5), "curve highlight follows the editor zoom")
controller.dragInEditor(from: CGPoint(x: 425, y: 112.5), to: CGPoint(x: 465, y: 112.5))
let pulled = render("CurvaB-arrastada")
verify(blueStroke(pulled, 455, 112.5) && !blueStroke(pulled, 425, 112.5),
       "the highlight follows the moved controls and leaves the former arc clear")
session.undo()
verify(session.currentLayer == sampleB, "one undo restores the curve")
controller.clickInEditor(x: 425, y: 112.5, double: true)
let entireB = render("ContornoB")
verify(blueStroke(entireB, 425, 112.5) && blueStroke(entireB, 446, 396) && blueStroke(entireB, 80, 350)
       && !blueStroke(entireB, 160, 540), "double click highlights the entire outer contour and leaves the counter alone")
controller.clickInEditor(x: 425, y: 112.5)
controller.clickInEditor(x: 400, y: 0, shift: true)
verify(session.selection.count == 1 && !blueStroke(render("AlcaB"), 425, 112.5),
       "selecting a lone control no longer highlights the whole curve")

// The same geometry can be stored with the two handles across the end
// of the node list, or as one open segment with no closing edge.
let outer = sampleB.paths[0].nodes
session.mutateCurrentLayer { layer in
    layer.paths[0].nodes = Array(outer[13...]) + Array(outer[..<13])
}
controller.clickInEditor(x: 425, y: 112.5)
verify(session.selection == [NodeRef(path: 0, node: 14), NodeRef(path: 0, node: 0)]
       && blueStroke(render("CurvaB-fechamento"), 425, 112.5),
       "a cubic spanning the contour seam is highlighted")
session.mutateCurrentLayer { layer in
    layer.paths = [OutlinePath(closed: false, nodes: Array(outer[11...14]))]
    layer.paths[0].nodes[0].type = .line
}
controller.clickInEditor(x: 425, y: 112.5)
let openArc = render("CurvaB-aberta")
verify(blueStroke(openArc, 425, 112.5) && !blueStroke(openArc, 380, 150), "open cubic stays open when highlighted")
