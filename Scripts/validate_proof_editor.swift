import AppKit
import TipusCore
import PDFKit
@testable import Tipus

let _ = NSApplication.shared
func verify(_ condition: Bool, _ message: String) {
    guard condition else { print("FAILED", message); exit(1) }
    print("pass", message)
}

@MainActor
func waitForPreview(_ sheet: FontProofSheet) -> PDFDocument {
    let limit = Date().addingTimeInterval(15)
    while sheet.preview.document == nil && Date() < limit {
        _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.03))
    }
    guard let document = sheet.preview.document else {
        print("FAILED", sheet.status.stringValue)
        exit(1)
    }
    return document
}

func thumbnail(_ font: FontDocument) -> (Bool, CGContext) {
    let context = CGContext(data: nil, width: 256, height: 256, bitsPerComponent: 8, bytesPerRow: 1024,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    return (FontPreview.drawThumbnail(font, in: context, size: CGSize(width: 256, height: 256)), context)
}

func colorInk(_ bitmap: CGContext) -> (red: Int, blue: Int, green: Int, overlap: Int) {
    let p = bitmap.data!.bindMemory(to: UInt8.self, capacity: bitmap.bytesPerRow * bitmap.height)
    var red = 0, blue = 0, green = 0, overlap = 0
    for y in 0..<bitmap.height {
        for x in 0..<bitmap.width {
            let i = y * bitmap.bytesPerRow + 4 * x
            let r = Int(p[i]), g = Int(p[i + 1]), b = Int(p[i + 2])
            if r > 95 && b > 95 && abs(r - b) < 25 && g < 25 { overlap += 1 }
            if r > max(g, b) + 50 { red += 1 }
            if b > max(r, g) + 50 { blue += 1 }
            if g > max(r, b) + 50 { green += 1 }
        }
    }
    return (red, blue, green, overlap)
}

func pageInk(_ data: Data) -> (red: Int, blue: Int, green: Int, overlap: Int) {
    let document = CGPDFDocument(CGDataProvider(data: data as CFData)!)!
    let bitmap = CGContext(data: nil, width: 595, height: 842, bitsPerComponent: 8, bytesPerRow: 2380,
                           space: CGColorSpace(name: CGColorSpace.sRGB)!,
                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    bitmap.drawPDFPage(document.page(at: 1)!)
    return colorInk(bitmap)
}

@MainActor
func checkProof() throws {
    let fixture = URL(fileURLWithPath: "Fixtures/Quantico/Quantico-Regular.glyphs")
    let source = try FontFile.read(url: fixture)
    let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: scratch) }
    let file = scratch.appendingPathComponent("Proof.pdf")
    let protected = scratch.appendingPathComponent("Protected.glyphspackage")
    try FileManager.default.createDirectory(at: protected, withIntermediateDirectories: true)

    let indices = ["B", "A"].compactMap { source.glyphIndex(named: $0) }
    let sheet = FontProofSheet(font: source, masterID: source.masters[0].id, palette: 0,
                               visible: indices, sources: [fixture, protected])
    defer { sheet.stop() }
    sheet.panel.contentView?.layoutSubtreeIfNeeded()
    verify(sheet.preview.bounds.width > 300 && sheet.preview.bounds.height > 300
           && sheet.saveButton.frame.width > 150 && sheet.scope.frame.width > 150
           && !sheet.saveButton.isHiddenOrHasHiddenAncestor && !sheet.scope.isHiddenOrHasHiddenAncestor,
           "proof has space for the PDF and controls")
    sheet.updateProof()
    verify(!sheet.saveButton.isEnabled && !sheet.printButton.isEnabled, "no stale proof while rendering")
    let filtered = waitForPreview(sheet)
    let letters = filtered.string ?? ""
    verify(letters.contains(ProductIdentity.name.uppercased()) &&
           filtered.documentAttributes?[PDFDocumentAttribute.creatorAttribute] as? String == ProductIdentity.name,
           "proof header and PDF creator use the display name")
    verify(letters.contains("U+0042") && letters.contains("U+0041") && !letters.contains("U+0043")
           && letters.range(of: "U+0042")!.lowerBound < letters.range(of: "U+0041")!.lowerBound,
           "filtered proof follows display order, including a reversed sort")
    verify(sheet.saveButton.isEnabled && sheet.printButton.isEnabled && sheet.printOperation() != nil,
           "print operation prepared locally without sending a job")
    try sheet.write(to: file)
    let saved = try Data(contentsOf: file)
    verify(saved == sheet.bytes && PDFDocument(data: saved)?.pageCount == 1,
           "saved vector proof uses the displayed bytes")
    let nested = protected.appendingPathComponent("Inside.pdf")
    let blocked: Void? = try? sheet.write(to: nested)
    verify(blocked == nil && !FileManager.default.fileExists(atPath: nested.path),
           "refuse to write inside a source package")
    sheet.scope.selectItem(at: 0)
    sheet.updateProof()
    sheet.scope.selectItem(at: 1)
    sheet.updateProof()
    sheet.scope.selectItem(at: 0)
    sheet.updateProof()
    let all = waitForPreview(sheet)
    verify(all.pageCount == 4 && all.page(at: 3)?.string?.contains("217") == true
           && all.page(at: 3)?.string?.contains("tilde.cap") == true, "latest request wins and includes the last glyph")
    sheet.preview.goToNextPage(nil)
    verify(sheet.preview.currentPage?.pageRef?.pageNumber == 2, "page navigation in the proof view")

    var font = try FontFile.read(url: URL(fileURLWithPath: "Fixtures/Color/ColorPalettes.glyphs"))
    let rgb = colorInk(thumbnail(font).1)
    verify(rgb.red > 100 && rgb.overlap > 100, "Finder thumbnail contains both palette fills")
    let originalPDF = try FontProof(font: font).pdf()
    let alternatePDF = try FontProof(font: font, palette: 1).pdf()
    let first = pageInk(originalPDF), second = pageInk(alternatePDF)
    verify(first.red > 50 && first.overlap > 50 && second.green > 50 && second.red == 0,
           "palette selection changes the actual PDF drawing")
    let gradientFont = try FontFile.read(url: URL(fileURLWithPath: "Fixtures/Color/Gradients.glyphs"))
    let (rendered, flatImage) = thumbnail(gradientFont)
    let gradient = colorInk(flatImage)
    let gradientProof = pageInk(try FontProof(font: gradientFont).pdf())
    verify(rendered && gradient.red > 100 && gradient.blue > 100 && gradientProof.red > 20 && gradientProof.blue > 20,
           "linear and radial artwork in both PDF and thumbnail")
    // Check our renderer independently of which installed provider Finder chooses.
    let package = scratch.appendingPathComponent("Gradients.glyphspackage")
    try FontFile.write(gradientFont, to: package)
    let (reopened, packedImage) = thumbnail(try FontFile.read(url: package))
    verify(reopened && memcmp(flatImage.data!, packedImage.data!, flatImage.bytesPerRow * flatImage.height) == 0,
           "native file and reopened package produce identical color thumbnails")
    font.glyphs[0].export = false
    let hidden = FontProofSheet(font: font, masterID: font.masters[0].id, palette: 1,
                                visible: [0], sources: [])
    defer { hidden.stop() }
    hidden.updateProof()
    verify(hidden.preview.document == nil && !hidden.saveButton.isEnabled && !hidden.printButton.isEnabled,
           "no blank print or export when all visible glyphs are disabled")
    hidden.include.state = .on
    hidden.updateProof()
    let explicit = waitForPreview(hidden)
    verify(explicit.string?.contains("SEM EXPORT.") == true && hidden.palettes.indexOfSelectedItem == 1,
           "optional inactive glyphs marked in the proof, palette taken from the editor")

    let m = FontMaster(id: "start", name: "Text")
    var mark = Layer(layerId: m.id, width: 0)
    mark.paths = [.rectangle(x0: -850, y0: 1050, x1: -800, y1: 1100)]
    var test = FontDocument(masters: [m])
    test.glyphs = [Glyph(name: "hidden", unicode: 0x41, export: false, layers: [mark]),
                   Glyph(name: "a", unicode: 0x61, layers: [Layer(layerId: m.id)]),
                   Glyph(name: ".notdef", layers: [mark])]
    verify(!thumbnail(test).0, "empty or private glyphs cannot create a blank thumbnail")
    test.glyphs.append(Glyph(name: "mark", layers: [mark]))
    let (ok, centered) = thumbnail(test)
    let px = centered.data!.assumingMemoryBound(to: UInt8.self)
    verify(ok && px[128 * centered.bytesPerRow + 4 * 128] < 50 && px[0] == 255,
           "zero-width mark with negative bearing centered by ink")
    test.glyphs = (0..<405).map { Glyph(name: "g\($0)", layers: [mark]) }
    let large = try FontProof(font: test)
    let sixPages = PDFDocument(data: try large.pdf(forPreview: true))!
    verify(sixPages.pageCount == 6 && sixPages.page(at: 5)?.string?.contains("g404") == true,
           "preview includes entries beyond the previous 400-glyph cutoff")
    let limit = FontProof.perPage * FontProof.previewPageLimit
    test.glyphs = (0...limit).map { Glyph(name: "g\($0)", layers: [mark]) }
    let oversized = try FontProof(font: test)
    let finder = PDFDocument(data: try oversized.pdf(forPreview: true))!
    let full = PDFDocument(data: try oversized.pdf())!
    verify(finder.pageCount == 32 && finder.page(at: 31)?.string?.contains("Prévia limitada") == true
           && full.pageCount == 33 && full.page(at: 32)?.string?.contains("g2304") == true,
           "bounded Finder preview announces its limit and full export includes the remaining page")
    test.glyphs = []
    let empty = try FontProof(font: test)
    let placeholder = PDFDocument(data: try empty.pdf(forPreview: true))
    verify((try? empty.pdf()) == nil && placeholder?.string?.contains("Nenhum glifo") == true,
           "empty Finder preview explains the empty repertoire")
    let masters = try FontFile.read(url: URL(fileURLWithPath: "Fixtures/glyphsLib/GlyphsUnitTestSans3.glyphs"))
    let styles = FontProofSheet(font: masters, masterID: masters.masters.last!.id, palette: 0,
                                visible: [0], sources: [])
    defer { styles.stop() }
    styles.updateProof()
    verify(waitForPreview(styles).string?.contains(masters.masters.last!.name) == true, "selected master on open")
    styles.masters.selectItem(at: 0)
    styles.updateProof()
    verify(waitForPreview(styles).string?.contains(masters.masters[0].name) == true, "changed master refreshed")
    verify((try? FontProof(font: masters, masterID: "absent")) == nil, "unknown master fails explicitly")
}

do { try MainActor.assumeIsolated { try checkProof() } }
catch { print("FAILED", error); exit(1) }
