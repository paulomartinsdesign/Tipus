import Foundation

/// Embedded OpenType (W3C Member Submission, 2008), version 0x00020001:
/// the font uncompressed and unencrypted (Flags 0) behind a little-endian
/// header with values from OS/2, head and name, and an empty RootString
/// (no site restriction).
public enum EOTWriter {

    public static func eot(fromSfnt sfnt: Data) throws -> Data {
        let font = [UInt8](sfnt)
        guard font.count >= 12 else { throw WOFFWriter.WOFFError.notAnSfnt }
        func u16(_ at: Int) -> Int { Int(font[at]) << 8 | Int(font[at + 1]) }
        func u32(_ at: Int) -> UInt32 { font[at..<at + 4].reduce(0) { $0 << 8 | UInt32($1) } }
        var tables: [String: (offset: Int, length: Int)] = [:]
        for i in 0..<u16(4) {
            let r = 12 + 16 * i
            guard r + 16 <= font.count else { throw WOFFWriter.WOFFError.notAnSfnt }
            let tag = String(bytes: font[r..<r + 4], encoding: .ascii) ?? ""
            tables[tag] = (Int(u32(r + 8)), Int(u32(r + 12)))
        }
        guard let os2 = tables["OS/2"], os2.length >= 78, let head = tables["head"],
              os2.offset + os2.length <= font.count else { throw WOFFWriter.WOFFError.notAnSfnt }
        let o = os2.offset

        /// A name (Windows, Unicode BMP, US English) as UTF-16 little-endian bytes.
        func name(_ id: Int) -> [UInt8] {
            guard let table = tables["name"] else { return [] }
            let t = table.offset, count = u16(t + 2), strings = t + u16(t + 4)
            for i in 0..<count {
                let r = t + 6 + 12 * i
                guard u16(r) == 3, u16(r + 2) == 1, u16(r + 4) == 0x409, u16(r + 6) == id else { continue }
                let start = strings + u16(r + 10), length = u16(r + 8)
                var bytes: [UInt8] = []
                for j in stride(from: start, to: start + length - 1, by: 2) { bytes += [font[j + 1], font[j]] }
                return bytes
            }
            return []
        }

        var h = Data()
        func le32(_ v: UInt32) { h.append(contentsOf: [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 24)]) }
        func le16(_ v: Int) { h.append(contentsOf: [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF)]) }
        le32(0)                                  // EOTSize, filled in below
        le32(UInt32(font.count))                 // FontDataSize
        le32(0x00020001)                         // Version
        le32(0)                                  // Flags: no subsetting, compression or XOR
        h.append(contentsOf: font[o + 32..<o + 42]) // FontPANOSE
        h.append(1)                              // Charset: DEFAULT_CHARSET
        h.append(u16(o + 62) & 1 == 1 ? 1 : 0)   // Italic (fsSelection bit 0)
        le32(UInt32(u16(o + 4)))                 // Weight (usWeightClass)
        le16(u16(o + 8))                         // fsType
        le16(0x504C)                             // MagicNumber
        for k in 0..<4 { le32(u32(o + 42 + 4 * k)) } // UnicodeRange1–4
        let hasCodePages = u16(o) >= 1 && os2.length >= 86
        le32(hasCodePages ? u32(o + 78) : 0)     // CodePageRange1
        le32(hasCodePages ? u32(o + 82) : 0)     // CodePageRange2
        le32(u32(head.offset + 8))               // CheckSumAdjustment
        for _ in 0..<4 { le32(0) }               // Reserved1–4
        for id in [1, 2, 5, 4] {                 // family, style, version, full name
            let s = name(id)
            le16(0)                              // Padding
            le16(s.count)
            h.append(contentsOf: s)
        }
        le16(0)                                  // Padding5
        le16(0)                                  // RootStringSize: no restriction
        let total = UInt32(h.count + font.count)
        h.replaceSubrange(0..<4, with: [UInt8(total & 0xFF), UInt8(total >> 8 & 0xFF), UInt8(total >> 16 & 0xFF), UInt8(total >> 24)])
        return h + sfnt
    }
}
