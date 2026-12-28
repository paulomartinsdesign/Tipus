import Foundation

/// Rounds half up, like fontTools `otRound`.
func otRound(_ value: Double) -> Int { Int((value + 0.5).rounded(.down)) }

/// Names, style linking and font-wide metrics for one exported master.
/// Values the document does not store use the same fallbacks as ufo2ft.
public struct ExportInfo {
    public var familyName: String
    public var styleName: String
    public var unitsPerEm: Int

    public var isBold = false
    public var isItalic = false
    /// Name ID 1 and 2: the family and one of Regular, Bold, Italic, Bold Italic.
    public var styleMapFamilyName = ""
    public var styleMapStyleName = "Regular"
    public var fullName = ""
    public var postScriptName = ""
    public var versionString = ""
    public var fontRevision = 1.0
    public var uniqueID = ""
    public var vendorID = "NONE"
    public var weightClass = 400
    public var widthClass = 5

    public var ascender = 800
    public var descender = -200
    public var xHeight = 500
    public var capHeight = 700
    public var typoLineGap = 0
    public var hheaAscender = 0
    public var hheaDescender = 0
    public var winAscent = 0
    public var winDescent = 0
    public var underlinePosition = -100
    public var underlineThickness = 50
    public var strikeoutPosition = 300
    public var strikeoutSize = 50
    public var subscriptSize = (x: 650, y: 600)
    public var subscriptOffsetY = 75
    public var superscriptOffsetY = 350
    public var superscriptSize = (x: 650, y: 600)
    public var subscriptOffsetX = 0
    public var superscriptOffsetX = 0
    public var typoAscender = 800
    public var typoDescender = -200
    public var hheaLineGap = 0
    /// Glyphs' default: editable embedding (bit 3).
    public var fsType = 8
    public var useTypoMetrics = false
    public var isFixedPitch = false
    /// OpenType sign: negative for fonts leaning right.
    public var italicAngle = 0.0
    public var caretSlopeRise = 1000
    public var caretSlopeRun = 0
    /// Copyright, designer, license and the other descriptive names (English),
    /// and their translations, from the font's properties.
    public var descriptiveNames: [UInt16: String] = [:]
    /// OS/2 panose (10 bytes) and explicit range bits; nil ranges are computed from the cmap.
    public var panose = [Int](repeating: 0, count: 10)
    /// OS/2 sFamilyClass: IBM class << 8 + subclass.
    public var familyClass = 0
    /// meta table entries (tag → data), from the "meta Table" parameter.
    public var meta: [(tag: String, data: Data)] = []
    public var unicodeRangeBits: Set<Int>?
    public var codePageBits: Set<Int>?
    /// gasp records (largest ppem, behavior flags), ascending; empty means no gasp table.
    public var gasp: [(maxPPEM: Int, behavior: Int)] = []
    public var localizedNames: [(id: UInt16, language: UInt16, text: String)] = []
    /// "Name Table Entry" parameters (font first, then master or instance); they win over built names.
    public var nameTableEntries: [NameRecord] = []

    public init(font: FontDocument, master: FontMaster) {
        familyName = font.familyName.trimmingCharacters(in: .whitespaces)
        if familyName.isEmpty { familyName = "Untitled" }
        styleName = master.name.trimmingCharacters(in: .whitespaces)
        if styleName.isEmpty { styleName = "Regular" }
        unitsPerEm = font.unitsPerEm
        let upm = Double(unitsPerEm)
        let params = ExportParameters(font: font, master: master)
        if let style = params.string("styleName") { styleName = style }

        // Style linking: bold only for a plain "Bold" style, italic for any Italic/Oblique.
        let words = styleName.split(separator: " ").map(String.init)
        let slopeWords: Set<String> = ["italic", "oblique"]
        isItalic = words.contains { slopeWords.contains($0.lowercased()) }
        let uprightWords = words.filter { !slopeWords.contains($0.lowercased()) }
        isBold = uprightWords.map { $0.lowercased() } == ["bold"]
        styleMapStyleName = isBold ? (isItalic ? "Bold Italic" : "Bold") : (isItalic ? "Italic" : "Regular")
        let familyWords = isBold ? [] : uprightWords.filter { $0.lowercased() != "regular" }
        styleMapFamilyName = ([familyName] + familyWords).joined(separator: " ")

        fullName = "\(familyName) \(styleName)"
        postScriptName = ExportInfo.postScriptName(family: familyName, style: styleName)
        versionString = String(format: "Version %d.%03d", font.versionMajor, font.versionMinor)
        fontRevision = Double(font.versionMajor) + Double(font.versionMinor) / 1000
        uniqueID = String(format: "%d.%03d", font.versionMajor, font.versionMinor)
            + ";\(vendorID);\(postScriptName)"
        weightClass = params.int("weightClass") ?? params.string("weightClass").map(ExportInfo.weightClass(for:))
            ?? ExportInfo.weightClass(for: styleName)
        widthClass = params.int("widthClass") ?? params.string("widthClass").map(ExportInfo.widthClass(for:))
            ?? ExportInfo.widthClass(for: styleName)
        // Instances link to bold/italic only when they say so (isBold/isItalic),
        // as glyphsLib does; masters go by their name.
        if master.id == "instance" {
            isBold = params.bool("isBold") ?? false
            isItalic = params.bool("isItalic") ?? false
        }
        styleMapStyleName = isBold ? (isItalic ? "Bold Italic" : "Bold") : (isItalic ? "Italic" : "Regular")
        let linked = words.filter { word in
            let w = word.lowercased()
            return w != "regular" && !(isBold && w == "bold") && !(isItalic && slopeWords.contains(w))
        }
        styleMapFamilyName = ([familyName] + linked).joined(separator: " ")
        if let vendor = params.string("vendorID") { vendorID = vendor }
        if let name = params.string("postscriptFontName") { postScriptName = name }
        uniqueID = params.string("uniqueID") ?? String(format: "%d.%03d", font.versionMajor, font.versionMinor)
            + ";\(vendorID);\(postScriptName)"
        if let name = params.string("postscriptFullName") { fullName = name }
        if let version = params.string("versionString") { versionString = version }
        for (id, keys) in ExportParameters.descriptiveNameKeys {
            let values = params.localizedName(keys)
            if let text = values.first(where: { $0.language == 0x0409 })?.text { descriptiveNames[id] = text }
            localizedNames += values.filter { $0.language != 0x0409 }.map { (id, $0.language, $0.text) }
        }
        if let values = params.intList("panose"), values.count == 10 { panose = values }
        if let values = params.intList("openTypeOS2FamilyClass"), values.count == 2 { familyClass = values[0] << 8 + values[1] }
        meta = params.metaTable
        unicodeRangeBits = params.intList("unicodeRanges").map(Set.init)
        codePageBits = params.codePageBits
        gasp = params.gasp
        nameTableEntries = params.nameTableEntries
        localizedNames += params.localizedName(["familyNames"]).filter { $0.language != 0x0409 }.map { (1, $0.language, $0.text) }

        if master.id == "instance" {
            for (language, text) in ExportParameters.styleNames(in: master.extra) {
                localizedNames.append((17, language, text))
                if styleName == styleMapStyleName { localizedNames.append((2, language, text)) }
            }
        }

        ascender = otRound(master.ascender)
        descender = otRound(master.descender)
        xHeight = otRound(master.xHeight)
        capHeight = otRound(master.capHeight)
        typoLineGap = params.int("typoLineGap") ?? max(Int(upm * 1.2) - ascender + descender, 0)
        typoAscender = params.int("typoAscender") ?? ascender
        typoDescender = params.int("typoDescender") ?? descender
        hheaAscender = params.int("hheaAscender") ?? ascender + typoLineGap
        hheaDescender = params.int("hheaDescender") ?? descender
        hheaLineGap = params.int("hheaLineGap") ?? 0
        winAscent = abs(params.int("winAscent") ?? ascender + typoLineGap)
        winDescent = abs(params.int("winDescent") ?? descender)
        useTypoMetrics = params.bool("Use Typo Metrics") ?? false
        isFixedPitch = params.bool("isFixedPitch") ?? false
        if let bits = params.intList("fsType") { fsType = bits.reduce(0) { $0 | (1 << $1) } }
        // Glyphs' own defaults (as glyphsLib documents them), not scaled with the em.
        underlinePosition = params.int("underlinePosition") ?? -100
        underlineThickness = params.int("underlineThickness") ?? 50
        strikeoutSize = params.int("strikeoutSize") ?? underlineThickness
        strikeoutPosition = params.int("strikeoutPosition")
            ?? (xHeight != 0 ? otRound(Double(xHeight) * 0.6) : otRound(upm * 0.22))

        // Italic angle: Glyphs leans right with positive values, OpenType with negative.
        italicAngle = -params.italicAngle
        caretSlopeRise = unitsPerEm
        caretSlopeRun = italicAngle != 0 ? otRound(tan(-italicAngle * .pi / 180) * Double(caretSlopeRise)) : 0
        func slant(_ offset: Int) -> Int { italicAngle != 0 ? otRound(Double(offset) * tan(-italicAngle * .pi / 180)) : 0 }
        subscriptSize = (params.int("subscriptXSize") ?? otRound(upm * 0.65), params.int("subscriptYSize") ?? otRound(upm * 0.6))
        subscriptOffsetY = params.int("subscriptYOffset") ?? otRound(upm * 0.075)
        subscriptOffsetX = params.int("subscriptXOffset") ?? slant(-subscriptOffsetY)
        superscriptSize = (params.int("superscriptXSize") ?? subscriptSize.x, params.int("superscriptYSize") ?? subscriptSize.y)
        superscriptOffsetY = params.int("superscriptYOffset") ?? otRound(upm * 0.35)
        superscriptOffsetX = params.int("superscriptXOffset") ?? slant(superscriptOffsetY)
    }

    /// name records sorted by platform, encoding, language and name ID: the
    /// built Windows names (IDs 16/17 only when they differ from 1/2), their
    /// translations, then "Name Table Entry" parameters, later ones replacing
    /// earlier ones with the same key.
    public var nameRecords: [NameRecord] {
        var records: [(UInt16, String)] = [
            (1, styleMapFamilyName), (2, styleMapStyleName), (3, uniqueID),
            (4, fullName), (5, versionString), (6, postScriptName),
        ]
        if familyName != styleMapFamilyName { records.append((16, familyName)) }
        if styleName != styleMapStyleName { records.append((17, styleName)) }
        records += descriptiveNames.map { ($0.key, $0.value) }
        // Text outside the BMP needs the full-repertoire encoding (10), as ufo2ft does.
        func encoding(_ text: String) -> UInt16 { text.unicodeScalars.contains { $0.value > 0xFFFF } ? 10 : 1 }
        var all = records.filter { !$0.1.isEmpty }.map { NameRecord(id: $0.0, encoding: encoding($0.1), text: $0.1) }
        all += localizedNames.filter { !$0.text.isEmpty }
            .map { NameRecord(id: $0.id, encoding: encoding($0.text), language: $0.language, text: $0.text) }
        all += nameTableEntries
        var unique: [[UInt16]: NameRecord] = [:]
        for record in all { unique[record.key] = record }
        return unique.values.sorted { $0.key.lexicographicallyPrecedes($1.key) }
    }

    /// Printable ASCII without spaces or `[](){}<>/%`, at most 63 characters.
    static func postScriptName(family: String, style: String) -> String {
        let forbidden = Set("[](){}<>/%")
        func clean(_ s: String) -> String {
            let ascii = s.applyingTransform(.toLatin, reverse: false)?
                .applyingTransform(.stripDiacritics, reverse: false) ?? s
            return String(ascii.filter { $0.isASCII && $0 > " " && $0 <= "~" && !forbidden.contains($0) })
        }
        return String((clean(family) + "-" + clean(style)).prefix(63))
    }

    static func weightClass(for style: String) -> Int {
        let s = style.lowercased().replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "-", with: "")
        let table: [(String, Int)] = [
            ("extralight", 200), ("ultralight", 200), ("semibold", 600), ("demibold", 600),
            ("extrabold", 800), ("ultrabold", 800), ("hairline", 100), ("thin", 100),
            ("light", 300), ("medium", 500), ("bold", 700), ("black", 900), ("heavy", 900),
        ]
        return table.first { s.contains($0.0) }?.1 ?? 400
    }

    static func widthClass(for style: String) -> Int {
        let s = style.lowercased().replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: "extended", with: "expanded")
        let table: [(String, Int)] = [
            ("ultracondensed", 1), ("extracondensed", 2), ("semicondensed", 4), ("condensed", 3),
            ("ultraexpanded", 9), ("extraexpanded", 8), ("semiexpanded", 6), ("expanded", 7),
        ]
        return table.first { s.contains($0.0) }?.1 ?? 5
    }
}

/// One name table record.
public struct NameRecord: Equatable, Sendable {
    public var id: UInt16
    public var platform: UInt16 = 3
    public var encoding: UInt16 = 1
    public var language: UInt16 = 0x0409
    public var text: String

    public init(id: UInt16, platform: UInt16 = 3, encoding: UInt16 = 1, language: UInt16 = 0x0409, text: String) {
        self.id = id
        self.platform = platform
        self.encoding = encoding
        self.language = language
        self.text = text
    }

    /// Sort order of the name table.
    var key: [UInt16] { [platform, encoding, language, id] }

    /// UTF-16BE for Unicode and Windows platforms, Mac Roman for Macintosh.
    var encoded: Data {
        if platform == 1 {
            return text.data(using: .macOSRoman, allowLossyConversion: true) ?? Data()
        }
        var d = Data()
        for unit in text.utf16 { d.append(UInt8(unit >> 8)); d.append(UInt8(unit & 0xFF)) }
        return d
    }
}
