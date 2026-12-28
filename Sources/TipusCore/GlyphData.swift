import Foundation

/// What a glyph is, from its name or Unicode value: category, subcategory,
/// script and a nice name. Built from the Unicode Character Database and the
/// Adobe Glyph List For New Fonts (see `GlyphDataTables`).
public struct GlyphInfo: Hashable, Sendable {
    public var name: String
    public var unicode: UInt32?
    /// Letter, Mark, Number, Punctuation, Symbol, Separator or Other.
    public var category: String
    /// Uppercase, Lowercase, Nonspacing, Ligature, Decimal Digit…, or nil.
    public var subCategory: String?
    /// Unicode script name (Latin, Cyrillic, Han…), nil for shared characters.
    public var script: String?
}

public enum GlyphData {

    private struct Tables {
        var ranges: [(first: UInt32, last: UInt32, gc: String, script: String)] = []
        var nameByCode: [UInt32: String] = [:]
        var codeByName: [String: UInt32] = [:]
        var decompositions: [UInt32: [UInt32]] = [:]
    }

    private static let tables: Tables = {
        var t = Tables()
        for line in GlyphDataTables.ranges.split(separator: "\n") {
            let f = line.split(separator: " ")
            guard f.count == 4, let a = UInt32(f[0], radix: 16), let b = UInt32(f[1], radix: 16) else { continue }
            t.ranges.append((a, b, String(f[2]), String(f[3])))
        }
        for line in GlyphDataTables.names.split(separator: "\n") {
            let f = line.split(separator: " ")
            guard f.count == 2, let code = UInt32(f[0], radix: 16) else { continue }
            t.nameByCode[code] = String(f[1])
            t.codeByName[String(f[1])] = code
        }
        for line in GlyphDataTables.decompositions.split(separator: "\n") {
            let f = line.split(separator: " ").compactMap { UInt32($0, radix: 16) }
            if f.count > 1 { t.decompositions[f[0]] = Array(f.dropFirst()) }
        }
        return t
    }()

    /// General category (Lu, Mn…) and script of a code point, if assigned.
    public static func properties(of code: UInt32) -> (generalCategory: String, script: String)? {
        let r = tables.ranges
        var lo = 0, hi = r.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if r[mid].first <= code { lo = mid + 1 } else { hi = mid }
        }
        guard lo > 0, code <= r[lo - 1].last else { return nil }
        return (r[lo - 1].gc, r[lo - 1].script)
    }

    /// The nice name for a code point: AGLFN or Tipus's mark names, else uniXXXX / uXXXXX.
    public static func name(for code: UInt32) -> String {
        tables.nameByCode[code] ?? unicodeName(for: code)
    }

    static func unicodeName(for code: UInt32) -> String {
        code <= 0xFFFF ? String(format: "uni%04X", code) : String(format: "u%05X", code)
    }

    /// The code point a glyph name stands for: a known name, uniXXXX or uXXXX(XX).
    public static func unicode(forName name: String) -> UInt32? {
        if let code = tables.codeByName[name] { return code }
        if name.hasPrefix("uni"), name.count == 7 { return UInt32(name.dropFirst(3), radix: 16) }
        if name.hasPrefix("u"), (5...7).contains(name.count) { return UInt32(name.dropFirst(), radix: 16) }
        return nil
    }

    /// One-level canonical decomposition (Ä → A + U+0308), empty when none.
    public static func decomposition(of code: UInt32) -> [UInt32] {
        tables.decompositions[code] ?? []
    }

    public static func info(forUnicode code: UInt32) -> GlyphInfo {
        var (category, sub) = categories(properties(of: code)?.generalCategory ?? "Cn")
        if spacingAccents.contains(code) { (category, sub) = ("Mark", "Spacing") }
        let script = properties(of: code)?.script
        return GlyphInfo(name: name(for: code), unicode: code, category: category, subCategory: sub,
                         script: script == "Common" || script == "Inherited" || script == "Unknown" ? nil : script)
    }

    /// Info for any glyph name: "A", "uni0410", "a.sc" (suffix keeps the base's
    /// data, no Unicode), "f_f_i" (ligature of its parts).
    public static func info(forName name: String) -> GlyphInfo {
        if name == ".notdef" || name == ".null" {
            return GlyphInfo(name: name, unicode: nil, category: "Separator", subCategory: nil, script: nil)
        }
        let base = name.split(separator: ".", maxSplits: 1).first.map(String.init) ?? name
        let hasSuffix = base != name
        let parts = base.split(separator: "_").map(String.init)
        if parts.count > 1, !base.hasPrefix("_") {
            var info = info(forName: parts[0])
            info.name = name
            info.unicode = nil
            info.subCategory = "Ligature"
            return info
        }
        guard let code = unicode(forName: base) else {
            return GlyphInfo(name: name, unicode: nil, category: "Other",
                             subCategory: nil, script: nil)
        }
        var info = info(forUnicode: code)
        info.name = name
        if hasSuffix { info.unicode = nil }
        return info
    }

    /// Spacing accents (Unicode "Sk") that Glyphs files as Mark/Spacing rather
    /// than Symbol (dieresis, acute, cedilla, breve, Greek tonos…), as seen in
    /// the glyph data glyphsLib uses.
    static let spacingAccents: Set<UInt32> = [
        0x005E, 0x0060, 0x00A8, 0x00AF, 0x00B4, 0x00B8, 0x02D8, 0x02D9, 0x02DA, 0x02DB, 0x02DC, 0x02DD,
        0x02EA, 0x02EB, 0x0384, 0x0385, 0x1FBD, 0x1FBF, 0x1FC0, 0x1FC1, 0x1FCD, 0x1FCE, 0x1FCF, 0x1FDD,
        0x1FDE, 0x1FDF, 0x1FED, 0x1FEE, 0x1FEF, 0x1FFD, 0x1FFE, 0x309B, 0x309C, 0xFBC0, 0xFBC2,
    ]

    /// Glyphs category and subcategory for a Unicode general category.
    static func categories(_ gc: String) -> (String, String?) {
        let sub: [String: String] = [
            "Lu": "Uppercase", "Ll": "Lowercase", "Lt": "Uppercase", "Lm": "Modifier", "Lo": "Other",
            "Mn": "Nonspacing", "Mc": "Spacing Combining", "Me": "Enclosing",
            "Nd": "Decimal Digit", "Nl": "Letter", "No": "Other",
            "Pc": "Connector", "Pd": "Dash", "Ps": "Parenthesis", "Pe": "Parenthesis",
            "Pi": "Quote", "Pf": "Quote", "Po": "Other",
            "Sm": "Math", "Sc": "Currency", "Sk": "Modifier", "So": "Other",
            "Zs": "Space", "Zl": "Line", "Zp": "Paragraph",
            "Cc": "Control", "Cf": "Format",
        ]
        let category: String
        switch gc.first {
        case "L": category = "Letter"
        case "M": category = "Mark"
        case "N": category = "Number"
        case "P": category = "Punctuation"
        case "S": category = "Symbol"
        case "Z": category = "Separator"
        default: category = "Other"
        }
        return (category, sub[gc])
    }
}
