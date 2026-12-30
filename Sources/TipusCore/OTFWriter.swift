import Foundation

/// Writes a CFF-flavored OpenType font (`.otf`) from the document model:
/// cubic outlines as Type 2 charstrings, components decomposed, the
/// master's alignment zones and stems in the Private DICT, and the glyphs'
/// manual PostScript hints (stems and ghosts) in their charstrings.
public enum OTFExporter {

    public static func data(for font: FontDocument, masterID: String? = nil) throws -> Data {
        try font.checkComponentDepth()
        let font = font.withSmartComponentsDecomposed()
        guard let master = font.masters.first(where: { $0.id == masterID }) ?? font.primaryMaster else {
            throw TTFExportError.noMaster
        }
        let info = ExportInfo(font: font, master: master)
        let set = try TTFExporter.GlyphSet(font: font, master: master)

        var outlines: [[[QuadPoint]]] = []
        var advances: [Int] = []
        typealias Hints = (h: [CFFWriter.Stem], v: [CFFWriter.Stem],
                           hPoints: [CFFWriter.Stem: Set<CFFWriter.PointKey>], vPoints: [CFFWriter.Stem: Set<CFFWriter.PointKey>])
        var hints: [Hints] = []
        for glyph in set.base {
            try ExportControl.current?.check()
            if let glyph, let layer = glyph.layer(for: master.id) {
                outlines.append(font.cubicContours(of: layer, masterID: master.id))
                advances.append(otRound(layer.width))
                hints.append(layer.cffStems())
            } else {
                // A missing .notdef gets the box TrueType export draws.
                outlines.append(glyph == nil ? TTFExporter.notdefOutline(info) : [])
                advances.append(glyph == nil ? otRound(Double(info.unitsPerEm) * 0.5) : 600)
                hints.append(([], [], [:], [:]))
            }
        }
        for layer in set.layerGlyphs {
            try ExportControl.current?.check()
            outlines.append(font.cubicContours(of: layer.layer, masterID: master.id, paletteIndex: layer.paletteIndex))
            advances.append(otRound(layer.layer.width))
            hints.append(([], [], [:], [:]))
        }

        var privateValues = font.cffPrivateValues(master: master)
        // The most common width needs no width in its charstrings.
        let counts = Dictionary(advances.map { ($0, 1) }, uniquingKeysWith: +)
        let common = counts.max { ($0.value, -$0.key) < ($1.value, -$1.key) }?.key ?? 0
        privateValues.defaultWidthX = common
        privateValues.nominalWidthX = common

        var charStrings: [[UInt8]] = []
        var metrics: [GlyphMetrics] = []
        var box = (Int.max, Int.max, Int.min, Int.min)
        for ((contours, advance), stems) in zip(zip(outlines, advances), hints) {
            try ExportControl.current?.check()
            var usable = contours.compactMap(CubicConverter.rounded)
            // PostScript outer contours run counter-clockwise; a glyph drawn the
            // other way is reversed as a whole.
            if usable.reduce(0, { $0 + TTFExporter.signedArea($1) }) < 0 {
                usable = usable.map(QuadraticConverter.reversed)
            }
            let bounds = CFFWriter.bounds(usable)
            metrics.append(GlyphMetrics(advance: advance, bbox: bounds))
            if let b = bounds {
                box = (min(box.0, b.minX), min(box.1, b.minY), max(box.2, b.maxX), max(box.3, b.maxY))
            }
            charStrings.append(CFFWriter.charString(contours: usable, width: advance, privateValues: privateValues,
                                                    hStems: usable.isEmpty ? [] : stems.h,
                                                    vStems: usable.isEmpty ? [] : stems.v,
                                                    hPoints: stems.hPoints, vPoints: stems.vPoints))
        }
        if box.0 > box.2 { box = (0, 0, 0, 0) }

        let revision = info.fontRevision
        let major = Int(revision.rounded(.down))
        let minor = otRound((revision - Double(major)) * 1000)
        let top = CFFWriter.TopValues(
            fontName: info.postScriptName, version: "\(major).\(minor)",
            notice: postScriptString(info.descriptiveNames[7] ?? ""),
            copyright: postScriptString(info.descriptiveNames[0] ?? ""),
            fullName: info.fullName, familyName: info.familyName,
            isFixedPitch: info.isFixedPitch, italicAngle: info.italicAngle,
            underlinePosition: info.underlinePosition, underlineThickness: info.underlineThickness,
            unitsPerEm: info.unitsPerEm, bbox: box)
        let cff = CFFWriter.table(top: top, glyphNames: set.names, charStrings: charStrings, privateValues: privateValues)

        var maxp = Data()
        maxp.u32(0x00005000)
        maxp.u16(UInt16(clamping: set.ordered.count))
        var tables: [(String, Data)] = [("CFF ", cff), ("maxp", maxp), ("post", makePostV3(info))]
        tables += try TTFExporter.commonTables(info: info, set: set, metrics: metrics, bbox: box, font: font, master: master, cff: true)
        tables.sort { $0.0 < $1.0 }
        return TTFExporter.assemble(tables: tables, sfntVersion: 0x4F54544F)
    }

    /// post version 3: no glyph names (they are in the CFF charset).
    static func makePostV3(_ info: ExportInfo) -> Data {
        var d = Data()
        d.u32(0x00030000)
        d.u32(UInt32(bitPattern: Int32(clamping: Int((info.italicAngle * 65536).rounded()))))
        d.i16(Int16(clamping: info.underlinePosition))
        d.i16(Int16(clamping: info.underlineThickness))
        d.u32(info.isFixedPitch ? 1 : 0)
        d.u32(0); d.u32(0); d.u32(0); d.u32(0)
        return d
    }

    /// As ufo2ft stores Notice and Copyright: "©" spelled out, ASCII only.
    static func postScriptString(_ s: String) -> String {
        String(String.UnicodeScalarView(s.replacingOccurrences(of: "\u{00A9}", with: "Copyright")
            .unicodeScalars.filter { $0.value >= 0x20 && $0.value < 0x7F }))
    }
}

extension FontDocument {

    /// Cubic contours of a layer for CFF export, components decomposed (as
    /// `quadraticContours`, without the conversion to quadratics).
    public func cubicContours(of layer: Layer, masterID: String, paletteIndex: Int? = nil) -> [[QuadPoint]] {
        var result: [[QuadPoint]] = []
        appendCubicContours(layer: layer, masterID: masterID, paletteIndex: paletteIndex, into: &result, depth: 0)
        return result
    }

    private func appendCubicContours(layer: Layer, masterID: String, paletteIndex: Int?,
                                     into result: inout [[QuadPoint]], depth: Int) {
        for path in pathsApplyingCorners(of: layer) ?? layer.paths.map({ $0.erasingOpenCorners() }) {
            let contour = CubicConverter.contour(from: path)
            if !contour.isEmpty { result.append(contour) }
        }
        guard depth < 8 else { return }
        for component in layer.components {
            guard let ref = glyph(named: component.ref),
                  let refLayer = paletteIndex.flatMap({ paletteComponentLayer(ref, masterID: masterID, paletteIndex: $0) })
                    ?? ref.layer(for: masterID) else { continue }
            var sub: [[QuadPoint]] = []
            appendCubicContours(layer: refLayer, masterID: masterID, paletteIndex: paletteIndex, into: &sub, depth: depth + 1)
            let t = component.transform.count == 6 ? component.transform : [1, 0, 0, 1, 0, 0]
            let mirrored = t[0] * t[3] - t[1] * t[2] < 0
            for contour in sub {
                let moved = contour.map { QuadPoint(component.apply(x: $0.x, y: $0.y), onCurve: $0.onCurve) }
                result.append(mirrored ? QuadraticConverter.reversed(moved) : moved)
            }
        }
    }

    /// A master's alignment zones as glyphsLib reads them: Glyphs 2
    /// `alignmentZones` ("{position, size}"), else every metric except the
    /// italic angle with a non-zero overshoot (`over`).
    public func alignmentZones(of master: FontMaster) -> [(position: Double, size: Double)] {
        if let zones = master.extra["alignmentZones"]?.array {
            return zones.compactMap { zone in
                let n = FontDocument.numbers(zone)
                return n.count == 2 ? (n[0], n[1]) : nil
            }
        }
        let types = metricTypeList
        let values = master.extra["metricValues"]?.array ?? []
        return types.indices.compactMap { i -> (position: Double, size: Double)? in
            guard types[i].type != "italic angle", values.indices.contains(i), let d = values[i].dict,
                  let over = d["over"]?.text.flatMap(Double.init), over != 0 else { return nil }
            var position = d["pos"]?.text.flatMap(Double.init) ?? 0
            // The modeled metrics may have been edited since the file was read.
            if Glyphs3Metrics.modeled.contains(types[i].type),
               Glyphs3Metrics.index(of: types[i].type, in: types) == i {
                position = Glyphs3Metrics.value(of: master, type: types[i].type)
            }
            return (position, over)
        }
    }

    /// A master's horizontal and vertical stem values (Glyphs 3 `stems`, or
    /// Glyphs 2 `horizontalStems`/`verticalStems`).
    public func stemValues(of master: FontMaster) -> (horizontal: [Double], vertical: [Double]) {
        if let index = masters.firstIndex(where: { $0.id == master.id }), !stems.isEmpty {
            let values = stemValues(ofMaster: index)
            let pairs = zip(stems, values)
            return (pairs.filter { $0.0.horizontal }.map(\.1), pairs.filter { !$0.0.horizontal }.map(\.1))
        }
        func list(_ key: String) -> [Double] { (master.extra[key]?.array ?? []).compactMap { $0.text.flatMap(Double.init) } }
        return (list("horizontalStems"), list("verticalStems"))
    }

    /// The CFF Private DICT values of a master, as glyphsLib and ufo2ft build
    /// them: zones at position 0 or growing upwards are BlueValues, the
    /// others OtherBlues; BlueScale from the font's "blueScale" parameter or
    /// 3 / (4 × tallest zone); stems only when both directions have some.
    func cffPrivateValues(master: FontMaster) -> CFFWriter.PrivateValues {
        var values = CFFWriter.PrivateValues()
        var seen = Set<String>()
        let zones = alignmentZones(of: master).filter { $0.size != 0 && seen.insert("\($0.position),\($0.size)").inserted }
            .sorted { ($0.position, $0.size) < ($1.position, $1.size) }
        for zone in zones {
            let pair = [zone.position, zone.position + zone.size].sorted().map(otRound)
            if zone.position == 0 || zone.size >= 0 { values.blueValues += pair } else { values.otherBlues += pair }
        }
        // From the zones before rounding, as ufo2ft computes it from the UFO values.
        if let top = zones.map({ abs($0.size) }).max(), top > 0 { values.blueScale = 3 / (4 * top) }
        func parameter(_ name: String) -> Double? { FontDocument.parameter(extra, name)?.text.flatMap(Double.init) }
        if let v = parameter("blueScale") { values.blueScale = v }
        if let v = parameter("blueShift") { values.blueShift = otRound(v) }
        if let v = parameter("blueFuzz") { values.blueFuzz = otRound(v) }
        let stems = stemValues(of: master)
        values.stemSnapH = stems.horizontal.filter { $0 != 0 }.map(otRound)
        values.stemSnapV = stems.vertical.filter { $0 != 0 }.map(otRound)
        return values
    }
}

extension Layer {
    /// The layer's manual PostScript hints as Type 2 stems (rounded):
    /// stems from their two nodes, a top ghost as (edge, −20), a bottom
    /// ghost as (edge + 21, −21).
    func cffStems() -> (h: [CFFWriter.Stem], v: [CFFWriter.Stem],
                        hPoints: [CFFWriter.Stem: Set<CFFWriter.PointKey>], vPoints: [CFFWriter.Stem: Set<CFFWriter.PointKey>]) {
        var hPoints: [CFFWriter.Stem: Set<CFFWriter.PointKey>] = [:], vPoints = hPoints
        func key(_ ref: (path: Int, node: Int)) -> CFFWriter.PointKey {
            let n = paths[ref.path].nodes[ref.node]
            return CFFWriter.PointKey(x: otRound(n.x), y: otRound(n.y))
        }
        for (_, hint) in postScriptHints {
            let node = paths[hint.origin.path].nodes[hint.origin.node]
            let points = Set([key(hint.origin)] + (hint.target.map { [key($0)] } ?? []))
            switch hint.kind {
            case .stem:
                guard let span = hintSpan(hint) else { continue }
                let low = otRound(span.low), high = otRound(span.high)
                guard high > low else { continue }
                let stem = CFFWriter.Stem(position: low, width: high - low)
                if hint.horizontal { hPoints[stem, default: []].formUnion(points) } else { vPoints[stem, default: []].formUnion(points) }
            case .topGhost:
                hPoints[CFFWriter.Stem(position: otRound(node.y), width: -20), default: []].formUnion(points)
            case .bottomGhost:
                hPoints[CFFWriter.Stem(position: otRound(node.y) + 21, width: -21), default: []].formUnion(points)
            }
        }
        return (Array(hPoints.keys), Array(vPoints.keys), hPoints, vPoints)
    }
}
