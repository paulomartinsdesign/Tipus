import Foundation

/// Custom parameters and properties that shape an exported font, looked up in
/// the master (an instance's own values, for instance exports) and then the font.
struct ExportParameters {
    let font: FontDocument
    let master: FontMaster

    /// A value: master custom parameter, master property or key, then the font's.
    func value(_ name: String) -> PlistValue? {
        for (level, extra) in [master.extra, font.extra].enumerated() {
            for param in extra["customParameters"]?.array ?? []
            where param.dict?["name"]?.text == name && param.dict?["disabled"]?.text != "1" {
                if let value = param.dict?["value"] { return value }
            }
            for property in extra["properties"]?.array ?? [] where property.dict?["key"]?.text == name {
                if let value = property.dict?["value"] ?? property.dict?["values"]?.array?.first?.dict?["value"] {
                    return value
                }
            }
            if level == 0, let value = extra[name] { return value }
        }
        return nil
    }

    /// Name IDs and where Glyphs keeps them: the Glyphs 3 property, the Glyphs 2
    /// font key or custom parameter (the names glyphsLib maps).
    static let descriptiveNameKeys: [(UInt16, [String])] = [
        (0, ["copyrights", "copyright"]), (7, ["trademarks", "trademark"]),
        (8, ["manufacturers", "manufacturer"]), (9, ["designers", "designer"]),
        (10, ["descriptions", "description"]), (11, ["manufacturerURL"]), (12, ["designerURL"]),
        (13, ["licenses", "license"]), (14, ["licenseURL"]), (19, ["sampleTexts", "sampleText"]),
    ]

    /// A name in each language it is given in, as Windows language IDs; the
    /// default text ("dflt", else English, else the first) is 0x0409. Read from
    /// the font's properties, then its Glyphs 2 keys and custom parameters.
    func localizedName(_ keys: [String]) -> [(language: UInt16, text: String)] {
        for key in keys {
            for property in font.extra["properties"]?.array ?? [] where property.dict?["key"]?.text == key {
                if let text = property.dict?["value"]?.text { return [(0x0409, text)] }
                let values = (property.dict?["values"]?.array ?? []).compactMap { v -> (String, String)? in
                    guard let language = v.dict?["language"]?.text, let text = v.dict?["value"]?.text else { return nil }
                    return (language, text)
                }
                guard let first = values.first else { continue }
                let fallback = ["dflt", "default", "ENG"].lazy.compactMap { l in values.first { $0.0 == l } }.first ?? first
                var out: [(language: UInt16, text: String)] = [(0x0409, fallback.1)]
                for (language, text) in values where !["dflt", "default", "ENG"].contains(language) {
                    if let id = Self.languageIDs[language] { out.append((id, text)) }
                }
                return out
            }
        }
        for key in keys {
            if let text = font.extra[key]?.text { return [(0x0409, text)] }
            for param in font.extra["customParameters"]?.array ?? []
            where param.dict?["name"]?.text == key && param.dict?["disabled"]?.text != "1" {
                if let text = param.dict?["value"]?.text { return [(0x0409, text)] }
            }
        }
        return []
    }

    /// Numeric language IDs for an instance's Style Names property. An untagged
    /// default may be omitted; the ordinary instance name then remains in English.
    static func styleNames(in extra: PlistExtras) -> [UInt16: String] {
        guard let entry = extra["properties"]?.array?.first(where: { $0.dict?["key"]?.text == "styleNames" })?.dict
        else { return [:] }
        var result: [UInt16: String] = [:]
        if let value = entry["value"]?.text, !value.isEmpty { result[0x0409] = value }
        for item in entry["values"]?.array ?? [] {
            guard let tag = item.dict?["language"]?.text, let text = item.dict?["value"]?.text,
                  !text.isEmpty else { continue }
            if tag == "dflt" || tag == "default" {
                if result[0x0409] == nil { result[0x0409] = text }
            } else if let language = languageIDs[tag] {
                result[language] = text
            }
        }
        return result
    }

    /// OpenType language system tags used by Glyphs → Windows language IDs
    /// Modified Swift table from glyphsLib 6.16.2, builder/constants.py LANGUAGE_MAPPING.
    /// Copyright 2015 Google Inc. All Rights Reserved.
    /// Apache License 2.0, see LICENSES/Apache-2.0.txt.
    static let languageIDs: [String: UInt16] = [
        "AFK": 0x0436, "ARA": 0x0C01, "ASM": 0x044D, "AZE": 0x042C, "BEL": 0x0423, "BEN": 0x0845,
        "BGR": 0x0402, "BRE": 0x047E, "CAT": 0x0403, "CSY": 0x0405, "DAN": 0x0406, "DEU": 0x0407,
        "ELL": 0x0408, "ENG": 0x0409, "ESP": 0x0C0A, "ETI": 0x0425, "EUQ": 0x042D, "FIN": 0x040B,
        "FLE": 0x0813, "FOS": 0x0438, "FRA": 0x040C, "FRI": 0x0462, "GRN": 0x046F, "GUJ": 0x0447,
        "HAU": 0x0468, "HIN": 0x0439, "HRV": 0x041A, "HUN": 0x040E, "HVE": 0x042B, "IRI": 0x083C,
        "ISL": 0x040F, "ITA": 0x0410, "IWR": 0x040D, "JPN": 0x0411, "KAN": 0x044B, "KAT": 0x0437,
        "KAZ": 0x043F, "KHM": 0x0453, "KOK": 0x0457, "KOR": 0x0412, "LAO": 0x0454, "LSB": 0x082E,
        "LTH": 0x0427, "LVI": 0x0426, "MAR": 0x044E, "MKD": 0x042F, "MLR": 0x044C, "MLY": 0x043E,
        "MOL": 0x0818, "MNG": 0x0352, "MTS": 0x043A, "NEP": 0x0461, "NLD": 0x0413, "NOB": 0x0414,
        "ORI": 0x0448, "PAN": 0x0446, "PAS": 0x0463, "PLK": 0x0415, "PTG": 0x0816, "PTG-BR": 0x0416,
        "RMS": 0x0417, "ROM": 0x0418, "RUS": 0x0419, "SAN": 0x044F, "SKY": 0x041B, "SLV": 0x0424,
        "SQI": 0x041C, "SRB": 0x081A, "SVE": 0x041D, "TAM": 0x0449, "TAT": 0x0444, "TEL": 0x044A,
        "THA": 0x041E, "TIB": 0x0451, "TRK": 0x041F, "UKR": 0x0422, "URD": 0x0420, "USB": 0x042E,
        "UYG": 0x0480, "UZB": 0x0443, "VIT": 0x042A, "WEL": 0x0452, "ZHH": 0x0C04, "ZHS": 0x0804,
        "ZHT": 0x0404,
    ]

    /// "Name Table Entry" parameters: "nameID[ platform[ encoding[ language]]]; text",
    /// numbers in AFDKO notation (0x hex, leading 0 octal); Macintosh defaults to
    /// encoding 0, language 0. The font's come first, then the master's or instance's.
    var nameTableEntries: [NameRecord] {
        func parse(_ entry: String) -> NameRecord? {
            guard let semicolon = entry.firstIndex(of: ";") else { return nil }
            let ids = entry[..<semicolon].split(separator: " ").map(String.init)
            func number(_ s: String) -> UInt16? {
                if s.hasPrefix("0x") { return UInt16(s.dropFirst(2), radix: 16) }
                if s.hasPrefix("0") && s.count > 1 { return UInt16(s.dropFirst(), radix: 8) }
                return UInt16(s)
            }
            let values = ids.map(number)
            guard let id = values.first ?? nil, !values.contains(nil) else { return nil }
            let platform = values.count > 1 ? values[1]! : 3
            let encoding = values.count > 2 ? values[2]! : (platform == 1 ? 0 : 1)
            let language = values.count > 3 ? values[3]! : (platform == 1 ? 0 : 0x0409)
            let text = entry[entry.index(after: semicolon)...].trimmingCharacters(in: .whitespacesAndNewlines)
            return NameRecord(id: id, platform: platform, encoding: encoding, language: language, text: text)
        }
        return [font.extra, master.extra].flatMap { extra in
            (extra["customParameters"]?.array ?? []).filter {
                $0.dict?["name"]?.text == "Name Table Entry" && $0.dict?["disabled"]?.text != "1"
            }
            .compactMap { $0.dict?["value"]?.text.flatMap(parse) }
        }
    }

    /// "codePageRanges" (code pages such as 1252, or "bit N") plus
    /// "codePageRangesUnsupportedBits", as OS/2 bits (glyphsLib's reading).
    var codePageBits: Set<Int>? {
        guard let pages = (value("codePageRanges") ?? value("openTypeOS2CodePageRanges"))?.array else { return nil }
        var bits = Set(pages.compactMap { page -> Int? in
            guard let text = page.text else { return nil }
            if text.hasPrefix("bit ") { return Int(text.dropFirst(4)) }
            return Int(text).flatMap { Self.codePageBit[$0] }
        })
        bits.formUnion(intList("codePageRangesUnsupportedBits") ?? [])
        return bits
    }

    /// Code page → OS/2 ulCodePageRange bit (OpenType spec).
    static let codePageBit: [Int: Int] = [
        1252: 0, 1250: 1, 1251: 2, 1253: 3, 1254: 4, 1255: 5, 1256: 6, 1257: 7, 1258: 8,
        874: 16, 932: 17, 936: 18, 949: 19, 950: 20, 1361: 21,
        869: 48, 866: 49, 865: 50, 864: 51, 863: 52, 862: 53, 861: 54, 860: 55, 857: 56, 855: 57,
        852: 58, 775: 59, 737: 60, 708: 61, 850: 62, 437: 63,
    ]

    /// "meta Table": tag → data, sorted by tag. dlng/slng join their
    /// comma-separated items (as glyphsLib and ufo2ft do); other tags are UTF-8.
    var metaTable: [(tag: String, data: Data)] {
        guard let entries = value("meta Table")?.array else { return [] }
        var lists: [String: [String]] = [:], single: [String: String] = [:]
        for entry in entries.compactMap(\.dict) {
            guard let tag = entry["tag"]?.text, tag.count == 4, let data = entry["data"]?.text else { continue }
            if tag == "dlng" || tag == "slng" {
                lists[tag, default: []] += data.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
            } else {
                single[tag] = data
            }
        }
        var out = lists.map { ($0.key, Data($0.value.joined(separator: ",").utf8)) }
        out += single.map { ($0.key, Data($0.value.utf8)) }
        return out.sorted { $0.0 < $1.0 }.map { (tag: $0.0, data: $0.1) }
    }

    /// "gasp Table" (or "GASP Table"): largest ppem → behavior flags.
    var gasp: [(maxPPEM: Int, behavior: Int)] {
        guard let table = (value("gasp Table") ?? value("GASP Table"))?.dict else { return [] }
        return table.compactMap { key, value in
            guard let ppem = Int(key), let flags = value.text.flatMap(Int.init) else { return nil }
            return (ppem, flags)
        }
        .sorted { $0.maxPPEM < $1.maxPPEM }
    }

    func string(_ name: String) -> String? { value(name)?.text }
    func double(_ name: String) -> Double? { string(name).flatMap { Double($0) } }
    func int(_ name: String) -> Int? { double(name).map { otRound($0) } }
    func bool(_ name: String) -> Bool? { string(name).map { $0 == "1" || $0.lowercased() == "true" } }
    func intList(_ name: String) -> [Int]? { value(name)?.array?.compactMap { $0.text.flatMap(Int.init) } }

    /// Glyphs sign (positive leans right): the master's "italic angle" metric
    /// (Glyphs 3) or `italicAngle` key (Glyphs 2, and interpolated instances).
    var italicAngle: Double {
        if let angle = master.extra["italicAngle"]?.text.flatMap(Double.init) { return angle }
        let types = (font.extra["metrics"]?.array ?? []).map { $0.dict?["type"]?.text }
        guard let index = types.firstIndex(of: "italic angle"),
              let values = master.extra["metricValues"]?.array, values.indices.contains(index) else { return 0 }
        return values[index].dict?["pos"]?.text.flatMap(Double.init) ?? 0
    }
}
