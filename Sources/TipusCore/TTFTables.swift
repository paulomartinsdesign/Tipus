import Foundation

/// Advance width and outline bounds of one exported glyph (no bounds when empty).
struct GlyphMetrics {
    var advance: Int
    var bbox: (minX: Int, minY: Int, maxX: Int, maxY: Int)?
    var lsb: Int { bbox?.minX ?? 0 }
}

extension TTFExporter {

    // MARK: - Tables

    /// `cff`: flags without "integer ppem" and short loca format, as ufo2ft writes them for CFF fonts.
    static func makeHead(info: ExportInfo, bbox: (Int, Int, Int, Int), cff: Bool = false) -> Data {
        var d = Data()
        d.u32(0x00010000) // version
        d.u32(UInt32(clamping: otRound(info.fontRevision * 65536))) // fontRevision (Fixed)
        d.u32(0) // checkSumAdjustment
        d.u32(0x5F0F3CF5) // magic
        d.u16(cff ? 0x0003 : 0x000B) // flags: baseline at 0, lsb at x=0 (TrueType: integer ppem)
        d.u16(UInt16(clamping: info.unitsPerEm))
        let now = UInt64(Date().timeIntervalSince1970 + 2082844800)
        d.u64(now) // created (longDateTime, 64-bit)
        d.u64(now) // modified (longDateTime, 64-bit)
        d.i16(Int16(clamping: bbox.0))
        d.i16(Int16(clamping: bbox.1))
        d.i16(Int16(clamping: bbox.2))
        d.i16(Int16(clamping: bbox.3))
        d.u16((info.isBold ? 1 : 0) | (info.isItalic ? 2 : 0)) // macStyle
        d.u16(6) // lowestRecPPEM
        d.i16(2) // fontDirectionHint
        d.i16(cff ? 0 : 1) // indexToLocFormat (TrueType: long)
        d.i16(0) // glyphDataFormat
        return d
    }

    static func makeHhea(info: ExportInfo, metrics: [GlyphMetrics]) -> Data {
        let inked = metrics.compactMap { m in m.bbox.map { (m.advance, $0) } }
        var d = Data()
        d.u32(0x00010000)
        d.i16(Int16(clamping: info.hheaAscender))
        d.i16(Int16(clamping: info.hheaDescender))
        d.i16(Int16(clamping: info.hheaLineGap))
        d.u16(UInt16(clamping: metrics.map(\.advance).max() ?? 0))
        d.i16(Int16(clamping: inked.map { $0.1.minX }.min() ?? 0)) // minLeftSideBearing
        d.i16(Int16(clamping: inked.map { $0.0 - $0.1.maxX }.min() ?? 0)) // minRightSideBearing
        d.i16(Int16(clamping: inked.map { $0.1.maxX }.max() ?? 0)) // xMaxExtent (lsb + width)
        d.i16(Int16(clamping: info.caretSlopeRise))
        d.i16(Int16(clamping: info.caretSlopeRun))
        d.i16(0) // caretOffset
        d.i16(0); d.i16(0); d.i16(0); d.i16(0) // reserved
        d.i16(0) // metricDataFormat
        d.u16(UInt16(clamping: metrics.count)) // numberOfHMetrics
        return d
    }

    static func makeMaxp(numGlyphs: Int, maxPoints: Int, maxContours: Int, maxInstructions: Int) -> Data {
        var d = Data()
        d.u32(0x00010000)
        d.u16(UInt16(clamping: numGlyphs))
        d.u16(UInt16(clamping: maxPoints))
        d.u16(UInt16(clamping: maxContours))
        d.u16(0) // maxCompositePoints
        d.u16(0) // maxCompositeContours
        d.u16(2) // maxZones
        d.u16(0) // maxTwilightPoints
        d.u16(0) // maxStorage
        d.u16(0) // maxFunctionDefs
        d.u16(0) // maxInstructionDefs
        d.u16(maxInstructions > 0 ? 1 : 0) // maxStackElements
        d.u16(UInt16(maxInstructions)) // maxSizeOfInstructions
        d.u16(0) // maxComponentElements
        d.u16(0) // maxComponentDepth
        return d
    }

    static func makeName(info: ExportInfo) -> Data {
        var storage = Data()
        var records = Data()
        let items = info.nameRecords
        for record in items {
            let bytes = record.encoded
            records.u16(record.platform)
            records.u16(record.encoding)
            records.u16(record.language)
            records.u16(record.id)
            records.u16(UInt16(clamping: bytes.count))
            records.u16(UInt16(clamping: storage.count))
            storage.append(bytes)
        }
        var d = Data()
        d.u16(0) // format
        d.u16(UInt16(items.count))
        d.u16(UInt16(6 + items.count * 12))
        d.append(records)
        d.append(storage)
        return d
    }

    /// Format 2: keeps glyph names, using the standard Macintosh order where possible.
    static func makePost(info: ExportInfo, glyphNames: [String]) -> Data {
        var d = Data()
        d.u32(0x00020000)
        d.u32(UInt32(bitPattern: Int32(clamping: Int((info.italicAngle * 65536).rounded())))) // italicAngle (Fixed)
        d.i16(Int16(clamping: info.underlinePosition))
        d.i16(Int16(clamping: info.underlineThickness))
        d.u32(info.isFixedPitch ? 1 : 0)
        d.u32(0); d.u32(0); d.u32(0); d.u32(0) // memory usage hints
        d.u16(UInt16(clamping: glyphNames.count))
        var standard: [String: Int] = [:]
        for (i, name) in OpenTypeData.standardMacGlyphNames.enumerated() { standard[name] = i }
        var extra: [String] = []
        for name in glyphNames {
            if let index = standard[name] {
                d.u16(UInt16(index))
            } else {
                d.u16(UInt16(258 + extra.count))
                extra.append(name)
            }
        }
        for name in extra {
            let bytes = Array(name.utf8.prefix(255))
            d.append(UInt8(bytes.count))
            d.append(contentsOf: bytes)
        }
        return d
    }

    static func makeOS2(info: ExportInfo, metrics: [GlyphMetrics], cmap: [UInt32: Int]) -> Data {
        var d = Data()
        let widths = metrics.map(\.advance).filter { $0 > 0 }
        let avg = widths.isEmpty ? 0 : otRound(Double(widths.reduce(0, +)) / Double(widths.count))
        let codes = cmap.keys.sorted()
        let unicodes = Set(codes)
        let first = UInt16(clamping: Int(codes.first ?? 0))
        let last = UInt16(clamping: Int(codes.last ?? 0))
        var fsSelection: UInt16 = info.isBold || info.isItalic
            ? (info.isItalic ? 0x0001 : 0) | (info.isBold ? 0x0020 : 0)
            : 0x0040 // REGULAR
        if info.useTypoMetrics { fsSelection |= 0x0080 }

        d.u16(4) // version
        d.i16(Int16(clamping: avg)) // xAvgCharWidth
        d.u16(UInt16(clamping: info.weightClass))
        d.u16(UInt16(clamping: info.widthClass))
        d.u16(UInt16(clamping: info.fsType))
        for (size, offsetX, offsetY) in [(info.subscriptSize, info.subscriptOffsetX, info.subscriptOffsetY),
                                         (info.superscriptSize, info.superscriptOffsetX, info.superscriptOffsetY)] {
            // ySubscript* then ySuperscript*: x size, y size, x offset, y offset
            d.i16(Int16(clamping: size.x))
            d.i16(Int16(clamping: size.y))
            d.i16(Int16(clamping: offsetX))
            d.i16(Int16(clamping: offsetY))
        }
        d.i16(Int16(clamping: info.strikeoutSize))
        d.i16(Int16(clamping: info.strikeoutPosition))
        d.i16(Int16(clamping: info.familyClass)) // sFamilyClass
        d.append(contentsOf: info.panose.map { UInt8(clamping: $0) }) // panose
        for word in OS2Ranges.words(info.unicodeRangeBits ?? OS2Ranges.unicodeRangeBits(unicodes), count: 4) { d.u32(word) }
        d.append(contentsOf: Array((info.vendorID + "    ").utf8.prefix(4))) // achVendID
        d.u16(fsSelection)
        d.u16(first) // usFirstCharIndex
        d.u16(last) // usLastCharIndex
        d.i16(Int16(clamping: info.typoAscender))
        d.i16(Int16(clamping: info.typoDescender))
        d.i16(Int16(clamping: info.typoLineGap))
        d.u16(UInt16(clamping: info.winAscent))
        d.u16(UInt16(clamping: info.winDescent))
        for word in OS2Ranges.words(info.codePageBits ?? OS2Ranges.codePageBits(unicodes), count: 2) { d.u32(word) }
        d.i16(Int16(clamping: info.xHeight))
        d.i16(Int16(clamping: info.capHeight))
        d.u16(0) // usDefaultChar
        d.u16(32) // usBreakChar (always the space, as ufo2ft writes it)
        d.u16(0) // usMaxContext (no GSUB/GPOS yet)
        return d
    }

    /// meta version 1: header, data maps, then the data in tag order.
    static func makeMeta(info: ExportInfo) -> Data? {
        guard !info.meta.isEmpty else { return nil }
        var d = Data()
        var offset = 16 + info.meta.count * 12
        d.u32(1); d.u32(0); d.u32(UInt32(offset)); d.u32(UInt32(info.meta.count))
        for entry in info.meta {
            d.append(contentsOf: Array(entry.tag.utf8.prefix(4)))
            d.u32(UInt32(offset)); d.u32(UInt32(entry.data.count))
            offset += entry.data.count
        }
        for entry in info.meta { d.append(entry.data) }
        return d
    }

    /// Version 1 only when a record uses the symmetric-smoothing flags (as fontTools does).
    static func makeGasp(info: ExportInfo) -> Data? {
        guard !info.gasp.isEmpty else { return nil }
        var d = Data()
        d.u16(info.gasp.contains { $0.behavior & ~3 != 0 } ? 1 : 0)
        d.u16(UInt16(info.gasp.count))
        for record in info.gasp {
            d.u16(UInt16(clamping: record.maxPPEM))
            d.u16(UInt16(clamping: record.behavior))
        }
        return d
    }

    static func makeCmap(_ map: [UInt32: Int]) -> Data {
        let bmp = map.filter { $0.key <= 0xFFFF }.sorted { $0.key < $1.key }
        let all = map.sorted { $0.key < $1.key }

        // Format 4 groups.
        var groups: [(start: UInt16, end: UInt16, delta: UInt16)] = []
        var i = 0
        while i < bmp.count {
            let startCode = UInt16(bmp[i].key)
            let startGID = bmp[i].value
            var j = i + 1
            while j < bmp.count {
                let code = UInt16(bmp[j].key)
                let gid = bmp[j].value
                let prevCode = UInt16(bmp[j - 1].key)
                let prevGID = bmp[j - 1].value
                if code == prevCode + 1 && gid == prevGID + 1 { j += 1 } else { break }
            }
            let endCode = UInt16(bmp[j - 1].key)
            let delta = UInt16(truncatingIfNeeded: startGID - Int(startCode))
            groups.append((startCode, endCode, delta))
            i = j
        }
        let segCount = groups.count + 1
        var format4 = Data()
        let length = 16 + segCount * 8
        format4.u16(4)
        format4.u16(UInt16(clamping: length))
        format4.u16(0)
        format4.u16(UInt16(segCount * 2))
        let pow2 = largestPowerOfTwo(segCount)
        let searchRange = 2 * pow2
        format4.u16(UInt16(searchRange))
        format4.u16(UInt16(log2(Double(pow2))))
        format4.u16(UInt16((segCount - pow2) * 2))
        for g in groups { format4.u16(g.end) }
        format4.u16(0xFFFF)
        format4.u16(0) // reservedPad
        for g in groups { format4.u16(g.start) }
        format4.u16(0xFFFF)
        for g in groups { format4.u16(g.delta) }
        format4.u16(1)
        for _ in groups { format4.u16(0) }
        format4.u16(0)

        // Format 12 groups (all mappings).
        var groups12: [(UInt32, UInt32, UInt32)] = []
        var k = 0
        while k < all.count {
            let startCode = all[k].key
            let startGID = UInt32(all[k].value)
            var l = k + 1
            while l < all.count {
                if all[l].key == all[l - 1].key + 1 && all[l].value == all[l - 1].value + 1 { l += 1 } else { break }
            }
            groups12.append((startCode, all[l - 1].key, startGID))
            k = l
        }
        var format12 = Data()
        format12.u16(12)
        format12.u16(0)
        format12.u32(UInt32(16 + groups12.count * 12))
        format12.u32(0)
        format12.u32(UInt32(groups12.count))
        for g in groups12 {
            format12.u32(g.0); format12.u32(g.1); format12.u32(g.2)
        }

        let headerSize = 4 + 8 * 2
        let format4Offset = headerSize
        let format12Offset = format4Offset + format4.count
        var d = Data()
        d.u16(0)
        d.u16(2)
        d.u16(3); d.u16(1); d.u32(UInt32(format4Offset))
        d.u16(3); d.u16(10); d.u32(UInt32(format12Offset))
        d.append(format4)
        d.append(format12)
        return d
    }

    static func largestPowerOfTwo(_ n: Int) -> Int {
        var p = 1
        while p * 2 <= n { p *= 2 }
        return p
    }

    /// An sfnt file: 0x00010000 for TrueType outlines, 'OTTO' (0x4F54544F) for CFF.
    static func assemble(tables: [(String, Data)], sfntVersion: UInt32 = 0x00010000) -> Data {
        let numTables = tables.count
        let directorySize = 12 + 16 * numTables
        var offsets: [Int] = []
        var cursor = directorySize
        for (_, data) in tables {
            cursor = (cursor + 3) & ~3
            offsets.append(cursor)
            cursor += data.count
        }
        let totalSize = (cursor + 3) & ~3

        var font = Data(count: totalSize)
        // sfnt header
        font.writeU32(sfntVersion, at: 0)
        font.writeU16(UInt16(numTables), at: 4)
        let pow2 = largestPowerOfTwo(numTables)
        font.writeU16(UInt16(pow2 * 16), at: 6)
        font.writeU16(UInt16(log2(Double(pow2))), at: 8)
        font.writeU16(UInt16((numTables - pow2) * 16), at: 10)

        for (i, table) in tables.enumerated() {
            let tagData = Data(table.0.utf8)
            let tag = tagData.count == 4 ? table.0 : String(repeating: " ", count: 4 - tagData.count) + table.0
            let tagBytes = Array(tag.utf8.prefix(4))
            let recordOffset = 12 + 16 * i
            for b in 0..<4 { font[recordOffset + b] = tagBytes[b] }
            let checksum = checksum(table.1)
            font.writeU32(checksum, at: recordOffset + 4)
            font.writeU32(UInt32(offsets[i]), at: recordOffset + 8)
            font.writeU32(UInt32(table.1.count), at: recordOffset + 12)
            font.replaceSubrange(offsets[i]..<(offsets[i] + table.1.count), with: table.1)
        }

        // checksum adjustment
        let sum = checksum(font)
        let adjustment = 0xB1B0AFBA &- sum
        if let headIndex = tables.firstIndex(where: { $0.0 == "head" }) {
            font.writeU32(adjustment, at: offsets[headIndex] + 8)
        }
        return font
    }

    static func checksum(_ data: Data) -> UInt32 {
        var sum: UInt32 = 0
        var i = 0
        let bytes = [UInt8](data)
        while i < bytes.count {
            var word: UInt32 = 0
            for j in 0..<4 {
                word <<= 8
                if i + j < bytes.count { word |= UInt32(bytes[i + j]) }
            }
            sum = sum &+ word
            i += 4
        }
        return sum
    }
}

// MARK: - Binary helpers

extension Data {
    mutating func u16(_ value: UInt16) {
        append(UInt8(value >> 8))
        append(UInt8(value & 0xFF))
    }
    mutating func i16(_ value: Int16) {
        u16(UInt16(bitPattern: value))
    }
    mutating func u32(_ value: UInt32) {
        append(UInt8((value >> 24) & 0xFF))
        append(UInt8((value >> 16) & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
        append(UInt8(value & 0xFF))
    }
    mutating func u64(_ value: UInt64) {
        u32(UInt32((value >> 32) & 0xFFFF_FFFF))
        u32(UInt32(value & 0xFFFF_FFFF))
    }
    mutating func writeU16(_ value: UInt16, at offset: Int) {
        self[offset] = UInt8(value >> 8)
        self[offset + 1] = UInt8(value & 0xFF)
    }
    mutating func writeU32(_ value: UInt32, at offset: Int) {
        self[offset] = UInt8((value >> 24) & 0xFF)
        self[offset + 1] = UInt8((value >> 16) & 0xFF)
        self[offset + 2] = UInt8((value >> 8) & 0xFF)
        self[offset + 3] = UInt8(value & 0xFF)
    }
}
