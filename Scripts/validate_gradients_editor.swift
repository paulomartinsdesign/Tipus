import AppKit
@testable import Tipus
import TipusCore

let _ = NSApplication.shared
func verify(_ condition: Bool, _ message: String) {
    guard condition else { print("FAILED", message); exit(1) }
    print("pass", message)
}

func render(_ font: FontDocument, _ name: String, palette: Int = 0) -> CGContext {
    let context = CGContext(data: nil, width: 600, height: 700, bitsPerComponent: 8, bytesPerRow: 2400,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let clip = context.boundingBoxOfClipPath
    let ok = GlyphPathBuilder.drawColors(for: font.glyph(named: name)!, font: font, masterID: font.masters[0].id,
                                         paletteIndex: palette, in: context, fallback: CGColor(gray: 0, alpha: 1))
    verify(ok && context.boundingBoxOfClipPath == clip, "render \(name) and restore clip")
    return context
}

func pixel(_ bitmap: CGContext, _ x: Int, _ y: Int) -> [UInt8] {
    // Device memory is top-down, glyph coordinates are bottom-up.
    let start = (bitmap.height - 1 - y) * bitmap.bytesPerRow + 4 * x
    return Array(UnsafeBufferPointer(start: bitmap.data!.assumingMemoryBound(to: UInt8.self) + start, count: 4))
}
let root = URL(fileURLWithPath: "Fixtures/Color")
let font = try GlyphsFile.parse(url: root.appendingPathComponent("Gradients.glyphs"))
let linear = render(font, "A")
let lower = pixel(linear, 53, 4), upper = pixel(linear, 544, 695)
verify(lower[0] > 235 && lower[2] < 95 && upper[2] > 235 && upper[0] < 40, "linear direction and endpoint colors")
verify(pixel(linear, 300, 350) == [248, 248, 248, 255], "solid above gradient")
verify(pixel(linear, 20, 200) == [0, 0, 0, 0], "outside gradient mask")
verify((177...185).contains(pixel(linear, 150, 325)[3]), "intermediate stop alpha")
let radial = render(font, "B")
let center = pixel(radial, 300, 350)
verify(center[0] > 245 && center[2] < 87 && pixel(radial, 53, 4)[2] > 235, "radial gradient and far corner")
verify(pixel(radial, 400, 350) == pixel(radial, 300, 450), "radial symmetry")
let instance = try font.instanceFont(Instance(name: "Regular"))
let preview = render(instance.font, "A")
verify(instance.problems.isEmpty && pixel(preview, 53, 4) == lower, "active instance retains color layers")
let legacy = try GlyphsFile.parse(url: root.appendingPathComponent("ColorPalettes.glyphs"))
let red = render(legacy, "A"), green = render(legacy, "A", palette: 1)
verify(pixel(red, 53, 4) == [255, 0, 0, 255] && pixel(green, 53, 4) == [0, 128, 0, 255], "v0 palette selection")

var composite = font
func addColorReference(_ name: String, _ refs: [Component]) {
    var color = Layer(layerId: name + ".color")
    color.extra["attr"] = .dict(["color": .number("1")])
    color.associatedMasterId = "m01"
    color.components = refs
    composite.glyphs.append(Glyph(name: name, layers: [Layer(layerId: "m01"), color]))
}
addColorReference("C", [Component(ref: "A", transform: [1, 0, 0, 1, 20, 25])])
addColorReference("D", [Component(ref: "C", transform: [-1, 0, 0, 1, 600, 0])])
addColorReference("E", [Component(ref: "B", transform: [0.5, 0, 0, 0.75, 50, 10])])
addColorReference("F", [Component(ref: "A"), Component(ref: "B")])
let moved = render(composite, "C"), mirrored = render(composite, "D")
// CoreGraphics dithers the gradient in device space. Moving one glyph
// can change a channel by a single 8-bit step even at identical source points.
func sameColors(_ a: [UInt8], _ b: [UInt8]) -> Bool {
    zip(a, b).allSatisfy { abs(Int($0) - Int($1)) <= 1 }
}
let samples = [(53, 4), (75, 630), (150, 325), (300, 350), (432, 235), (538, 657)]
verify(samples.allSatisfy { x, y in sameColors(pixel(moved, x + 20, y + 25), pixel(linear, x, y)) }
       && pixel(moved, 53, 4)[3] == 0, "component translates outline and gradient together")
verify(samples.allSatisfy { x, y in sameColors(pixel(mirrored, 579 - x, y + 25), pixel(linear, x, y)) }
       && pixel(mirrored, 53, 4)[3] == 0, "nested component mirrors its child's translation")
let scaled = render(composite, "E"), stacked = render(composite, "F")
verify(pixel(scaled, 200, 272)[0] > 245 && pixel(scaled, 79, 15)[2] > 223, "nonuniform scale moves both radial center and extent")
func sourceOver(_ top: [UInt8], _ bottom: [UInt8]) -> [UInt8] {
    zip(top, bottom).map { t, b in
        UInt8(clamping: Int(t) + (Int(b) * (255 - Int(top[3])) + 127) / 255)
    }
}
verify(samples.allSatisfy { x, y in
    sameColors(pixel(stacked, x, y), sourceOver(pixel(radial, x, y), pixel(linear, x, y)))
}, "last component paints above the first including partially transparent stops")
let editable = try composite.instanceFont(Instance(name: "Regular"))
let transformed = render(editable.font, "D")
verify(editable.problems.isEmpty && pixel(transformed, 526, 29) == pixel(mirrored, 526, 29), "instance retains the nested color component")
let before = mirrored.ctm
let current = composite.glyph(named: "D")!
let painted = GlyphPathBuilder.drawPaints(for: current, layer: current.layers[1], font: composite, masterID: "m01",
                                          in: mirrored, fallback: CGColor(gray: 0, alpha: 1))
verify(painted && mirrored.ctm == before, "active color layer draws even with a blank monochrome master and restores the transform")

// Drive the editor controls and the same undoable operations used by the menu.
var monochrome = font
monochrome.glyphs[0].layers.removeLast()
monochrome.glyphs[0].layers[0].paths.append(font.glyphs[0].layers[1].paths[1])
let session = FontSession(font: monochrome)
let original = session.font
try session.createColorLayer()
let id = session.currentLayerID!
let created = session.currentLayer!
verify(created.isPaintLayer && created.associatedMasterId == "m01" && created.paths.count == 2
       && session.font.glyphs[0].layers[0] == original.glyphs[0].layers[0], "creating a paint layer leaves the master untouched")
session.undo()
verify(session.currentLayerID == nil && session.font == original, "undo creation returns to the master")
session.redo()
session.selectLayer(id: id)
session.selection = [NodeRef(path: 0, node: 0)]
let control = ColorFillEditor(ColorFill(path: created.paths[0])!)
func send(_ control: NSControl) { control.sendAction(control.action, to: control.target) }
control.kind.selectItem(at: 1)
send(control.kind)
control.well.color = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
control.alpha.doubleValue = 180
send(control.alpha)
send(control.insert)
control.position.doubleValue = 0.375
send(control.position)
control.coordinates[2].stringValue = "0,75"
let changed = try control.result()
verify(changed.stops.count == 3 && changed.stops[1].offset == 0.375 && changed.end.x == 0.75
       && changed.stops[0].color == PaletteColor(red: 255, green: 0, blue: 0, alpha: 180),
       "insert a stop, edit opacity, choose a color and enter fractional coordinates")
let beforePreview = session.font
control.configurePreview(font: session.font, glyph: session.currentGlyph!, master: "m01", layer: created, paths: [0])
let proof = CGContext(data: nil, width: 600, height: 700, bitsPerComponent: 8, bytesPerRow: 2400,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
let proofCTM = proof.ctm
let rendered = control.preview.sample?(proof, CGRect(x: 0, y: 0, width: 600, height: 700))
verify(rendered == true && pixel(proof, 53, 4)[0] > 160 && pixel(proof, 53, 4)[3] < 190
       && proof.ctm == proofCTM && session.font == beforePreview, "live preview uses current controls without changing the document")
let grid = NSGridView(views: control.rows.map { [NSTextField(labelWithString: $0.0), $0.1] })
verify(grid.fittingSize.width > 200 && grid.fittingSize.width < 440 && grid.fittingSize.height < 510,
       "color controls fit the native dialog")
try session.changeColorFill(changed)
let paintedLayer = session.currentLayer!
verify(paintedLayer.paths[1] == created.paths[1] && ColorFill(path: paintedLayer.paths[0]) == changed,
       "only selected paths receive the gradient")
session.undo()
verify(session.currentLayer == created, "undo fill")
session.redo()
verify(session.currentLayer == paintedLayer, "redo fill")
let after = session.font
var invalid = changed
invalid.end = invalid.start
let rejected: Void? = try? session.changeColorFill(invalid)
verify(rejected == nil && session.font == after, "invalid gradient leaves the layer untouched")
send(control.remove)
control.kind.selectItem(at: 2)
send(control.kind)
control.coordinates[0].stringValue = "0.5"
control.coordinates[1].stringValue = "0.5"
let circle = try control.result()
session.selection = [NodeRef(path: 1, node: 0)]
try session.changeColorFill(circle)
verify(circle.stops.count == 2 && circle.kind == .radial && session.currentLayer?.paths[0] == paintedLayer.paths[0],
       "radial gradient with two stops on a separate contour")
let source = session.font
let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: output) }
for ext in ["glyphs", "glyphspackage"] {
    let destination = output.appendingPathComponent("Layer." + ext)
    try FontFile.write(source, to: destination)
    let saved = try FontFile.read(url: destination)
    let paths = saved.glyphs[0].layers[1].paths
    verify(ColorFill(path: paths[0]) == changed && ColorFill(path: paths[1]) == circle,
           "editable gradient definitions survive saving and reopening \(ext)")
    let data = try TTFExporter.data(for: saved)
    verify(data.range(of: Data("COLR".utf8)) != nil, "edited layers compile to COLR from \(ext)")
}
let locked = FontSession(font: legacy)
let blocked: Void? = try? locked.createColorLayer()
verify(blocked == nil && locked.font == legacy, "avoid mixing v0 and v1 in one base glyph")
let multiStop = ColorFill(path: font.glyphs[0].layers[1].paths[0])!
let retained = try ColorFillEditor(multiStop).result()
verify(retained == multiStop, "opening a multistop gradient retains translucent intermediate stops")
