import AppKit
import TipusCore

enum GlyphPathBuilder {
    static func path(for glyph: Glyph, font: FontDocument, masterID: String) -> CGPath {
        guard let layer = glyph.layer(for: masterID) else { return CGMutablePath() }
        return path(for: layer, font: font, masterID: masterID, depth: 0)
    }

    /// Draw in font coordinates. The caller supplies the text color and paints
    /// the regular outline if there is no usable color layer.
    static func drawColors(for glyph: Glyph, font: FontDocument, masterID: String,
                           paletteIndex: Int, in context: CGContext, fallback: CGColor) -> Bool {
        GlyphArtwork(font: font, glyph: glyph, masterID: masterID, paletteIndex: paletteIndex)
            .draw(in: context, foreground: fallback)
    }

    static func drawPaints(for glyph: Glyph, layer: Layer? = nil, font: FontDocument, masterID: String,
                           in context: CGContext, fallback: CGColor) -> Bool {
        GlyphArtwork(font: font, glyph: glyph, masterID: masterID, layer: layer, paintsOnly: true)
            .draw(in: context, foreground: fallback)
    }

    static func path(for layer: Layer, font: FontDocument, masterID: String? = nil,
                     depth: Int = 0) -> CGPath {
        // Smart components are drawn interpolated at their piece values.
        let layer = font.decomposingSmartComponents(in: layer)
        let result = CGMutablePath()
        // Corner components are drawn in place, as they will export.
        for outline in font.pathsApplyingCorners(of: layer) ?? layer.paths {
            if let p = path(for: outline) {
                result.addPath(p)
            }
        }
        guard depth < 8 else { return result }
        for component in layer.components {
            guard let glyph = font.glyph(named: component.ref),
                  let refLayer = glyph.layer(for: masterID ?? layer.layerId) else { continue }
            let t = CGAffineTransform(glyphsTransform: component.transform)
            let sub = path(for: refLayer, font: font,
                           masterID: masterID ?? layer.layerId, depth: depth + 1)
            result.addPath(sub, transform: t)
        }
        return result
    }

    static func path(for outline: OutlinePath) -> CGPath? {
        let nodes = outline.nodes
        guard !nodes.isEmpty, let start = nodes.firstIndex(where: { $0.type.isOnCurve }) else {
            return nil
        }
        let ordered = Array(nodes[start...]) + Array(nodes[..<start])
        guard let first = ordered.first else { return nil }

        let path = CGMutablePath()
        path.move(to: CGPoint(x: first.x, y: first.y))
        var pending: [Node] = []

        func addQuadratic(endingAt end: Node) {
            // TrueType splines have an implied point halfway between
            // successive off-curve controls, including across the seam.
            for (a, b) in zip(pending, pending.dropFirst()) {
                path.addQuadCurve(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2),
                                  control: CGPoint(x: a.x, y: a.y))
            }
            let c = pending.last ?? end
            path.addQuadCurve(to: CGPoint(x: end.x, y: end.y), control: CGPoint(x: c.x, y: c.y))
        }

        for node in ordered.dropFirst() {
            if !node.type.isOnCurve {
                pending.append(node)
                continue
            }
            switch node.type {
            case .line:
                path.addLine(to: CGPoint(x: node.x, y: node.y))
            case .curve:
                let c1 = pending.count > 0 ? pending[0] : first
                let c2 = pending.count > 1 ? pending[1] : node
                path.addCurve(to: CGPoint(x: node.x, y: node.y),
                              control1: CGPoint(x: c1.x, y: c1.y),
                              control2: CGPoint(x: c2.x, y: c2.y))
            case .qcurve:
                addQuadratic(endingAt: node)
            case .offcurve:
                break
            }
            pending.removeAll()
        }

        if outline.closed {
            if pending.isEmpty {
                path.closeSubpath()
            } else if first.type == .qcurve {
                addQuadratic(endingAt: first)
                path.closeSubpath()
            } else {
                let c1 = pending[0]
                let c2 = pending.count > 1 ? pending[1] : first
                path.addCurve(to: CGPoint(x: first.x, y: first.y),
                              control1: CGPoint(x: c1.x, y: c1.y),
                              control2: CGPoint(x: c2.x, y: c2.y))
                path.closeSubpath()
            }
        }
        return path
    }

    static func drawGlyph(_ glyph: Glyph, font: FontDocument, masterID: String,
                          in box: CGRect, context: CGContext,
                          stroke: NSColor, fill: NSColor? = nil,
                          lineWidth: CGFloat = 1.0, padding: CGFloat = 0) {
        guard let layer = glyph.layer(for: masterID) else { return }
        let path = path(for: layer, font: font, masterID: masterID)
        guard !path.isEmpty else { return }
        let bounds = path.boundingBoxOfPath
        guard bounds.width > 0.01, bounds.height > 0.01 else { return }
        let target = box.insetBy(dx: padding, dy: padding)
        let scale = min(target.width / bounds.width, target.height / bounds.height)
        context.saveGState()
        context.translateBy(x: target.midX, y: target.midY)
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -bounds.midX, y: -bounds.midY)
        context.addPath(path)
        if let fill {
            context.setFillColor(fill.cgColor)
            context.fillPath(using: .winding)
        }
        context.addPath(path)
        context.setStrokeColor(stroke.cgColor)
        context.setLineWidth(lineWidth / scale)
        context.setLineJoin(.round)
        context.strokePath()
        context.restoreGState()
    }
}

extension CGAffineTransform {
    var glyphsValues: [Double] {
        [a, b, c, d, tx, ty]
    }
}

enum GlyphCategory: String, CaseIterable {
    case letter = "Letter"
    case number = "Number"
    case separator = "Separator"
    case punctuation = "Punctuation"
    case symbol = "Symbol"
    case mark = "Mark"
    case other = "Other"

    var title: String {
        switch self {
        case .letter: return "Letra"
        case .number: return "Algarismos"
        case .separator: return "Separador"
        case .punctuation: return "Pontuação"
        case .symbol: return "Símbolo"
        case .mark: return "Acento"
        case .other: return "Outros"
        }
    }

    func sectionTitle(script: GlyphScript) -> String {
        guard self != .other, script != .unknown, script != .other else { return title }
        return "\(title), \(script.title)"
    }
}

enum GlyphScript: String, CaseIterable {
    case latin = "Latin"
    case greek = "Greek"
    case cyrillic = "Cyrillic"
    case arabic = "Arabic"
    case hebrew = "Hebrew"
    case devanagari = "Devanagari"
    case cjk = "Chinese"
    case other = "Other"
    case unknown = "Unknown"

    var title: String {
        switch self {
        case .latin: return "Latino"
        case .greek: return "Grego"
        case .cyrillic: return "Cirílico"
        case .arabic: return "Arábico"
        case .hebrew: return "Hebraico"
        case .devanagari: return "Devanágari"
        case .cjk: return "Chinês"
        case .other: return "Outros"
        case .unknown: return "Desconhecido"
        }
    }
}

/// Category and script of glyphs for the sidebar filters and font view
/// sections, from the Unicode-based glyph data (names like "a.sc" or "f_f_i"
/// take their base's data).
enum GlyphClassifier {
    static func info(for glyph: Glyph) -> GlyphInfo {
        glyph.unicode.map(GlyphData.info(forUnicode:)) ?? GlyphData.info(forName: glyph.name)
    }

    static func category(for glyph: Glyph) -> GlyphCategory {
        GlyphCategory(rawValue: info(for: glyph).category) ?? .other
    }

    static func script(for glyph: Glyph) -> GlyphScript {
        let info = info(for: glyph)
        guard info.unicode != nil || GlyphData.unicode(forName: glyph.name.split(separator: ".").first.map(String.init) ?? "") != nil
                || info.subCategory == "Ligature" else { return .unknown }
        switch info.script {
        case "Latin": return .latin
        case "Greek": return .greek
        case "Cyrillic": return .cyrillic
        case "Arabic": return .arabic
        case "Hebrew": return .hebrew
        case "Devanagari": return .devanagari
        case "Han", "Hiragana", "Katakana", "Hangul": return .cjk
        default: return .other
        }
    }

    static func scriptLabel(for glyph: Glyph) -> String {
        let s = script(for: glyph)
        return s == .unknown ? "—" : s.rawValue
    }
}

struct GlyphFilter {
    var category: GlyphCategory?
    var script: GlyphScript?
    var query: String = ""

    var isEmpty: Bool {
        category == nil && script == nil && query.trimmingCharacters(in: .whitespaces).isEmpty
    }

    func matches(_ glyph: Glyph) -> Bool {
        if let category, GlyphClassifier.category(for: glyph) != category { return false }
        if let script, GlyphClassifier.script(for: glyph) != script { return false }
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        if !q.isEmpty {
            if glyph.name.lowercased().contains(q) { return true }
            if glyph.displayUnicode.lowercased().contains(q) { return true }
            return false
        }
        return true
    }

    var title: String {
        let c = category?.rawValue ?? "All"
        let s = script?.rawValue ?? "All"
        return "\(c), \(s)"
    }
}

enum GlyphMetrics {
    static func lsb(_ font: FontDocument, _ glyph: Glyph, _ masterID: String) -> Double {
        guard let layer = glyph.layer(for: masterID),
              let bounds = font.bounds(of: layer) else { return 0 }
        return bounds.minX
    }

    static func rsb(_ font: FontDocument, _ glyph: Glyph, _ masterID: String) -> Double {
        guard let layer = glyph.layer(for: masterID),
              let bounds = font.bounds(of: layer) else {
            return glyph.layer(for: masterID)?.width ?? 0
        }
        return layer.width - bounds.maxX
    }
}
