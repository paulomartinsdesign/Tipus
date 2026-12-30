import Foundation

public enum TTFExportError: Error, LocalizedError {
    case noMaster
    case invalidOutline
    case tooManyPoints

    public var errorDescription: String? {
        switch self {
        case .noMaster: return "A fonte não tem uma mestra para exportar."
        case .invalidOutline: return "Não foi possível codificar o contorno."
        case .tooManyPoints: return "Um glifo excede o limite de pontos do formato TrueType."
        }
    }
}

/// Writes a TrueType-flavored OpenType font (`.ttf`) from the document model.
/// Cubic curves are converted to quadratics with cu2qu; components are decomposed.
public enum TTFExporter {

    public static func data(for font: FontDocument, masterID: String? = nil) throws -> Data {
        var notes: [String] = []
        return try data(for: font, masterID: masterID, notes: &notes)
    }

    public static func data(for font: FontDocument, masterID: String? = nil,
                            notes: inout [String]) throws -> Data {
        guard let master = font.masters.first(where: { $0.id == masterID }) ?? font.primaryMaster else {
            throw TTFExportError.noMaster
        }
        return try data(for: font, masterID: master.id,
                        instructionSources: font.trueTypeSources(masterID: master.id), notes: &notes)
    }

    static func data(for font: FontDocument, masterID: String, instructionSources: [String: Layer],
                     notes: inout [String]) throws -> Data {
        try font.checkComponentDepth()
        let font = font.withSmartComponentsDecomposed()
        guard let master = font.masters.first(where: { $0.id == masterID }) ?? font.primaryMaster else {
            throw TTFExportError.noMaster
        }

        let info = ExportInfo(font: font, master: master)
        let set = try GlyphSet(font: font, master: master)
        let base = set.base, layerGlyphs = set.layerGlyphs

        var outlines: [[[QuadPoint]]] = []
        var advances: [Int] = []

        for glyph in base {
            try ExportControl.current?.check()
            if let glyph {
                outlines.append(font.quadraticContours(for: glyph, masterID: master.id))
                advances.append(otRound(glyph.layer(for: master.id)?.width ?? 600))
            } else {
                outlines.append(notdefOutline(info))
                advances.append(otRound(Double(info.unitsPerEm) * 0.5))
            }
        }
        for layer in layerGlyphs {
            try ExportControl.current?.check()
            outlines.append(font.quadraticContours(of: layer.layer, masterID: master.id, paletteIndex: layer.paletteIndex))
            advances.append(otRound(layer.layer.width))
        }

        // Build glyf and loca. The lsb is the glyph's xMin, as head flags bit 1 promises.
        var glyf = Data()
        var loca: [UInt32] = []
        var metrics: [GlyphMetrics] = []
        var globalMinX = Int.max, globalMinY = Int.max, globalMaxX = Int.min, globalMaxY = Int.min
        var maxPoints = 0, maxContours = 0, maxInstructions = 0

        for (gid, pair) in zip(outlines, advances).enumerated() {
            try ExportControl.current?.check()
            let (contours, advance) = pair
            loca.append(UInt32(glyf.count))
            let usable = contours.compactMap { normalize($0) }
            if usable.count > 32767 || usable.reduce(0, { $0 + $1.count }) > 32767 {
                throw TTFExportError.tooManyPoints
            }
            maxPoints = max(maxPoints, usable.reduce(0) { $0 + $1.count })
            maxContours = max(maxContours, usable.count)

            // TrueType outer contours run clockwise. Sources usually use the PostScript
            // direction (counter-clockwise) but some are drawn the TrueType way, so each
            // glyph is reversed only when its net area runs counter-clockwise.
            let reverse = usable.reduce(0) { $0 + signedArea($1) } > 0
            let ordered = reverse ? usable.map(QuadraticConverter.reversed) : usable
            var instructions = Data()
            if gid < base.count, let name = base[gid]?.name, let layer = instructionSources[name] {
                instructions = TrueTypeProgram.compile(layer: layer, contours: ordered,
                                                       name: "\(master.name) / \(name)", notes: &notes)
                maxInstructions = max(maxInstructions, instructions.count)
            }
            if ordered.isEmpty {
                metrics.append(GlyphMetrics(advance: advance, bbox: nil))
                continue
            }
            let encoded = try encodeSimpleGlyph(contours: ordered, instructions: instructions)
            glyf.append(encoded.data)
            metrics.append(GlyphMetrics(advance: advance, bbox: encoded.bbox))
            globalMinX = min(globalMinX, encoded.bbox.minX)
            globalMinY = min(globalMinY, encoded.bbox.minY)
            globalMaxX = max(globalMaxX, encoded.bbox.maxX)
            globalMaxY = max(globalMaxY, encoded.bbox.maxY)
        }
        loca.append(UInt32(glyf.count))
        if globalMinX > globalMaxX { (globalMinX, globalMinY, globalMaxX, globalMaxY) = (0, 0, 0, 0) }

        var locaData = Data()
        for offset in loca { locaData.u32(offset) }

        var tables: [(String, Data)] = [("glyf", glyf), ("loca", locaData)]
        tables.append(("maxp", makeMaxp(numGlyphs: set.ordered.count, maxPoints: maxPoints,
                                        maxContours: maxContours, maxInstructions: maxInstructions)))
        tables.append(("post", makePost(info: info, glyphNames: set.names)))
        tables += try commonTables(info: info, set: set, metrics: metrics,
                               bbox: (globalMinX, globalMinY, globalMaxX, globalMaxY), font: font, master: master)
        tables.sort { $0.0 < $1.0 }

        return assemble(tables: tables)
    }

    // MARK: - Glyph order and names

    /// The exported glyphs in order: .notdef first (the font's own, or a
    /// generated box: nil), the exported glyphs in font order, each name once,
    /// then color palette layers as glyphs of their own ("A.color0"…), as
    /// glyphsLib and ufo2ft build them.
    struct GlyphSet {
        var base: [Glyph?]
        var colorLayers: [(base: String, layers: [ColorLayerGlyph])] = []
        var layerGlyphs: [ColorLayerGlyph]
        var paints: [ColorPaintTables.Base] = []
        var ordered: [Glyph?]
        var names: [String]

        init(font: FontDocument, master: FontMaster) throws {
            var seen = Set<String>()
            let exported = font.glyphs.filter { $0.export && !$0.name.isEmpty && seen.insert($0.name).inserted }
            base = [exported.first { $0.name == ".notdef" }] + exported.filter { $0.name != ".notdef" }
            if !font.colorPalettes.isEmpty {
                for case let glyph? in base {
                    let layers = font.colorLayerGlyphs(of: glyph, masterID: master.id)
                    if !layers.isEmpty { colorLayers.append((glyph.name, layers)) }
                }
            }
            layerGlyphs = colorLayers.flatMap(\.layers).filter { $0.layer.layerId != master.id }
            var reserved = seen.union(layerGlyphs.map(\.name))
            let graph = try ColorPaintGraph(font: font, masterID: master.id, exported: exported)
            let ids: [String: Int] = graph.paints.isEmpty ? [:] : Dictionary(
                uniqueKeysWithValues: base.enumerated().compactMap { i, item in item.map { ($0.name, i) } })
            for (baseID, item) in base.enumerated() {
                guard let glyph = item else { continue }
                guard let groups = graph.paints[glyph.name] else { continue }
                guard !colorLayers.contains(where: { $0.base == glyph.name }) else {
                    throw ColorExportError.invalid(glyph.name)
                }
                var children: [ColorPaintTables.Child] = []
                for (i, group) in groups.enumerated() {
                    switch group {
                    case .outline(let layer, let paint):
                        var name = "\(glyph.name).color\(i)"
                        while !reserved.insert(name).inserted { name += ".alt" }
                        children.append(.outline(base.count + layerGlyphs.count, paint))
                        layerGlyphs.append(ColorLayerGlyph(name: name, layer: layer, paletteIndex: 0xffff))
                    case .component(let component):
                        guard let gid = ids[component.ref] else {
                            throw ColorExportError.reference(glyph.name, component.ref)
                        }
                        children.append(.component(gid, component.transform))
                    }
                }
                paints.append((baseID, children))
            }
            guard base.count + layerGlyphs.count <= 65535 else { throw ColorExportError.capacity }
            ordered = base + layerGlyphs.map { Glyph(name: $0.name) }
            names = productionNames(for: ordered)
        }
    }

    /// The tables both outline flavors share: cmap, head, hhea, hmtx, name,
    /// OS/2, gasp, meta and the color tables.
    static func commonTables(info: ExportInfo, set: GlyphSet, metrics: [GlyphMetrics],
                             bbox: (Int, Int, Int, Int), font: FontDocument, master: FontMaster, cff: Bool = false) throws -> [(String, Data)] {
        var cmapMap: [UInt32: Int] = [:]
        for (i, glyph) in set.ordered.enumerated() {
            guard let glyph, i > 0 else { continue }
            for u in glyph.unicodes where cmapMap[u] == nil { cmapMap[u] = i }
        }
        var hmtx = Data()
        for m in metrics {
            hmtx.u16(UInt16(clamping: m.advance))
            hmtx.i16(Int16(clamping: m.lsb))
        }
        var tables: [(String, Data)] = [
            ("OS/2", makeOS2(info: info, metrics: metrics, cmap: cmapMap)), ("cmap", makeCmap(cmapMap)),
            ("head", makeHead(info: info, bbox: bbox, cff: cff)), ("hhea", makeHhea(info: info, metrics: metrics)),
            ("hmtx", hmtx), ("name", makeName(info: info)),
        ]
        if let gasp = makeGasp(info: info) { tables.append(("gasp", gasp)) }
        if let meta = makeMeta(info: info) { tables.append(("meta", meta)) }
        var legacy: Data?
        if !set.colorLayers.isEmpty {
            let gid = Dictionary(set.ordered.enumerated().compactMap { i, g in g.map { ($0.name, i) } }) { first, _ in first }
            legacy = makeCOLR(set.colorLayers.map { entry in
                (gid[entry.base] ?? 0, entry.layers.map { (gid[$0.name] ?? 0, $0.paletteIndex) })
            })
        }
        if !set.paints.isEmpty {
            var builder = ColorPaintTables(palettes: font.colorPalettes)
            let generated = try builder.build(set.paints, legacy: legacy)
            tables.append(("COLR", generated.colr))
            tables.append(("CPAL", generated.cpal))
        } else if let legacy {
            tables.append(("COLR", legacy))
            tables.append(("CPAL", makeCPAL(font.colorPalettes)))
        }
        tables += verticalTables(font: font, master: master, set: set, metrics: metrics, cff: cff)
        return tables
    }

    /// Names for `post`: the glyph name when it is a valid PostScript name
    /// (letters, digits, `.`, `_`; at most 63 characters; no leading digit),
    /// else `uniXXXX`/`uXXXXX` from its Unicode value, else `glyphN`.
    static func productionNames(for ordered: [Glyph?]) -> [String] {
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._")
        var used = Set<String>()
        return ordered.enumerated().map { gid, glyph in
            var name = gid == 0 ? ".notdef" : "glyph\(gid)"
            if let glyph, gid > 0 {
                let valid = glyph.name.count <= 63 && glyph.name.allSatisfy(allowed.contains)
                    && !(glyph.name.first?.isNumber ?? true)
                if valid {
                    name = glyph.name
                } else if let u = glyph.unicode {
                    name = u <= 0xFFFF ? String(format: "uni%04X", u) : String(format: "u%05X", u)
                }
            }
            if !used.insert(name).inserted {
                name = "glyph\(gid)"
                used.insert(name)
            }
            return name
        }
    }

    /// A box with a counter, half an em wide, from descender to ascender (as ufo2ft draws it).
    static func notdefOutline(_ info: ExportInfo) -> [[QuadPoint]] {
        let width = otRound(Double(info.unitsPerEm) * 0.5)
        let stroke = otRound(Double(info.unitsPerEm) * 0.05)
        func box(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int) -> [QuadPoint] {
            [(x0, y0), (x1, y0), (x1, y1), (x0, y1)].map {
                QuadPoint(x: Double($0.0), y: Double($0.1), onCurve: true)
            }
        }
        // PostScript direction like any source outline: outer counter-clockwise, counter clockwise.
        return [
            box(stroke, info.descender, width - stroke, info.ascender),
            QuadraticConverter.reversed(
                box(2 * stroke, info.descender + stroke, width - 2 * stroke, info.ascender - stroke)),
        ]
    }

    // MARK: - Glyph encoding

    /// Rounds to integer units, drops repeated points and the closing duplicate.
    private static func normalize(_ contour: [QuadPoint]) -> [QuadPoint]? {
        var points: [QuadPoint] = []
        for p in contour {
            let rounded = QuadPoint(x: Double(otRound(p.x)), y: Double(otRound(p.y)), onCurve: p.onCurve)
            if let last = points.last, last.x == rounded.x, last.y == rounded.y {
                // Keep a single point; on-curve wins over a coincident handle.
                if rounded.onCurve { points[points.count - 1].onCurve = true }
                continue
            }
            points.append(rounded)
        }
        if points.count > 1, let first = points.first, let last = points.last,
           first.x == last.x, first.y == last.y {
            if last.onCurve { points[0].onCurve = true }
            points.removeLast()
        }
        return points.count >= 3 ? points : nil
    }

    private struct EncodedGlyph {
        var data: Data
        var bbox: (minX: Int, minY: Int, maxX: Int, maxY: Int)
    }

    private static func encodeSimpleGlyph(contours: [[QuadPoint]], instructions: Data) throws -> EncodedGlyph {
        var allPoints: [(x: Int, y: Int, onCurve: Bool)] = []
        var endPts: [UInt16] = []
        for contour in contours {
            for p in contour {
                allPoints.append((Int(p.x), Int(p.y), p.onCurve))
            }
            endPts.append(UInt16(allPoints.count - 1))
        }
        guard !allPoints.isEmpty else { throw TTFExportError.invalidOutline }

        // Like fontTools, the bounding box covers off-curve points too.
        let xs = allPoints.map(\.x)
        let ys = allPoints.map(\.y)
        let minX = xs.min()!, minY = ys.min()!, maxX = xs.max()!, maxY = ys.max()!

        var data = Data()
        data.i16(Int16(clamping: contours.count))
        data.i16(Int16(clamping: minX))
        data.i16(Int16(clamping: minY))
        data.i16(Int16(clamping: maxX))
        data.i16(Int16(clamping: maxY))
        for e in endPts { data.u16(e) }
        data.u16(UInt16(instructions.count))
        data.append(instructions)
        for point in allPoints { data.append(point.onCurve ? 0x01 : 0x00) } // full coordinates

        var previousX = 0
        for point in allPoints {
            data.i16(Int16(clamping: point.x - previousX))
            previousX = point.x
        }
        var previousY = 0
        for point in allPoints {
            data.i16(Int16(clamping: point.y - previousY))
            previousY = point.y
        }
        return EncodedGlyph(data: data, bbox: (minX, minY, maxX, maxY))
    }

    /// Signed area of the control polygon (positive = counter-clockwise).
    static func signedArea(_ contour: [QuadPoint]) -> Double {
        var area = 0.0
        for i in contour.indices {
            let a = contour[i], b = contour[(i + 1) % contour.count]
            area += a.x * b.y - b.x * a.y
        }
        return area / 2
    }
}
