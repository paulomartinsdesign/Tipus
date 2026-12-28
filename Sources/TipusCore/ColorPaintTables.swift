import Foundation

/// Static OpenType COLR v1. PaintGlyph and PaintColrGlyph. BaseGlyphList
/// and LayerList offsets are relative to their own table, never to the file.
struct ColorPaintTables {
    enum Child {
        case outline(Int, ColorPaint)
        case component(Int, [Double])
    }
    typealias Base = (gid: Int, paints: [Child])
    private var colors: [PaletteColor] = []
    private var indices: [PaletteColor: UInt16] = [:]
    private let firstIndex: Int
    private var palettes: [[PaletteColor]]

    init(palettes: [[PaletteColor]]) {
        self.palettes = palettes.isEmpty ? [[]] : palettes
        firstIndex = palettes.map(\.count).max() ?? 0
    }

    private mutating func index(_ color: PaletteColor?) throws -> UInt16 {
        guard let color else { return 0xffff }
        if let known = indices[color] { return known }
        let slot = firstIndex + colors.count
        guard slot < 0xffff else { throw ColorExportError.capacity }
        colors.append(color)
        indices[color] = UInt16(slot)
        return UInt16(slot)
    }

    private func coordinate(_ value: Double) throws -> Int16 {
        guard value.isFinite, let n = Int16(exactly: (value + 0.5).rounded(.down)) else {
            throw ColorExportError.capacity
        }
        return n
    }

    private mutating func paintGlyph(_ gid: Int, _ paint: ColorPaint) throws -> Data {
        var d = Data([10, 0, 0, 6]) // PaintGlyph, Offset24 to child
        d.u16(UInt16(gid))
        let stops: [GradientStop]
        switch paint {
        case .solid(let color):
            d.append(2)
            d.u16(try index(color))
            d.u16(UInt16(otRound(Double(color?.alpha ?? 255) / 255 * 16384)))
            return d
        case .linear(let p, let q, let line):
            d.append(contentsOf: [4, 0, 0, 16]) // Offset24 to ColorLine
            // Point two supplies the perpendicular to the gradient vector.
            let coords = try [p.x, p.y, q.x, q.y, p.x + q.y - p.y, p.y - q.x + p.x].map(coordinate)
            guard coords[0] != coords[2] || coords[1] != coords[3] else { throw ColorExportError.capacity }
            for n in coords { d.i16(n) }
            stops = line
        case .radial(let center, let radius, let line):
            d.append(contentsOf: [6, 0, 0, 16])
            let x = try coordinate(center.x), y = try coordinate(center.y)
            guard let r = UInt16(exactly: (radius + 0.5).rounded(.down)), r > 0 else { throw ColorExportError.capacity }
            d.i16(x); d.i16(y); d.u16(0)
            d.i16(x); d.i16(y); d.u16(r)
            stops = line
        }
        d.append(0) // Extend.PAD
        d.u16(UInt16(stops.count))
        for stop in stops {
            d.u16(UInt16(otRound(stop.offset * 16384)))
            d.u16(try index(stop.color))
            d.u16(UInt16(otRound(Double(stop.color.alpha) / 255 * 16384)))
        }
        return d
    }

    /// OpenType COLR formats 11, 12 and 14. Keep fractional translations
    /// in an Affine2x3 rather than rounding them to integral design units.
    private mutating func encode(_ child: Child) throws -> Data {
        switch child {
        case .outline(let gid, let paint):
            return try paintGlyph(gid, paint)
        case .component(let gid, let matrix):
            guard matrix.count == 6 else { throw ColorExportError.capacity }
            var d = Data()
            if matrix.prefix(4).elementsEqual([1, 0, 0, 1]),
               let dx = Int16(exactly: matrix[4]), let dy = Int16(exactly: matrix[5]) {
                if dx != 0 || dy != 0 {
                    d.append(contentsOf: [14, 0, 0, 8])
                    d.i16(dx)
                    d.i16(dy)
                }
            } else {
                // Relative to PaintTransform: Affine2x3 at 7, child at 31.
                d.append(contentsOf: [12, 0, 0, 31, 0, 0, 7])
                for value in matrix {
                    guard let fixed = Int32(exactly: (value * 65536 + 0.5).rounded(.down)) else {
                        throw ColorExportError.capacity
                    }
                    d.u32(UInt32(bitPattern: fixed))
                }
            }
            d.append(11)
            d.u16(UInt16(gid))
            return d
        }
    }

    mutating func build(_ bases: [Base], legacy: Data?) throws -> (colr: Data, cpal: Data) {
        var base = Data(), roots = Data(), children: [Data] = []
        base.u32(UInt32(bases.count))
        for entry in bases {
            let count = entry.paints.count
            guard (1...255).contains(count) else { throw ColorExportError.capacity }
            base.u16(UInt16(entry.gid))
            base.u32(UInt32(4 + 6 * bases.count + roots.count))
            if count == 1 {
                roots.append(try encode(entry.paints[0]))
            } else {
                roots.append(1) // PaintColrLayers
                roots.append(UInt8(count))
                roots.u32(UInt32(children.count))
                for child in entry.paints { children.append(try encode(child)) }
            }
        }
        base.append(roots)
        var layers = Data()
        if !children.isEmpty {
            layers.u32(UInt32(children.count))
            var offset = 4 + 4 * children.count
            for child in children { layers.u32(UInt32(offset)); offset += child.count }
            for child in children { layers.append(child) }
        }

        // Reuse the v0 arrays when the font also contains palette glyphs.
        let header = 34
        var colr = Data()
        colr.u16(1)
        if let legacy {
            let n = Int(legacy[2]) * 256 + Int(legacy[3])
            colr.u16(UInt16(n)); colr.u32(UInt32(header)); colr.u32(UInt32(header + n * 6))
            colr.append(legacy[12..<14])
        } else {
            colr.append(Data(repeating: 0, count: 12))
        }
        let start = header + (legacy.map { $0.count - 14 } ?? 0)
        colr.u32(UInt32(start))
        colr.u32(layers.isEmpty ? 0 : UInt32(start + base.count))
        colr.append(Data(repeating: 0, count: 12)) // no optional clip or variation lists
        if let legacy { colr.append(legacy.dropFirst(14)) }
        colr.append(base)
        colr.append(layers)

        guard (firstIndex + colors.count) * palettes.count <= 65535 else { throw ColorExportError.capacity }
        let black = PaletteColor(red: 0, green: 0, blue: 0)
        for i in palettes.indices {
            palettes[i] += Array(repeating: black, count: firstIndex - palettes[i].count)
            palettes[i] += colors
        }
        if palettes[0].isEmpty { palettes = [[black]] }
        return (colr, TTFExporter.makeCPAL(palettes))
    }
}
