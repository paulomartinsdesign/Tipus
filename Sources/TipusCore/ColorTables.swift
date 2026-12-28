import Foundation

extension TTFExporter {
    // MARK: - Color (COLR v0, CPAL v0)

    /// COLR version 0: base glyphs (sorted by glyph id) and their layers.
    static func makeCOLR(_ glyphs: [(gid: Int, layers: [(gid: Int, palette: Int)])]) -> Data {
        let sorted = glyphs.sorted { $0.gid < $1.gid }
        let layerCount = sorted.reduce(0) { $0 + $1.layers.count }
        var d = Data()
        d.u16(0)
        d.u16(UInt16(sorted.count))
        d.u32(14)
        d.u32(UInt32(14 + sorted.count * 6))
        d.u16(UInt16(layerCount))
        var first = 0
        for glyph in sorted {
            d.u16(UInt16(glyph.gid))
            d.u16(UInt16(first))
            d.u16(UInt16(glyph.layers.count))
            first += glyph.layers.count
        }
        for glyph in sorted {
            for layer in glyph.layers {
                d.u16(UInt16(layer.gid))
                d.u16(UInt16(clamping: layer.palette))
            }
        }
        return d
    }

    /// CPAL version 0. Every palette gets as many entries as the longest one
    /// (shorter ones are filled with opaque black).
    static func makeCPAL(_ palettes: [[PaletteColor]]) -> Data {
        let entries = palettes.map(\.count).max() ?? 0
        var d = Data()
        d.u16(0)
        d.u16(UInt16(entries))
        d.u16(UInt16(palettes.count))
        d.u16(UInt16(entries * palettes.count))
        d.u32(UInt32(12 + 2 * palettes.count))
        for i in palettes.indices { d.u16(UInt16(i * entries)) }
        for palette in palettes {
            for i in 0..<entries {
                let c = i < palette.count ? palette[i] : PaletteColor(red: 0, green: 0, blue: 0)
                d.append(contentsOf: [c.blue, c.green, c.red, c.alpha])
            }
        }
        return d
    }
}
