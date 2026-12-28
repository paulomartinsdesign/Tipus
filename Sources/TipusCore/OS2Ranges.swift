// Code page bits: ported from fontTools `calcCodePageRanges` (fontTools 4.60.2,
// MIT License, Copyright (c) 2017 Just van Rossum), itself a translation of
// FontForge's tottf.c (Copyright (C) 2000-2012 by George Williams).
// See THIRD_PARTY.md and LICENSES/FontForge-BSD-3-Clause.txt.

import Foundation

enum OS2Ranges {

    /// ulUnicodeRange bits for the blocks that contain at least one code point.
    /// Bit 57 also marks any code point beyond the BMP.
    static func unicodeRangeBits(_ unicodes: Set<UInt32>) -> Set<Int> {
        let table = OpenTypeData.unicodeRanges
        var bits = Set<Int>()
        for code in unicodes {
            // Last block starting at or before `code`.
            var lo = 0, hi = table.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if table[mid].0 <= code { lo = mid + 1 } else { hi = mid }
            }
            if lo > 0, code <= table[lo - 1].1 { bits.insert(table[lo - 1].2) }
            if code >= 0x10000 && code < 0x110000 { bits.insert(57) }
        }
        return bits
    }

    /// ulCodePageRange bits; Latin 1 (bit 0) when nothing matches, as fontTools does.
    static func codePageBits(_ unicodes: Set<UInt32>) -> Set<Int> {
        func has(_ s: Unicode.Scalar) -> Bool { unicodes.contains(s.value) }
        let hasAscii = (UInt32(0x20)..<0x7E).allSatisfy { unicodes.contains($0) }
        let hasLineart = has("┤")
        var bits = Set<Int>()
        for code in unicodes {
            guard let ch = Unicode.Scalar(code) else { continue }
            switch ch {
            case "Þ" where hasAscii: bits.insert(0)
            case "Ľ" where hasAscii:
                bits.insert(1)
                if hasLineart { bits.insert(58) }
            case "Б":
                bits.insert(2)
                if has("Ѕ") && hasLineart { bits.insert(57) }
                if has("╜") && hasLineart { bits.insert(49) }
            case "Ά":
                bits.insert(3)
                if hasLineart && has("½") { bits.insert(48) }
                if hasLineart && has("√") { bits.insert(60) }
            case "İ" where hasAscii:
                bits.insert(4)
                if hasLineart { bits.insert(56) }
            case "א":
                bits.insert(5)
                if hasLineart && has("√") { bits.insert(53) }
            case "ر":
                bits.insert(6)
                if has("√") { bits.insert(51) }
                if hasLineart { bits.insert(61) }
            case "ŗ" where hasAscii:
                bits.insert(7)
                if hasLineart { bits.insert(59) }
            case "₫" where hasAscii: bits.insert(8)
            case "ๅ": bits.insert(16)
            case "エ": bits.insert(17)
            case "ㄅ": bits.insert(18)
            case "ㄱ": bits.insert(19)
            case "央": bits.insert(20)
            case "곴": bits.insert(21)
            case "♥" where hasAscii: bits.insert(30)
            case "þ" where hasAscii && hasLineart: bits.insert(54)
            case "╚" where hasAscii: bits.formUnion([62, 63])
            case "Å" where hasAscii && hasLineart && has("√"): bits.insert(50)
            case "é" where hasAscii && hasLineart && has("√"): bits.insert(52)
            case "õ" where hasAscii && hasLineart && has("√"): bits.insert(55)
            default: break
            }
        }
        if hasAscii && has("‰") && has("∑") { bits.insert(29) }
        return bits.isEmpty ? [0] : bits
    }

    /// Packs bit numbers into consecutive 32-bit words.
    static func words(_ bits: Set<Int>, count: Int) -> [UInt32] {
        (0..<count).map { w in
            bits.filter { $0 / 32 == w }.reduce(UInt32(0)) { $0 | (1 << UInt32($1 % 32)) }
        }
    }
}
