import CoreText
import Foundation

enum FontImportError: LocalizedError {
    case invalid, collection, noOutlines, tooLarge

    var errorDescription: String? {
        switch self {
        case .invalid: return "A fonte TTF ou OTF está incompleta ou contém dados inválidos."
        case .collection: return "Este arquivo é uma coleção. Abra uma fonte individual em TTF ou OTF."
        case .noOutlines: return "Não há contornos vetoriais TrueType ou CFF editáveis nesta fonte."
        case .tooLarge: return "Esta fonte excede os limites de tamanho ou complexidade do importador."
        }
    }
}

/// A bounds-checked, big-endian view. Offsets are always relative to the
/// current table, subtable or individual glyph, never the surrounding file.
struct FontBytes {
    private let bytes: Data
    var count: Int { bytes.count }
    init(_ data: Data) { bytes = data }

    func slice(_ offset: Int, _ length: Int? = nil) throws -> FontBytes {
        let n = length ?? count - offset
        guard offset >= 0, n >= 0, n <= count, offset <= count - n else { throw FontImportError.invalid }
        let start = bytes.startIndex + offset
        return FontBytes(bytes[start..<(start + n)])
    }

    func byte(_ i: Int) throws -> Int {
        guard i >= 0, i < count else { throw FontImportError.invalid }
        return Int(bytes[bytes.startIndex + i])
    }

    func word(_ i: Int) throws -> Int { try byte(i) << 8 | byte(i + 1) }
    func signed(_ i: Int) throws -> Int { Int(Int16(truncatingIfNeeded: try word(i))) }
    func long(_ i: Int) throws -> Int { try word(i) << 16 | word(i + 2) }
    func tag(_ i: Int) throws -> String { String(decoding: try slice(i, 4).bytes, as: UTF8.self) }
}

/// Read a single sfnt face without installing it or looking it up by name.
/// Keep the GID order, including components and alternates outside the cmap.
enum CompiledFont {
    static func read(url: URL) throws -> FontDocument {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let size = try file.seekToEnd()
        guard size <= 128 * 1024 * 1024 else { throw FontImportError.tooLarge }
        try file.seek(toOffset: 0)
        guard let data = try file.read(upToCount: Int(size)), data.count == size else {
            throw FontImportError.invalid
        }
        let bytes = FontBytes(data)
        switch try bytes.long(0) {
        case 0x74746366: throw FontImportError.collection
        case 0x00010000, 0x74727565, 0x4f54544f: break // TrueType, 'true', 'OTTO'
        default: throw FontImportError.invalid
        }
        var tables: [String: FontBytes] = [:]
        let tableCount = try bytes.word(4)
        guard (1...4095).contains(tableCount) else { throw FontImportError.invalid }
        for index in 0..<tableCount {
            let p = 12 + 16 * index
            let tag = try bytes.tag(p)
            guard tables[tag] == nil else { throw FontImportError.invalid }
            tables[tag] = try bytes.slice(bytes.long(p + 8), bytes.long(p + 12))
        }
        guard let head = tables["head"], let maxp = tables["maxp"],
              let hhea = tables["hhea"], let hmtx = tables["hmtx"],
              try head.long(12) == 0x5f0f3cf5 else { throw FontImportError.invalid }
        let upm = try head.word(18), count = try maxp.word(4), metrics = try hhea.word(34)
        guard (16...16384).contains(upm), metrics > 0, metrics <= count,
              hmtx.count >= 2 * (metrics + count) else { throw FontImportError.invalid }
        guard tables["glyf"] != nil || tables["CFF "] != nil || tables["CFF2"] != nil else {
            throw FontImportError.noOutlines
        }
        guard let provider = CGDataProvider(data: data as CFData), let cg = CGFont(provider),
              cg.numberOfGlyphs == count, cg.unitsPerEm == upm else { throw FontImportError.invalid }
        let ct = CTFontCreateWithGraphicsFont(cg, CGFloat(upm), nil, nil)
        let codes = try characterMap(tables["cmap"], count: count)
        let postVersion = try tables["post"]?.long(0)
        let hasNames = tables["glyf"] == nil || (postVersion != nil && postVersion != 0x00030000)
        let names = glyphNames(cg, codes: codes, hasNames: hasNames)
        let style = (CTFontCopyName(ct, kCTFontStyleNameKey) as String?) ?? "Regular"
        let os2 = tables["OS/2"]
        func height(_ offset: Int, _ measured: CGFloat, _ fallback: Double) -> Double {
            if let os2, (try? os2.word(0)) ?? 0 >= 2, let n = try? os2.signed(offset), n > 0 { return Double(n) }
            return measured > 0 && measured.isFinite ? Double(measured) : (fallback * Double(upm)).rounded()
        }
        var master = try FontMaster(id: UUID().uuidString, name: style,
                                    ascender: Double(hhea.signed(4)), capHeight: height(88, CTFontGetCapHeight(ct), 0.7),
                                    descender: Double(hhea.signed(6)), xHeight: height(86, CTFontGetXHeight(ct), 0.5))
        // Keep both typographic guides and platform-specific line metrics.
        func parameter(_ name: String, _ value: Int) {
            master.customParameters.append(CustomParameter(name: name, value: .number(String(value))))
        }
        try parameter("hheaAscender", hhea.signed(4))
        try parameter("hheaDescender", hhea.signed(6))
        try parameter("hheaLineGap", hhea.signed(8))
        if let os2, os2.count >= 78 {
            let ascender = try os2.signed(68), descender = try os2.signed(70)
            if ascender > 0 && descender <= 0 {
                master.ascender = Double(ascender)
                master.descender = Double(descender)
            }
            try parameter("typoLineGap", os2.signed(72))
            try parameter("winAscent", os2.word(74))
            try parameter("winDescent", os2.word(76))
            try parameter("weightClass", os2.word(4))
            try parameter("widthClass", os2.word(6))
            try parameter("Use Typo Metrics", os2.word(62) & 128 == 0 ? 0 : 1)
        }
        if let post = tables["post"], post.count >= 16 {
            try parameter("underlinePosition", post.signed(8))
            try parameter("underlineThickness", post.signed(10))
            try parameter("isFixedPitch", post.long(12) == 0 ? 0 : 1)
        }
        let angle = CTFontGetSlantAngle(ct)
        if angle.isFinite && angle != 0 { master.extra["italicAngle"] = .number(String(Double(-angle))) }
        let revision = try head.long(4)
        var font = FontDocument(familyName: CTFontCopyFamilyName(ct) as String, unitsPerEm: upm,
                                versionMajor: revision >> 16, versionMinor: Int((Double(revision & 65535) * 1000 / 65536).rounded()),
                                masters: [master])
        let properties: [(FontProperty, CFString)] = [
            (.copyrights, kCTFontCopyrightNameKey), (.licenses, kCTFontLicenseNameKey),
            (.licenseURL, kCTFontLicenseURLNameKey), (.trademarks, kCTFontTrademarkNameKey),
            (.manufacturers, kCTFontManufacturerNameKey), (.manufacturerURL, kCTFontVendorURLNameKey),
            (.designers, kCTFontDesignerNameKey), (.designerURL, kCTFontDesignerURLNameKey),
            (.descriptions, kCTFontDescriptionNameKey)
        ]
        for (property, key) in properties {
            font.setProperty(property, CTFontCopyName(ct, key) as String?)
        }
        if let vendor = try? os2?.tag(58), vendor.utf8.allSatisfy({ (32...126).contains($0) }) {
            font.setProperty(.vendorID, vendor)
        }

        if let flags = try os2?.word(8) {
            let bits = (0..<16).filter { flags & (1 << $0) != 0 }
            font.customParameters.append(CustomParameter(name: "fsType", value: .array(bits.map { .number(String($0)) })))
        }

        let outlines = try TrueTypeImport(tables: tables, count: count, metrics: metrics)
        var remaining = 5_000_000
        font.glyphs.reserveCapacity(count)
        for gid in 0..<count {
            let width = try hmtx.word(4 * min(gid, metrics - 1))
            var layer = Layer(layerId: master.id, width: Double(width))
            let decoded = try outlines?.read(gid, names: names, into: &layer, remaining: &remaining)
            if decoded != true {
                layer.paths = try paths(ct, gid: gid, remaining: &remaining)
            }
            var glyph = Glyph(name: names[gid], layers: [layer])
            glyph.unicodes = codes[gid]
            font.glyphs.append(glyph)
        }
        guard font.glyphs.contains(where: { !$0.layers[0].paths.isEmpty }) else { throw FontImportError.noOutlines }
        try outlines?.validateComponents(font.glyphs)
        OpenTypeLayoutImport.apply(tables, to: &font, master: master.id, names: names)
        return font
    }

    private static func glyphNames(_ cg: CGFont, codes: [[UInt32]], hasNames: Bool) -> [String] {
        var used = Set<String>()
        return codes.indices.map { gid in
            let original = hasNames ? cg.name(for: CGGlyph(gid)) as String? : nil
            var name = codes[gid].first.map(GlyphData.name(for:)) ?? "gid\(gid)"
            if let original, !original.isEmpty, original.utf8.count <= 255, original != ".", original != "..",
               original.utf8.allSatisfy({ (33...126).contains($0) && !"[](){}<>/%\\@;".utf8.contains($0) }) {
                name = original
            }
            if gid == 0 { name = ".notdef" }
            while !used.insert(name).inserted { name += ".\(gid)" }
            return name
        }
    }

    /// Keep aliases. Prefer the full Unicode repertoire to the BMP subtable.
    private static func characterMap(_ cmap: FontBytes?, count: Int) throws -> [[UInt32]] {
        var result = [[UInt32]](repeating: [], count: count)
        guard let cmap else { return result }
        var best: (rank: Int, table: FontBytes)?
        for i in 0..<(try cmap.word(2)) {
            let p = 4 + 8 * i, platform = try cmap.word(p), encoding = try cmap.word(p + 2)
            guard platform == 0 || (platform == 3 && [0, 1, 10].contains(encoding)) else { continue }
            let sub = try cmap.slice(cmap.long(p + 4)), format = try sub.word(0)
            guard [0, 4, 6, 10, 12, 13].contains(format) else { continue }
            let rank = (format >= 10 ? 10 : format == 4 ? 5 : 0) + (platform == 0 ? 1 : encoding == 0 ? 0 : 2)
            if rank > best?.rank ?? -1 { best = (rank, sub) }
        }
        guard let sub = best?.table else { return result }
        let format = try sub.word(0)
        let t = try sub.slice(0, format >= 10 ? sub.long(4) : sub.word(2))
        func add(_ code: Int, _ gid: Int) {
            if gid > 0, gid < count, Unicode.Scalar(code) != nil { result[gid].append(UInt32(code)) }
        }
        var previous = -1
        switch format {
        case 4:
            let n = try t.word(6) / 2
            for i in 0..<n {
                let end = try t.word(14 + 2 * i), start = try t.word(16 + 2 * (i + n))
                guard start <= end, start > previous else { throw FontImportError.invalid }
                previous = end
                let delta = try t.signed(16 + 2 * (i + 2 * n))
                let offset = 16 + 2 * (i + 3 * n), range = try t.word(offset)
                for code in start...end where code != 0xffff {
                    let raw = range == 0 ? code : try t.word(offset + range + 2 * (code - start))
                    if range == 0 || raw != 0 { add(code, (raw + delta) & 0xffff) }
                }
            }
        case 12, 13:
            for i in 0..<(try t.long(12)) {
                let p = 16 + 12 * i, start = try t.long(p), end = try t.long(p + 4)
                guard start <= end, start > previous, end <= 0x10ffff else { throw FontImportError.invalid }
                previous = end
                let gid = try t.long(p + 8)
                for code in start...end { add(code, gid + (format == 12 ? code - start : 0)) }
            }
        case 6, 10:
            let start = try format == 6 ? t.word(6) : t.long(12)
            let length = try format == 6 ? t.word(8) : t.long(16)
            guard start + length <= 0x110000 else { throw FontImportError.invalid }
            for i in 0..<length { add(start + i, try t.word((format == 6 ? 10 : 20) + 2 * i)) }
        default:
            for code in 0..<256 { add(code, try t.byte(6 + code)) }
        }
        return result
    }

    /// Core Text decodes CFF charstrings and complex point-attached composites.
    /// Translate the closing segment to the first node's incoming segment type.
    private static func paths(_ font: CTFont, gid: Int, remaining: inout Int) throws -> [OutlinePath] {
        guard let path = CTFontCreatePathForGlyph(font, CGGlyph(gid), nil) else { return [] }
        var result: [OutlinePath] = [], nodes: [Node] = []
        var budget = remaining, invalid = false
        func finish() {
            guard let first = nodes.first else { return }
            if nodes.count > 1, let last = nodes.last, last.point == first.point {
                nodes[0].type = last.type
                nodes.removeLast()
            }
            result.append(contour(nodes))
            nodes = []
        }
        func add(_ p: CGPoint, _ type: NodeType) {
            budget -= 1
            guard budget >= 0, abs(p.x) < 10_000_000, abs(p.y) < 10_000_000 else { invalid = true; return }
            nodes.append(Node(x: p.x, y: p.y, type: type))
        }
        path.applyWithBlock { pointer in
            let element = pointer.pointee, p = element.points
            switch element.type {
            case .moveToPoint: finish(); add(p[0], .line)
            case .addLineToPoint: add(p[0], .line)
            case .addQuadCurveToPoint: add(p[0], .offcurve); add(p[1], .qcurve)
            case .addCurveToPoint: add(p[0], .offcurve); add(p[1], .offcurve); add(p[2], .curve)
            case .closeSubpath: finish()
            @unknown default: invalid = true
            }
        }
        if invalid { throw FontImportError.tooLarge }
        finish()
        remaining = budget
        return result
    }

    /// Infer tangent joins without moving a point. The original editor's
    /// smooth/corner flags are not part of the compiled outline.
    static func contour(_ nodes: [Node]) -> OutlinePath {
        var path = OutlinePath(closed: true, nodes: nodes)
        for i in nodes.indices where nodes[i].type.isOnCurve {
            let a = nodes[(i + nodes.count - 1) % nodes.count], b = nodes[i], c = nodes[(i + 1) % nodes.count]
            guard a.type == .offcurve || c.type == .offcurve else { continue }
            let dx = b.x - a.x, dy = b.y - a.y, ex = c.x - b.x, ey = c.y - b.y
            let dot = dx * ex + dy * ey
            path.nodes[i].smooth = dot > 0 && abs(dx * ey - dy * ex) <= 0.01 * dot
        }
        return path
    }
}
