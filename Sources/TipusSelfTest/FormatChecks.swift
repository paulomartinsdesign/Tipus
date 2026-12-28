import CoreGraphics
import Foundation
import TipusCore

/// Folder where format checks leave their output for the Python validators.
let formatOutputURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("tipus-formats")

/// .glyphspackage, UFO and DesignSpace (P8).
func runFormatChecks() {
    section("Formatos (P8)")
    let fm = FileManager.default
    try? fm.removeItem(at: formatOutputURL)
    try? fm.createDirectory(at: formatOutputURL, withIntermediateDirectories: true)

    for url in fixtureFiles() {
        let name = url.deletingPathExtension().lastPathComponent
        guard let font = try? GlyphsFile.parse(url: url) else { continue }
        let package = formatOutputURL.appendingPathComponent("\(name).glyphspackage")
        do {
            try GlyphsFile.write(font, to: formatOutputURL.appendingPathComponent("\(name).glyphs"))
            try GlyphsPackage.write(font, to: package)
            try GlyphsPackage.write(font, to: package)   // overwriting an existing package
            let back = try GlyphsPackage.read(url: package)
            let files = try fm.contentsOfDirectory(atPath: package.appendingPathComponent("glyphs").path)
            check(GlyphsFile.serialize(back) == GlyphsFile.serialize(font) && files.count == font.glyphs.count,
                  "\(name).glyphspackage: \(files.count) arquivos .glyph, relido igual ao .glyphs")
        } catch {
            check(false, "\(name).glyphspackage: \(error.localizedDescription)")
        }
    }
    // UFO / DesignSpace: export, read back, compare master layers.
    for url in fixtureFiles() {
        let name = url.deletingPathExtension().lastPathComponent
        guard let font = try? GlyphsFile.parse(url: url) else { continue }
        do {
            let main = try FontFile.exportSources(font, to: formatOutputURL.appendingPathComponent("\(name)-ufo"))
            let back = try FontFile.read(url: main)
            let source = font.withSmartComponentsDecomposed()
            var differences: [String] = []
            for (m, master) in source.masters.enumerated() {
                guard back.masters.indices.contains(m) else { differences.append("master \(master.name)"); break }
                let id = back.masters[m].id
                if back.masters[m].axesValues != master.axesValues || back.masters[m].name != master.name
                    || back.masters[m].ascender != master.ascender || back.masters[m].xHeight != master.xHeight {
                    differences.append("master \(master.name)")
                }
                for glyph in source.glyphs {
                    guard let a = glyph.layers.first(where: { $0.layerId == master.id }),
                          let g = back.glyph(named: glyph.name), let b = g.layers.first(where: { $0.layerId == id }) else {
                        differences.append(glyph.name); continue
                    }
                    let nodes = { (l: Layer) in l.paths.map { p in [p.closed ? 1.0 : 0.0] + p.nodes.flatMap { [$0.x, $0.y] } } }
                    let types = { (l: Layer) in l.paths.map { $0.nodes.map(\.type) } }
                    let anchors = { (l: Layer) in l.anchors.map { [$0.x, $0.y] } }
                    let propagated = Layer(layerId: a.layerId, width: a.width)
                    if nodes(a) != nodes(b) || types(a) != types(b) || a.width != b.width
                        || a.components.map(\.ref) != b.components.map(\.ref)
                        || a.components.map(\.transform) != b.components.map(\.transform)
                        || anchors(withAnchors(source.propagatedAnchors(of: glyph, layer: a), propagated)) != anchors(b)
                        || g.unicode != glyph.unicode || g.export != glyph.export
                        || g.leftKerningGroup != glyph.leftKerningGroup || g.rightKerningGroup != glyph.rightKerningGroup {
                        differences.append("\(glyph.name)/\(master.name)")
                    }
                }
                if (source.kerning[master.id] ?? [:]) != (back.kerning[id] ?? [:]) { differences.append("kerning \(master.name)") }
                // Brace layers: same locations and outlines.
                for glyph in source.glyphs {
                    let braces = { (doc: FontDocument, g: Glyph, masterID: String) in
                        g.layers.filter { $0.associatedMasterId == masterID }
                            .compactMap { l in doc.braceLocation(of: l).map { (Array($0.prefix(doc.axes.count)), l.paths.flatMap { $0.nodes.flatMap { [$0.x, $0.y] } }) } }
                            .sorted { $0.0.lexicographicallyPrecedes($1.0) }
                    }
                    let a = braces(source, glyph, master.id)
                    let b = back.glyph(named: glyph.name).map { braces(back, $0, id) } ?? []
                    if a.map(\.0) != b.map(\.0) || a.map(\.1) != b.map(\.1) { differences.append("\(glyph.name) brace/\(master.name)") }
                }
            }
            let sameAxes = back.axes.map(\.tag) == source.axes.map(\.tag) || source.axes.isEmpty
            let sameInstances = source.masters.count == 1
                || back.instances.map(\.axesValues) == source.instances.filter(\.active).map(\.axesValues)
            check(differences.isEmpty && sameAxes && sameInstances && back.glyphs.map(\.name) == source.glyphs.map(\.name),
                  "\(name) → \(main.lastPathComponent) → de volta: masters, glifos, kerning e instâncias iguais"
                    + (differences.isEmpty ? "" : " (\(differences.prefix(6)))"))
        } catch {
            check(false, "\(name) UFO: \(error.localizedDescription)")
        }
    }
    // Quick Look pictures: ink in the bitmap, roughly where expected.
    if let font = try? GlyphsFile.parse(url: fixturesURL.appendingPathComponent("glyphsLib/GlyphsUnitTestSans3.glyphs")) {
        func ink(_ draw: (CGContext, CGSize) -> Void, _ size: CGSize) -> (total: Int, left: Int, right: Int) {
            let w = Int(size.width), h = Int(size.height)
            let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
            draw(ctx, size)
            let pixels = ctx.data!.bindMemory(to: UInt8.self, capacity: w * h)
            var total = 0, left = 0, right = 0
            for y in 0..<h { for x in 0..<w where pixels[y * w + x] < 128 { total += 1; if x < w / 2 { left += 1 } else { right += 1 } } }
            return (total, left, right)
        }
        let thumb = ink({ FontPreview.drawThumbnail(font, in: $0, size: $1) }, CGSize(width: 256, height: 256))
        var drawn = 0
        let overview = ink({ drawn = FontPreview.drawOverview(font, in: $0, size: $1) }, CGSize(width: 752, height: 400))
        check(thumb.total > 2000 && thumb.left > 0 && thumb.right > 0 && overview.total > 500
                && drawn == font.glyphs.filter(\.export).count,
              "Quick Look: miniatura \"Aa\" e grade com \(drawn) glifos desenhadas")
    }
    var previewFont = FontDocument(masters: [FontMaster(id: "m", name: "Regular")])
    var shape = Layer(layerId: "m", width: 200)
    shape.paths = [.rectangle(x0: 10, y0: 10, x1: 60, y1: 110)]
    var composite = Layer(layerId: "m", width: 220)
    composite.components = [Component(ref: "_part", transform: [1, 0, 0, 1, 30, 50])]
    let helper = Glyph(name: "_part", export: false, layers: [shape])
    let arabic = Glyph(name: "uni0627", unicode: 0x627, layers: [shape])
    let latinA = Glyph(name: "A", unicode: 0x41, layers: [composite])
    let latinN = Glyph(name: "n", unicode: 0x6E, layers: [shape])
    previewFont.glyphs = [helper, arabic, latinN, latinA]
    check(FontPreview.recentDocumentPath(previewFont)?.boundingBoxOfPath == CGRect(x: 40, y: 10, width: 240, height: 150),
          "miniatura recente prefere An na ordem de leitura e decompõe componentes")
    let emptyA = Glyph(name: "A", unicode: 0x41, layers: [Layer(layerId: "m")])
    let notdef = Glyph(name: ".notdef", layers: [composite])
    previewFont.glyphs = [notdef, helper, emptyA, arabic]
    check(FontPreview.recentDocumentPath(previewFont)?.boundingBoxOfPath == CGRect(x: 10, y: 10, width: 50, height: 100),
          "miniatura sem desenho latino usa a letra árabe e ignora .notdef e glifos auxiliares")
    previewFont.glyphs = [notdef, helper, emptyA]
    check(FontPreview.recentDocumentPath(previewFont) == nil, "fonte sem glifo exportável desenhado mantém o ícone de documento")
    var used: Set<String> = []
    let names = ["A", "a", ".notdef", "a/b", "AE", "Ae"].map { GlyphsPackage.fileName(for: $0, used: &used) }
    check(names == ["A_", "a", "_notdef", "a_b", "A_E_", "A_e"], "nomes de arquivo de glifo seguros: \(names)")
    print("  saída para validação: \(formatOutputURL.path)")
}

private func withAnchors(_ anchors: [Anchor], _ layer: Layer) -> Layer {
    var l = layer
    l.anchors = anchors
    return l
}
