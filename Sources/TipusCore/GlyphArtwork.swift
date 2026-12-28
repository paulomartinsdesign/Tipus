import CoreGraphics
import Foundation

/// A painted glyph in design units. Keep the paint transform together with
/// its clipping path, so the editor, proofs and Finder render the same artwork.
public struct GlyphArtwork {
    private struct Fill {
        let path: CGPath
        let paint: ColorPaint
        let transform: CGAffineTransform
    }

    private var fills: [Fill] = []
    public private(set) var bounds = CGRect.null
    public var isEmpty: Bool { fills.isEmpty }

    /// Build the color layers, if any. Asking for a specific paint layer
    /// deliberately excludes palette layers and the monochrome fallback.
    public init(font: FontDocument, glyph: Glyph, masterID: String, paletteIndex: Int = 0,
                layer: Layer? = nil, paintsOnly: Bool = false) {
        if glyph.layers.contains(where: \.isPaintLayer),
           let graph = try? ColorPaintGraph(font: font, glyph: glyph, masterID: masterID, layer: layer),
           graph.paints[glyph.name] != nil {
            append(glyph.name, from: graph, font: font, masterID: masterID, transform: .identity)
            return
        }
        guard !paintsOnly, layer == nil,
              glyph.layers.contains(where: { $0.colorPaletteIndex(formatVersion: font.sourceFormatVersion) != nil })
        else { return }
        let palettes = font.colorPalettes
        guard !palettes.isEmpty else { return }
        let palette = palettes[min(max(paletteIndex, 0), palettes.count - 1)]
        for item in font.colorLayerGlyphs(of: glyph, masterID: masterID) {
            let color = palette.indices.contains(item.paletteIndex) ? palette[item.paletteIndex] : nil
            let path = Self.outline(font, item.layer, masterID: masterID, palette: item.paletteIndex)
            add(path, .solid(color), .identity)
        }
    }

    private mutating func append(_ name: String, from graph: ColorPaintGraph, font: FontDocument,
                                 masterID: String, transform: CGAffineTransform) {
        for item in graph.paints[name] ?? [] {
            switch item {
            case .outline(let shape, let paint):
                add(Self.outline(font, shape, masterID: masterID), paint, transform)
            case .component(let component):
                let t = CGAffineTransform(glyphsTransform: component.transform).concatenating(transform)
                guard t.a * t.d != t.b * t.c, t.isUsable else { continue }
                append(component.ref, from: graph, font: font, masterID: masterID, transform: t)
            }
        }
    }

    private mutating func add(_ path: CGPath, _ paint: ColorPaint, _ transform: CGAffineTransform) {
        let box = path.boundingBoxOfPath.applying(transform)
        guard !box.isEmpty, !box.isInfinite, box.origin.x.isFinite, box.origin.y.isFinite,
              box.width.isFinite, box.height.isFinite else { return }
        bounds = bounds.union(box)
        fills.append(Fill(path: path, paint: paint, transform: transform))
    }

    /// Use the exact master, including for nested components. A palette
    /// component uses the matching palette layer before the ordinary outline.
    static func outline(_ font: FontDocument, _ root: Layer, masterID: String, palette: Int? = nil) -> CGPath {
        let result = CGMutablePath()
        var visiting = Set<String>()
        var remaining = 4096
        func draw(_ layer: Layer, _ t: CGAffineTransform) {
            remaining -= 1
            var source = font.decomposingSmartComponents(in: layer)
            if let corners = font.pathsApplyingCorners(of: source) { source.paths = corners }
            if !source.paths.isEmpty {
                result.addPath(source.cgPath(of: Array(source.paths.indices)), transform: t)
            }
            guard visiting.count < 32 else { return }
            for component in source.components {
                guard remaining > 0 else { break }
                guard visiting.insert(component.ref).inserted else { continue }
                defer { visiting.remove(component.ref) }
                guard let base = font.glyph(named: component.ref) else { continue }
                let matching = palette.flatMap { font.paletteComponentLayer(base, masterID: masterID, paletteIndex: $0) }
                guard let next = matching ?? base.layers.first(where: { $0.layerId == masterID }) else { continue }
                let transform = CGAffineTransform(glyphsTransform: component.transform).concatenating(t)
                if transform.isUsable { draw(next, transform) }
            }
        }
        draw(root, .identity)
        return result
    }

    /// Add the outline only when there was no usable color drawing.
    static func proof(_ glyph: Glyph, font: FontDocument, masterID: String, paletteIndex: Int) -> Self {
        var artwork = Self(font: font, glyph: glyph, masterID: masterID, paletteIndex: paletteIndex)
        if artwork.isEmpty, let layer = glyph.layers.first(where: { $0.layerId == masterID }) {
            artwork.add(outline(font, layer, masterID: masterID), .solid(nil), .identity)
        }
        return artwork
    }

    @discardableResult
    public func draw(in context: CGContext, foreground: CGColor) -> Bool {
        func rgb(_ c: PaletteColor) -> CGColor {
            CGColor(srgbRed: CGFloat(c.red) / 255, green: CGFloat(c.green) / 255,
                    blue: CGFloat(c.blue) / 255, alpha: CGFloat(c.alpha) / 255)
        }
        func gradient(_ stops: [GradientStop]) -> CGGradient? {
            CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                       colors: stops.map { rgb($0.color) } as CFArray, locations: stops.map { CGFloat($0.offset) })
        }
        let pad: CGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        for fill in fills {
            context.saveGState()
            defer { context.restoreGState() }
            context.concatenate(fill.transform)
            context.addPath(fill.path)
            switch fill.paint {
            case .solid(let color):
                context.setFillColor(color.map(rgb) ?? foreground)
                context.fillPath(using: .winding)
            case .linear(let start, let end, let stops):
                context.clip(using: .winding)
                guard let g = gradient(stops) else { continue }
                context.drawLinearGradient(g, start: CGPoint(x: start.x, y: start.y),
                                           end: CGPoint(x: end.x, y: end.y), options: pad)
            case .radial(let center, let radius, let stops):
                context.clip(using: .winding)
                guard let g = gradient(stops) else { continue }
                let p = CGPoint(x: center.x, y: center.y)
                context.drawRadialGradient(g, startCenter: p, startRadius: 0, endCenter: p,
                                           endRadius: radius, options: pad)
            }
        }
        return !isEmpty
    }
}

extension CGAffineTransform {
    public init(glyphsTransform values: [Double]) {
        if values.count == 6 {
            self.init(a: values[0], b: values[1], c: values[2], d: values[3], tx: values[4], ty: values[5])
        } else { self = .identity }
    }

    fileprivate var isUsable: Bool {
        a.isFinite && b.isFinite && c.isFinite && d.isFinite && tx.isFinite && ty.isFinite
    }
}
