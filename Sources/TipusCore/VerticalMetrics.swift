import Foundation

/// Glyphs stores vertOrigin as a distance down from the typographic ascender.
struct VerticalMetrics {
    let origin: Double
    let height: Double
    let ascent: Double
    let descent: Double
    let lineGap: Double

    static let headerNames = ["Ascender", "Descender", "LineGap"]

    static func headerValue(_ suffix: String, in extra: PlistExtras) -> Double? {
        for key in ["vheaVertTypo" + suffix, "vheaVert" + suffix] {
            if let value = FontDocument.parameter(extra, key)?.text.flatMap(Double.init) { return value }
        }
        return nil
    }

    init(font: FontDocument, master: FontMaster) {
        origin = FontDocument.parameter(master.extra, "typoAscender")?.text.flatMap(Double.init) ?? master.ascender
        let bottom = FontDocument.parameter(master.extra, "typoDescender")?.text.flatMap(Double.init) ?? master.descender
        height = origin - bottom
        let half = Double(font.unitsPerEm / 2)
        func header(_ suffix: String, default fallback: Double) -> Double {
            Self.headerValue(suffix, in: master.extra) ?? Self.headerValue(suffix, in: font.extra) ?? fallback
        }
        ascent = header("Ascender", default: half)
        descent = header("Descender", default: -half)
        lineGap = header("LineGap", default: Double(font.unitsPerEm))
    }
}

extension FontDocument {
    public func defaultVerticalAdvance(for layer: Layer) -> Double {
        guard let master = masters.first(where: { $0.id == (layer.associatedMasterId ?? layer.layerId) }) ?? primaryMaster
        else { return Double(unitsPerEm) }
        return VerticalMetrics(font: self, master: master).height
    }

    var usesVerticalMetrics: Bool {
        if glyphs.contains(where: { glyph in
            glyph.layers.contains { $0.extra["vertWidth"] != nil || $0.extra["vertOrigin"] != nil }
        }) { return true }
        return ([extra] + masters.map(\.extra)).contains { level in
            VerticalMetrics.headerNames.allSatisfy { VerticalMetrics.headerValue($0, in: level) != nil }
        }
    }
}

extension TTFExporter {
    /// vmtx stores the distance from the outline's top to its vertical origin.
    /// For CFF, VORG also records the origin directly, including for empty glyphs.
    static func verticalTables(font: FontDocument, master: FontMaster, set: GlyphSet,
                               metrics: [GlyphMetrics], cff: Bool) -> [(String, Data)] {
        guard font.usesVerticalMetrics else { return [] }
        func signed(_ value: Double) -> Int16 {
            Int16(otRound(min(32767, max(-32768, value))))
        }
        let defaults = VerticalMetrics(font: font, master: master)
        let layers = set.base.map { $0?.layer(for: master.id) } + set.layerGlyphs.map { $0.layer }
        var advances: [UInt16] = [], tops: [Int16] = [], origins: [Int16] = []
        var inkTops: [Int] = [], bottoms: [Int] = [], extents: [Int] = []
        for (layer, metric) in zip(layers, metrics) {
            let defaultHeight = layer == nil ? master.ascender - master.descender : defaults.height
            let height = layer?.extra["vertWidth"]?.text.flatMap(Double.init) ?? defaultHeight
            let advance = UInt16(otRound(min(65535, max(0, height))))
            let offset = layer?.extra["vertOrigin"]?.text.flatMap(Double.init) ?? 0
            let origin = signed(defaults.origin - offset)
            let top = Int16(clamping: Int(origin) - (metric.bbox?.maxY ?? 0))
            origins.append(origin)
            advances.append(advance)
            tops.append(top)
            if let box = metric.bbox {
                let extent = Int(top) + box.maxY - box.minY
                inkTops.append(Int(top))
                extents.append(extent)
                bottoms.append(Int(advance) - extent)
            }
        }
        var count = advances.count
        while count > 1 && advances[count - 1] == advances[count - 2] { count -= 1 }
        var vmtx = Data()
        for i in advances.indices {
            if i < count { vmtx.u16(advances[i]) }
            vmtx.i16(tops[i])
        }
        var vhea = Data()
        vhea.u32(0x00011000)
        for value in [defaults.ascent, defaults.descent, defaults.lineGap] { vhea.i16(signed(value)) }
        vhea.u16(advances.max() ?? 0)
        for value in [inkTops.min() ?? 0, bottoms.min() ?? 0, extents.max() ?? 0] { vhea.i16(Int16(clamping: value)) }
        // Horizontal caret in vertical layout, four reserved fields and metricDataFormat.
        for value: Int16 in [0, 1, 0, 0, 0, 0, 0, 0] { vhea.i16(value) }
        vhea.u16(UInt16(count))
        var tables = [("vhea", vhea), ("vmtx", vmtx)]
        if cff {
            let frequencies = origins.reduce(into: [Int16: Int]()) { $0[$1, default: 0] += 1 }
            let common = origins.max { frequencies[$0, default: 0] < frequencies[$1, default: 0] } ?? 0
            var vorg = Data()
            vorg.u32(0x00010000)
            vorg.i16(common)
            vorg.u16(UInt16(origins.count - (frequencies[common] ?? 0)))
            for (gid, origin) in origins.enumerated() where origin != common {
                vorg.u16(UInt16(gid))
                vorg.i16(origin)
            }
            tables.append(("VORG", vorg))
        }
        return tables
    }
}
