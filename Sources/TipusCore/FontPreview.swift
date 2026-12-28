import CoreGraphics
import Foundation

/// Pictures of a font source for Quick Look: a sample ("Aa") for thumbnails
/// and a glyph overview for previews (origin master), drawn with the font's own outlines.
public enum FontPreview {

    /// A filled CGPath of one glyph layer, components included.
    public static func path(_ font: FontDocument, _ layer: Layer) -> CGPath {
        GlyphArtwork.outline(font, layer, masterID: layer.associatedMasterId ?? layer.layerId)
    }

    /// Outlines for a recent document, in font coordinates. Prefer “An” from
    /// the origin master, then other letters, then symbols from the font.
    public static func recentDocumentPath(_ font: FontDocument) -> CGPath? {
        let masterID = font.originMaster?.id
        let line = CGMutablePath()
        var advance = 0.0
        var count = 0
        var visited = Set<Int>()

        func appendGlyph(at index: Int) {
            guard visited.insert(index).inserted else { return }
            let glyph = font.glyphs[index]
            guard glyph.export, glyph.name != ".notdef",
                  let layer = glyph.layers.first(where: { $0.layerId == masterID }) ?? glyph.layers.first else { return }
            guard !layer.paths.isEmpty || !layer.components.isEmpty else { return }
            let outline = path(font, layer)
            let bounds = outline.boundingBoxOfPath
            guard !bounds.isEmpty, bounds.width.isFinite, bounds.height.isFinite else { return }
            line.addPath(outline, transform: CGAffineTransform(translationX: advance, y: 0))
            advance += layer.width
            count += 1
        }

        for code: UInt32 in [0x41, 0x6E] {
            for i in font.glyphs.indices where font.glyphs[i].unicode == code {
                let previous = count
                appendGlyph(at: i)
                if count > previous { break }
            }
        }
        for i in font.glyphs.indices {
            if count == 2 { break }
            if let code = font.glyphs[i].unicode, GlyphData.properties(of: code)?.generalCategory.hasPrefix("L") == true {
                appendGlyph(at: i)
            }
        }
        for i in font.glyphs.indices {
            if count == 2 { break }
            appendGlyph(at: i)
        }
        return count > 0 ? line : nil
    }

    /// Prefer exported A/a, then real artwork in document order. Stop at two
    /// drawings. Align on a shared baseline using ink bounds, even for marks
    /// with zero advance, negative sidebearings or no monochrome outline.
    @discardableResult
    public static func drawThumbnail(_ font: FontDocument, in ctx: CGContext, size: CGSize) -> Bool {
        guard let master = font.originMaster, size.width > 0, size.height > 0 else { return false }
        var visited = Set<Int>()
        var sample: [GlyphArtwork] = []
        func consider(_ i: Int) {
            guard visited.insert(i).inserted else { return }
            let glyph = font.glyphs[i]
            guard glyph.export, glyph.name != ".notdef" else { return }
            let art = GlyphArtwork.proof(glyph, font: font, masterID: master.id, paletteIndex: 0)
            if !art.isEmpty { sample.append(art) }
        }
        for code: UInt32 in [0x41, 0x61] {
            let before = sample.count
            for i in font.glyphs.indices where font.glyphs[i].unicode == code {
                consider(i)
                if sample.count > before { break }
            }
        }
        for i in font.glyphs.indices {
            if sample.count == 2 { break }
            consider(i)
        }
        guard !sample.isEmpty else { return false }
        let bounds = sample.reduce(CGRect.null) { $0.union($1.bounds) }
        let gap = bounds.height * 0.11
        let width = sample.reduce(CGFloat(0)) { $0 + $1.bounds.width } + gap * CGFloat(sample.count - 1)
        let scale = 0.82 * min(size.width / width, size.height / bounds.height)
        guard scale.isFinite, scale > 0 else { return false }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(origin: .zero, size: size))
        ctx.translateBy(x: (size.width - width * scale) / 2, y: size.height / 2 - bounds.midY * scale)
        ctx.scaleBy(x: scale, y: scale)
        for art in sample {
            ctx.translateBy(x: -art.bounds.minX, y: 0)
            art.draw(in: ctx, foreground: CGColor(gray: 0.08, alpha: 1))
            ctx.translateBy(x: art.bounds.maxX + gap, y: 0)
        }
        return true
    }

    /// Normal glyphs share a scale and baseline. An oversized mark or very
    /// wide glyph shrinks inside its own cell instead of covering its neighbour.
    static func drawCell(_ glyph: Glyph, font: FontDocument, master: FontMaster, palette: Int,
                         in ctx: CGContext, box: CGRect, foreground: CGColor) {
        let art = GlyphArtwork.proof(glyph, font: font, masterID: master.id, paletteIndex: palette)
        guard !art.isEmpty else { return }
        let bounds = art.bounds
        let height = max(master.ascender - master.descender, 1)
        let scale = min(box.height / height, box.width / bounds.width, box.height / bounds.height)
        guard scale > 0, scale.isFinite else { return }
        let baseline = box.minY - master.descender * box.height / height
        let originY = max(box.minY - bounds.minY * scale, min(baseline, box.maxY - bounds.maxY * scale))
        ctx.saveGState()
        ctx.clip(to: box)
        ctx.translateBy(x: box.midX - bounds.midX * scale, y: originY)
        ctx.scaleBy(x: scale, y: scale)
        art.draw(in: ctx, foreground: foreground)
        ctx.restoreGState()
    }

    /// A grid of the exported glyphs (origin master), as many as fit, with a
    /// faint baseline cell for each. Returns how many glyphs were drawn.
    @discardableResult
    public static func drawOverview(_ font: FontDocument, in ctx: CGContext, size: CGSize, cell: CGFloat = 72) -> Int {
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(origin: .zero, size: size))
        guard let master = font.originMaster else { return 0 }
        let margin: CGFloat = 16
        let columns = max(1, Int((size.width - 2 * margin) / cell))
        let rows = max(1, Int((size.height - 2 * margin) / cell))
        let glyphs = font.glyphs.filter(\.export).prefix(columns * rows)
        for (i, glyph) in glyphs.enumerated() {
            let col = i % columns, row = i / columns
            let box = CGRect(x: margin + CGFloat(col) * cell, y: size.height - margin - CGFloat(row + 1) * cell,
                             width: cell, height: cell)
            ctx.setStrokeColor(CGColor(gray: 0.88, alpha: 1))
            ctx.setLineWidth(1)
            ctx.stroke(box.insetBy(dx: 0.5, dy: 0.5))
            drawCell(glyph, font: font, master: master, palette: 0, in: ctx,
                     box: box.insetBy(dx: cell * 0.10, dy: cell * 0.15), foreground: CGColor(gray: 0.1, alpha: 1))
        }
        return glyphs.count
    }
}
