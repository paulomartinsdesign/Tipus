import AppKit
import CoreText
import TipusCore

/// A reference drawn by the view. It never becomes a path or part of a font.
enum GlyphGuide {
    static func line(for glyph: Glyph, size: CGFloat, opacity: CGFloat) -> CTLine? {
        guard let code = glyph.unicode ?? GlyphData.unicode(forName: glyph.name),
              let scalar = Unicode.Scalar(code), !scalar.properties.isWhitespace,
              scalar.properties.generalCategory != .control, scalar.properties.generalCategory != .format else { return nil }
        let base = NSFont.systemFont(ofSize: size)
        let face = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? base
        return CTLineCreateWithAttributedString(NSAttributedString(string: String(scalar), attributes: [
            .font: face, .foregroundColor: NSColor.labelColor.withAlphaComponent(opacity),
        ]))
    }

    static func draw(_ glyph: Glyph, width: Double, master: FontMaster?, origin: CGPoint, scale: CGFloat) {
        guard width > 0, let line = line(for: glyph, size: 1000, opacity: 1),
              let ctx = NSGraphicsContext.current?.cgContext else { return }
        let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        guard !ink.isEmpty else { return }
        let cap = max(1, master?.capHeight ?? 700)
        let ascender = max(cap, master?.ascender ?? 800)
        let descent = max(0, -(master?.descender ?? -200))
        // Keep a common baseline for A, x and g. Fit unusually wide letters
        // to the advance, and let descenders extend below the baseline.
        let natural = cap / NSFont.systemFont(ofSize: 1000).capHeight
        var factor = min(natural, width * 0.96 / ink.width)
        if ink.maxY > 0 { factor = min(factor, ascender / ink.maxY) }
        if ink.minY < 0 && descent > 0 { factor = min(factor, descent / -ink.minY) }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.translateBy(x: origin.x + scale * (width / 2 - ink.midX * factor), y: origin.y)
        ctx.scaleBy(x: scale * factor, y: scale * factor)
        ctx.textMatrix = .identity
        ctx.textPosition = .zero
        ctx.setAlpha(0.11)
        CTLineDraw(line, ctx)
    }
}
