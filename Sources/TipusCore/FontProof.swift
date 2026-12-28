import CoreGraphics
import CoreText
import Foundation

public enum FontProofError: Error, LocalizedError {
    case missingMaster, empty, generation, destination

    public var errorDescription: String? {
        switch self {
        case .missingMaster: return "O master escolhido não está disponível."
        case .empty: return "Não há glifos para esta prova. Confira o filtro e a opção de exportação dos glifos."
        case .generation: return "Não foi possível gerar a prova em PDF."
        case .destination: return "Escolha um arquivo PDF fora da fonte ou pacote de origem."
        }
    }
}

/// Immutable snapshot shared by Finder, PDF export and printing. The proof
/// resolves components against the whole font, even for a filtered subset.
public struct FontProof: Sendable {
    public static let pageSize = CGSize(width: 595, height: 842)
    static let columns = 8
    static let rows = 9
    public static let perPage = columns * rows
    public static let previewPageLimit = 32

    let font: FontDocument
    public let master: FontMaster
    let palette: Int
    let indices: [Int]
    public var glyphCount: Int { indices.count }
    public var pageCount: Int { max(1, (indices.count + Self.perPage - 1) / Self.perPage) }

    public init(font: FontDocument, masterID: String? = nil, palette: Int = 0,
                indices: [Int]? = nil, includeInactive: Bool = false) throws {
        let selected: FontMaster?
        if let masterID { selected = font.masters.first { $0.id == masterID } }
        else { selected = font.originMaster }
        guard let selected else { throw FontProofError.missingMaster }
        self.font = font
        self.master = selected
        self.palette = palette
        self.indices = (indices ?? Array(font.glyphs.indices)).filter {
            font.glyphs.indices.contains($0) && (includeInactive || font.glyphs[$0].export)
        }
    }

    /// A preview has a bounded cost in the Quick Look process. Full proofs use
    /// all pages. Never write a partial file if interrupted or generation fails.
    public func pdf(forPreview: Bool = false) throws -> Data {
        guard forPreview || !indices.isEmpty else { throw FontProofError.empty }
        let pageTotal = forPreview ? min(pageCount, Self.previewPageLimit) : pageCount
        let data = NSMutableData()
        var media = CGRect(origin: .zero, size: Self.pageSize)
        let metadata: [CFString: Any] = [
            kCGPDFContextTitle: "\(font.familyName) — \(master.name)",
            kCGPDFContextCreator: ProductIdentity.name
        ]
        guard let consumer = CGDataConsumer(data: data),
              let context = CGContext(consumer: consumer, mediaBox: &media, metadata as CFDictionary)
        else { throw FontProofError.generation }
        let page = Page(context: context)
        for number in 0..<pageTotal {
            if Task.isCancelled { context.closePDF(); throw CancellationError() }
            autoreleasepool {
                context.beginPDFPage(nil)
                page.draw(self, number: number, pageTotal: pageTotal)
                context.endPDFPage()
            }
        }
        context.closePDF()
        guard let provider = CGDataProvider(data: data as CFData),
              let result = CGPDFDocument(provider), result.numberOfPages == pageTotal else {
            throw FontProofError.generation
        }
        return data as Data
    }

    public static func validateDestination(_ url: URL, protecting sources: [URL?]) throws {
        guard url.pathExtension.lowercased() == "pdf", FontFile.isSeparate(url, from: sources)
        else { throw FontProofError.destination }
    }

    public func write(to url: URL, protecting sources: [URL?]) throws {
        try Self.validateDestination(url, protecting: sources)
        try pdf().write(to: url, options: .atomic)
    }

    private struct Page {
        let context: CGContext
        private let ink = CGColor(srgbRed: 0.09, green: 0.105, blue: 0.13, alpha: 1)
        private let muted = CGColor(srgbRed: 0.32, green: 0.36, blue: 0.41, alpha: 1)
        private let rule = CGColor(srgbRed: 0.80, green: 0.82, blue: 0.84, alpha: 1)
        private let accent = CGColor(srgbRed: 0.02, green: 0.38, blue: 0.43, alpha: 1)
        private let family = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 23, nil)
        private let style = CTFontCreateWithName("HelveticaNeue-Medium" as CFString, 11, nil)
        private let name = CTFontCreateWithName("HelveticaNeue-Medium" as CFString, 7.5, nil)
        private let largeName = CTFontCreateWithName("HelveticaNeue-Medium" as CFString, 10.5, nil)
        private let unicode = CTFontCreateWithName("Menlo" as CFString, 6.5, nil)
        private let caption = CTFontCreateWithName("Menlo" as CFString, 8.5, nil)

        private enum Alignment { case left, center, right }

        private func text(_ string: String, font: CTFont, color: CGColor, x: CGFloat, y: CGFloat,
                          width: CGFloat, align: Alignment = .left) {
            func line(_ s: String) -> CTLine {
                let attributes = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: color] as CFDictionary
                return CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, s as CFString, attributes))
            }
            let full = line(string)
            let fitted: CTLine
            if CTLineGetTypographicBounds(full, nil, nil, nil) > width {
                let ellipsis = line("…")
                fitted = CTLineCreateTruncatedLine(full, width, .middle, ellipsis) ?? ellipsis
            } else { fitted = full }
            let advance = CTLineGetTypographicBounds(fitted, nil, nil, nil)
            let start = x + (align == .left ? 0 : (width - advance) * (align == .right ? 1 : 0.5))
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: start, y: y)
            CTLineDraw(fitted, context)
        }

        func draw(_ proof: FontProof, number: Int, pageTotal: Int) {
            let font = proof.font
            let start = number * FontProof.perPage
            let end = min(start + FontProof.perPage, proof.indices.count)
            let margin: CGFloat = 30, top: CGFloat = 748
            let width = FontProof.pageSize.width - margin * 2
            // Enlarge a short proof, keeping a constant scale across all
            // pages of longer documents, including the final partial page.
            let columns: Int
            switch proof.glyphCount {
            case 0...1: columns = 1
            case 2...4: columns = 2
            case 5...16: columns = 4
            case 17...36: columns = 6
            default: columns = FontProof.columns
            }
            let rows = columns == FontProof.columns ? FontProof.rows : columns
            let w = width / CGFloat(columns), h = CGFloat(76 * FontProof.rows) / CGFloat(rows)
            let large = columns <= 4
            let captionSpace: CGFloat = large ? 42 : 26
            let inset = max(6, w * 0.085)
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(origin: .zero, size: FontProof.pageSize))
            text(font.familyName, font: family, color: ink, x: margin, y: 792, width: width - 116)
            text(ProductIdentity.name.uppercased(), font: caption, color: accent, x: margin + width - 100, y: 796,
                 width: 100, align: .right)
            text(proof.master.name, font: style, color: muted, x: margin, y: 767, width: width - 200)
            let range = end > start ? "\(start + 1)–\(end) / \(proof.glyphCount)" : "0"
            text(range, font: caption, color: muted, x: margin + width - 200, y: 767,
                 width: 200, align: .right)
            context.setFillColor(accent)
            context.fill(CGRect(x: margin, y: top, width: width, height: 1.25))
            if start == end {
                text("Nenhum glifo marcado para exportação.", font: style, color: muted,
                     x: margin, y: top - 50, width: width, align: .center)
            }
            for offset in start..<end {
                let local = offset - start
                let col = local % columns, row = local / columns
                let x = margin + w * CGFloat(col), y = top - h * CGFloat(row + 1)
                let glyph = font.glyphs[proof.indices[offset]]
                context.setFillColor(rule)
                context.fill(CGRect(x: x, y: y, width: w, height: 0.5))
                if col > 0 { context.fill(CGRect(x: x, y: y + 6, width: 0.4, height: h - 12)) }
                FontPreview.drawCell(glyph, font: font, master: proof.master, palette: proof.palette,
                                     in: context, box: CGRect(x: x + inset, y: y + captionSpace,
                                                              width: w - 2 * inset, height: h - captionSpace - inset),
                                     foreground: ink)
                text(glyph.name, font: large ? largeName : name, color: glyph.export ? ink : muted,
                     x: x + 4, y: y + (large ? 25 : 16), width: w - 8, align: .center)
                text(glyph.export ? glyph.displayUnicode : "SEM EXPORT.", font: large ? caption : unicode, color: muted,
                     x: x + 4, y: y + (large ? 11 : 6), width: w - 8, align: .center)
            }
            let note = pageTotal < proof.pageCount
                ? "Prévia limitada a \(pageTotal * FontProof.perPage) glifos. Exporte o PDF completo no \(ProductIdentity.name)."
                : "\(font.unitsPerEm) UPM"
            text(note, font: caption, color: muted, x: margin, y: 31, width: width - 90)
            text("\(number + 1) / \(pageTotal)", font: caption, color: ink,
                 x: margin + width - 90, y: 31, width: 90, align: .right)
        }
    }
}
