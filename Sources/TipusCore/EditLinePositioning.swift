import Foundation

extension Glyph {
    /// Use explicit metadata first. A Unicode mark may have a custom glyph
    /// name, and an unencoded alternate can inherit the class of its name.
    var combiningMarkClass: String? {
        if let unicode, extra["category"] == nil && extra["subCategory"] == nil {
            switch GlyphData.properties(of: unicode)?.generalCategory {
            case "Mn": return "Nonspacing"
            case "Mc": return "Spacing Combining"
            default: return nil
            }
        }
        let info = unicode.map { GlyphData.info(forUnicode: $0) } ?? GlyphData.info(forName: name)
        guard (extra["category"]?.text ?? info.category) == "Mark",
              let kind = extra["subCategory"]?.text ?? info.subCategory,
              kind == "Nonspacing" || kind == "Spacing Combining" else { return nil }
        return kind
    }
}

/// One layout pass per edit line, with per-master caches local to that pass.
/// Never move the design outlines or change the source sequence.
struct EditLinePositioning {
    let font: FontDocument
    let masterID: String
    private var anchorCache: [Int: [Anchor]] = [:]
    private var markCache: [Int: Bool] = [:]
    private var boundsCache: [Int: CGRect] = [:]

    init(font: FontDocument, masterID: String) {
        self.font = font
        self.masterID = masterID
    }

    private mutating func isMark(_ index: Int) -> Bool {
        if let value = markCache[index] { return value }
        let value = font.glyphs[index].combiningMarkClass == "Nonspacing"
        markCache[index] = value
        return value
    }

    private mutating func anchors(_ index: Int) -> [Anchor] {
        if let cached = anchorCache[index] { return cached }
        let glyph = font.glyphs[index]
        guard let layer = glyph.layers.first(where: { $0.layerId == masterID }) else { return [] }
        let result = font.propagatedAnchors(of: glyph, layer: layer).filter { $0.x.isFinite && $0.y.isFinite }
        anchorCache[index] = result
        return result
    }

    private mutating func ink(_ index: Int) -> CGRect? {
        if let cached = boundsCache[index] { return cached }
        guard let layer = font.glyphs[index].layer(for: masterID),
              let box = font.outlineBounds(of: layer) else { return nil }
        let bounds = CGRect(x: box.minX, y: box.minY, width: box.maxX - box.minX, height: box.maxY - box.minY)
        guard !bounds.isInfinite && !bounds.isEmpty else { return nil }
        boundsCache[index] = bounds
        return bounds
    }

    /// Resolve in logical order, then advance the pen in visual order.
    /// A stack keeps separate targets above and below the same base.
    mutating func place(_ items: inout [EditLineItem], start: Int, order: [Int], rtl: Bool,
                        kerning: Bool, features: EditLineFeatures) -> Double {
        var targets: [String: CGPoint] = [:]
        var joins: [Int: Double] = [:]
        var width = 0.0
        for i in start..<items.count {
            let index = items[i].glyphIndex
            let direction = items[i].direction
            if let previous = items.kerningPredecessor(at: i) {
                let base = items[previous].glyphIndex
                if features.contains(.mark), isMark(index), !isMark(base) {
                    if previous == i - 1 {
                        targets.removeAll(keepingCapacity: true)
                        for a in anchors(base) where !a.name.hasPrefix("_") {
                            targets[a.name] = CGPoint(x: a.x, y: a.y)
                        }
                    }
                    let marks = anchors(index)
                    for mark in marks where mark.name.hasPrefix("_") && mark.name.count > 1 {
                        guard let target = targets[String(mark.name.dropFirst())] else { continue }
                        let origin = CGPoint(x: target.x - mark.x, y: target.y - mark.y)
                        items[i].placement = origin
                        items[i].attachmentBase = previous
                        items[i].width = 0
                        items[i].localInk = ink(index)
                        for a in marks where features.contains(.mkmk) && !a.name.hasPrefix("_") {
                            targets[a.name] = CGPoint(x: origin.x + a.x, y: origin.y + a.y)
                        }
                        break
                    }
                    if items[i].attachmentBase != nil { continue }
                } else if features.contains(.curs), direction == .rightToLeft,
                          let entry = anchors(index).first(where: { $0.name == "entry" }),
                          let exit = anchors(base).first(where: { $0.name == "exit" }) {
                    // The visible right edge of a joined glyph need not be
                    // its advance edge. Move the rest of the run with it.
                    let distance = entry.x - exit.x
                    if distance.isFinite && distance > 0 {
                        joins[i] = distance - items[i].width
                        items[i].isCursiveJoin = true
                        let dy = items[previous].placement.y + exit.y - entry.y
                        items[i].placement.y = dy
                        items[i].localInk = ink(index)
                    }
                }
                if kerning && !items[i].isCursiveJoin {
                    let backward = direction == .rightToLeft
                    items[i].kerning = font.resolvedKerning(master: masterID,
                        left: font.glyphs[backward ? index : base], right: font.glyphs[backward ? base : index],
                        direction: direction)?.value ?? 0
                }
            }
            width += items[i].width + items[i].kerning + (joins[i] ?? 0)
        }
        // With the OpenType RightToLeft flag, the final member remains
        // on the baseline. Propagate its vertical correction back through
        // the connected run, skipping attached marks.
        if !joins.isEmpty {
            var correction: Double?
            for i in (start..<items.count).reversed() where items[i].attachmentBase == nil {
                if items[i].isCursiveJoin && correction == nil { correction = items[i].placement.y }
                items[i].placement.y -= correction ?? 0
                if !items[i].isCursiveJoin {
                    if correction != nil { items[i].localInk = ink(items[i].glyphIndex) }
                    correction = nil
                }
            }
        }
        var pen = rtl ? -width : 0
        for i in order {
            let gap = items[i].kerning + (joins[i] ?? 0)
            if items[i].direction == .leftToRight { pen += gap }
            items[i].x = pen
            pen += items[i].width
            if items[i].direction == .rightToLeft { pen += gap }
        }
        for i in start..<items.count {
            guard let base = items[i].attachmentBase else { continue }
            let dx = items[base].drawX - items[i].x
            let dy = items[base].drawY - items[i].y
            items[i].placement.x += dx
            items[i].placement.y += dy
        }
        return width
    }
}
