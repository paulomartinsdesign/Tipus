import AppKit
import TipusCore

/// External artwork is read only on Paste. Our own clip keeps its original
/// coordinates, components, anchors and node metadata.
enum VectorPaste {
    static let maxBytes = 32 * 1024 * 1024
    static let maxNodes = 50_000

    static func native(from board: NSPasteboard) -> LayerClip? {
        let types = board.types ?? []
        for name in [LayerClip.pasteboardType, LayerClip.legacyPasteboardType] {
            let type = NSPasteboard.PasteboardType(name)
            if types.contains(type), let bytes = board.data(forType: type),
               let clip = LayerClip.from(bytes), !clip.isEmpty { return clip }
        }
        return nil
    }

    static func external(from board: NSPasteboard) -> LayerClip? {
        let types = board.types ?? []
        for type in [NSPasteboard.PasteboardType.pdf, .init("Apple PDF pasteboard type")] where types.contains(type) {
            if let data = board.data(forType: type), data.count <= maxBytes,
               let clip = makeClip(PDFOutlineReader.read(data)) { return clip }
        }
        // Illustrator's "Include SVG Code" can supply plain XML text
        // instead of a dedicated SVG pasteboard item.
        for type in [NSPasteboard.PasteboardType("public.svg-image"), .init("image/svg+xml"), .string]
        where types.contains(type) {
            if let data = board.data(forType: type), let clip = makeClip(SVGArtwork.read(data)) { return clip }
        }
        return nil
    }

    /// Align the ink, not the artboard or the off-curve handles. Apply a
    /// single translation to every object to keep spacing and scale intact.
    static func makeClip(_ paths: [OutlinePath]) -> LayerClip? {
        guard !paths.isEmpty else { return nil }
        var layer = Layer(layerId: "paste")
        layer.paths = paths
        guard let ink = FontDocument().outlineBounds(of: layer), ink.width > 0 || ink.height > 0 else { return nil }
        var clip = LayerClip(paths: paths)
        for p in paths.indices {
            let nodes = paths[p].nodes
            for i in nodes.indices {
                let b = nodes[i]
                guard abs(b.x) <= 10_000_000, abs(b.y) <= 10_000_000 else { return nil }
                var node = b
                node.x -= ink.minX
                node.y -= ink.minY
                if b.type.isOnCurve, paths[p].closed || (i > 0 && i + 1 < nodes.count) {
                    let a = nodes[(i + nodes.count - 1) % nodes.count], c = nodes[(i + 1) % nodes.count]
                    let dx = b.x - a.x, dy = b.y - a.y, ex = c.x - b.x, ey = c.y - b.y
                    let dot = dx * ex + dy * ey
                    node.smooth = (a.type == .offcurve || c.type == .offcurve)
                        && dot > 0 && abs(dx * ey - dy * ex) <= 0.01 * dot
                }
                clip.paths[p].nodes[i] = node
            }
        }
        return clip
    }
}

/// Illustrator supplies PDF on the macOS pasteboard. Scan graphics operators
/// rather than rendering an image. Clip-only paths, text and bitmaps produce
/// no outlines. Forms carry their own resources, matrix and graphics state.
private final class PDFOutlineReader {
    private struct State {
        var transform = CGAffineTransform.identity
        var stack: [CGAffineTransform] = []
        var path = CGMutablePath()
    }

    private var state = State()
    private var result: [OutlinePath] = []
    private var budget = VectorPaste.maxNodes
    private var forms = 512
    private var depth = 0
    private var failed = false
    private let table: CGPDFOperatorTableRef

    static func read(_ bytes: Data) -> [OutlinePath] {
        guard bytes.starts(with: "%PDF-".utf8), let provider = CGDataProvider(data: bytes as CFData),
              let pdf = CGPDFDocument(provider), pdf.isUnlocked, let page = pdf.page(at: 1),
              let operators = CGPDFOperatorTableCreate() else { return [] }
        defer { CGPDFOperatorTableRelease(operators) }
        let reader = PDFOutlineReader(table: operators)
        let stream = CGPDFContentStreamCreateWithPage(page)
        defer { CGPDFContentStreamRelease(stream) }
        let angle = -CGFloat(page.rotationAngle) * .pi / 180
        reader.state.transform = CGAffineTransform(rotationAngle: angle)
        reader.scan(stream)
        return reader.failed ? [] : reader.result
    }

    private static func owner(_ info: UnsafeMutableRawPointer?) -> PDFOutlineReader {
        Unmanaged<PDFOutlineReader>.fromOpaque(info!).takeUnretainedValue()
    }

    private init(table: CGPDFOperatorTableRef) {
        self.table = table
        CGPDFOperatorTableSetCallback(table, "q") { _, info in PDFOutlineReader.owner(info).save() }
        CGPDFOperatorTableSetCallback(table, "Q") { _, info in PDFOutlineReader.owner(info).restore() }
        CGPDFOperatorTableSetCallback(table, "cm") { s, info in PDFOutlineReader.owner(info).matrix(s) }
        CGPDFOperatorTableSetCallback(table, "Do") { s, info in PDFOutlineReader.owner(info).form(s) }
        CGPDFOperatorTableSetCallback(table, "m") { s, info in PDFOutlineReader.owner(info).move(s) }
        CGPDFOperatorTableSetCallback(table, "l") { s, info in PDFOutlineReader.owner(info).line(s) }
        CGPDFOperatorTableSetCallback(table, "c") { s, info in PDFOutlineReader.owner(info).curve(s, kind: .full) }
        CGPDFOperatorTableSetCallback(table, "v") { s, info in PDFOutlineReader.owner(info).curve(s, kind: .fromStart) }
        CGPDFOperatorTableSetCallback(table, "y") { s, info in PDFOutlineReader.owner(info).curve(s, kind: .toEnd) }
        CGPDFOperatorTableSetCallback(table, "re") { s, info in PDFOutlineReader.owner(info).rectangle(s) }
        CGPDFOperatorTableSetCallback(table, "h") { _, info in PDFOutlineReader.owner(info).state.path.closeSubpath() }
        CGPDFOperatorTableSetCallback(table, "n") { _, info in PDFOutlineReader.owner(info).state.path = CGMutablePath() }
        for op in ["f", "F", "B", "b"] {
            CGPDFOperatorTableSetCallback(table, op) { _, info in PDFOutlineReader.owner(info).paint(fill: true) }
        }
        for op in ["f*", "B*", "b*"] {
            CGPDFOperatorTableSetCallback(table, op) { _, info in PDFOutlineReader.owner(info).paint(fill: true, evenOdd: true) }
        }
        CGPDFOperatorTableSetCallback(table, "S") { _, info in PDFOutlineReader.owner(info).paint(fill: false) }
        CGPDFOperatorTableSetCallback(table, "s") { _, info in
            PDFOutlineReader.owner(info).state.path.closeSubpath()
            PDFOutlineReader.owner(info).paint(fill: false)
        }
    }

    private func scan(_ stream: CGPDFContentStreamRef) {
        let scanner = CGPDFScannerCreate(stream, table, Unmanaged.passUnretained(self).toOpaque())
        defer { CGPDFScannerRelease(scanner) }
        if !CGPDFScannerScan(scanner) || !state.stack.isEmpty { failed = true }
    }

    private func take(_ n: Int) -> Bool {
        budget -= n
        if budget < 0 { failed = true }
        return !failed
    }

    private func save() {
        guard !failed, state.stack.count < 128 else { failed = true; return }
        state.stack.append(state.transform)
    }

    private func restore() {
        guard let previous = state.stack.popLast() else { failed = true; return }
        state.transform = previous
    }

    private func number(_ scanner: CGPDFScannerRef) -> CGFloat {
        var value: CGPDFReal = 0
        if !CGPDFScannerPopNumber(scanner, &value) || !value.isFinite { failed = true; return 0 }
        return value
    }

    private func matrix(_ scanner: CGPDFScannerRef) {
        let ty = number(scanner), tx = number(scanner), d = number(scanner)
        let c = number(scanner), b = number(scanner), a = number(scanner)
        let m = CGAffineTransform(a: a, b: b, c: c, d: d, tx: tx, ty: ty)
        state.transform = m.concatenating(state.transform)
    }

    private func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        let p = CGPoint(x: x, y: y).applying(state.transform)
        guard abs(p.x) <= 10_000_000, abs(p.y) <= 10_000_000 else { failed = true; return .zero }
        return p
    }

    private func popPoint(_ scanner: CGPDFScannerRef) -> CGPoint {
        let y = number(scanner)
        return point(number(scanner), y)
    }

    private func move(_ s: CGPDFScannerRef) {
        guard take(1) else { return }
        let p = popPoint(s)
        state.path.move(to: p)
    }

    private func line(_ s: CGPDFScannerRef) {
        guard take(1), !state.path.isEmpty else { failed = true; return }
        let p = popPoint(s)
        state.path.addLine(to: p)
    }

    private enum Curve { case full, fromStart, toEnd }

    private func curve(_ s: CGPDFScannerRef, kind: Curve) {
        guard take(3), !state.path.isEmpty else { failed = true; return }
        let end = popPoint(s), c2 = kind == .toEnd ? end : popPoint(s)
        let c1 = kind == .fromStart ? state.path.currentPoint : popPoint(s)
        state.path.addCurve(to: end, control1: c1, control2: c2)
    }

    private func rectangle(_ s: CGPDFScannerRef) {
        guard take(4) else { return }
        let h = number(s), w = number(s), y = number(s), x = number(s)
        let corners = [point(x, y), point(x + w, y), point(x + w, y + h), point(x, y + h)]
        state.path.addLines(between: corners)
        state.path.closeSubpath()
    }

    private func paint(fill: Bool, evenOdd: Bool = false) {
        let current = state.path
        state.path = CGMutablePath()
        guard !failed, !current.isEmpty else { return }
        var paths = Layer.outlines(from: current)
        if fill {
            for i in paths.indices where !paths[i].closed {
                paths[i].closed = true
                if let last = paths[i].nodes.last, paths[i].nodes.count > 1, last.point == paths[i].nodes[0].point {
                    paths[i].nodes[0].type = last.type
                    paths[i].nodes.removeLast()
                }
            }
        }
        if evenOdd, paths.count > 1 {
            guard paths.count <= 256, paths.reduce(0, { $0 + $1.nodes.count }) <= 4096 else { failed = true; return }
            var layer = Layer(layerId: "paste")
            layer.paths = paths
            layer.correctPathDirections()
            paths = layer.paths
        }
        result += paths
    }

    private func form(_ scanner: CGPDFScannerRef) {
        guard !failed else { return }
        var name: UnsafePointer<CChar>?
        let parent = CGPDFScannerGetContentStream(scanner)
        var stream: CGPDFStreamRef?, subtype: UnsafePointer<CChar>?
        guard CGPDFScannerPopName(scanner, &name), let name,
              let resource = CGPDFContentStreamGetResource(parent, "XObject", name),
              CGPDFObjectGetValue(resource, .stream, &stream), let stream,
              let dict = CGPDFStreamGetDictionary(stream),
              CGPDFDictionaryGetName(dict, "Subtype", &subtype), let subtype,
              String(cString: subtype) == "Form" else { return }
        guard depth < 12, forms > 0 else { failed = true; return }
        let saved = state
        state = State(transform: saved.transform)
        forms -= 1
        depth += 1
        defer { state = saved; depth -= 1 }
        var array: CGPDFArrayRef?
        if CGPDFDictionaryGetArray(dict, "Matrix", &array), let array {
            var m = [CGPDFReal](repeating: 0, count: 6)
            for i in m.indices {
                guard CGPDFArrayGetNumber(array, i, &m[i]), m[i].isFinite else { failed = true; return }
            }
            let local = CGAffineTransform(a: m[0], b: m[1], c: m[2], d: m[3], tx: m[4], ty: m[5])
            state.transform = local.concatenating(saved.transform)
        }
        var resources: CGPDFDictionaryRef?
        CGPDFDictionaryGetDictionary(dict, "Resources", &resources)
        let child = CGPDFContentStreamCreateWithStream(stream, resources ?? dict, parent)
        defer { CGPDFContentStreamRelease(child) }
        scan(child)
    }
}

/// Use the system vector renderer for SVG syntax, viewBox, transforms and arcs.
/// Drawing to a PDF context retains curves. No pixel tracing, file access or
/// embedded images: accept only standalone, static SVG geometry.
private final class SVGArtwork: NSObject, XMLParserDelegate {
    private static let elements: Set<String> = [
        "svg", "g", "path", "circle", "ellipse", "line", "polyline", "polygon", "rect",
        "title", "desc", "defs", "style", "clipPath", "linearGradient", "radialGradient", "stop"
    ]
    private var depth = 0
    private var count = 0

    static func read(_ bytes: Data) -> [OutlinePath] {
        guard bytes.count <= 4 * 1024 * 1024, let source = String(data: bytes, encoding: .utf8),
              source.contains("<svg"), !source.contains("<!ENTITY"), !source.contains("<!DOCTYPE"),
              !source.contains("<?xml-stylesheet"), !source.contains("\\"), !source.contains("@"),
              !source.contains("&#"), !source.lowercased().contains("url(") else { return [] }
        let parser = XMLParser(data: bytes)
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        let validator = SVGArtwork()
        parser.delegate = validator
        guard parser.parse(), validator.depth == 0, validator.count > 0,
              let image = NSImage(data: bytes), image.size.width > 0, image.size.height > 0,
              image.size.width <= 100_000, image.size.height <= 100_000 else { return [] }
        let output = NSMutableData()
        var page = CGRect(origin: .zero, size: image.size)
        guard let consumer = CGDataConsumer(data: output),
              let context = CGContext(consumer: consumer, mediaBox: &page, nil) else { return [] }
        context.beginPDFPage(nil)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        image.draw(in: page, from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        context.endPDFPage()
        context.closePDF()
        guard output.length <= VectorPaste.maxBytes else { return [] }
        return PDFOutlineReader.read(output as Data)
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        guard depth < 64, count < 10_000, depth > 0 || name == "svg", Self.elements.contains(name) else {
            return parser.abortParsing()
        }
        for key in attributes.keys {
            guard !key.lowercased().hasSuffix("href"), !key.lowercased().hasPrefix("on") else {
                return parser.abortParsing()
            }
        }
        count += 1
        depth += 1
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        depth -= 1
    }
}
