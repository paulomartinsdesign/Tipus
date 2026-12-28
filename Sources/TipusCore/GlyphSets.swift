import Foundation

struct ProjectGlyph: Hashable, Sendable {
    let name: String
    let code: UInt32?
    let width: Int
}

/// Character sets offered when starting a new font.
public struct GlyphSet: Hashable, Sendable {
    public var id: String
    public var title: String
    public var codes: [UInt32]
    var starters: [ProjectGlyph] = []

    public var glyphCount: Int { starters.isEmpty ? codes.count : starters.count }
}

public enum GlyphSets {
    static func block(_ ranges: ClosedRange<UInt32>...) -> [UInt32] {
        ranges.flatMap { Array($0) }.filter { code in
            guard let p = GlyphData.properties(of: code) else { return false }
            return !["Cc", "Cf", "Cs", "Co", "Cn", "Zl", "Zp"].contains(p.generalCategory)
        }
    }

    // Starting samples for large scripts. Preserve the order while dropping repeats.
    private static func sample(_ characters: String) -> [UInt32] {
        var seen = Set<UInt32>()
        return characters.unicodeScalars.map(\.value).filter { seen.insert($0).inserted }
    }

    public static let all: [GlyphSet] = [
        GlyphSet(id: "latin-basic", title: "Latim básico (ASCII)", codes: block(0x20...0x7E)),
        GlyphSet(id: "latin-1", title: "Latim-1 (Europa Ocidental)", codes: block(0xA0...0xFF)),
        GlyphSet(id: "latin-ext-a", title: "Latim estendido A (Europa Central e Oriental)", codes: block(0x100...0x17F)),
        GlyphSet(id: "punctuation", title: "Pontuação e símbolos gerais", codes:
            block(0x2010...0x2027, 0x2030...0x203A, 0x2044...0x2044, 0x20AC...0x20AC, 0x2122...0x2122, 0x2212...0x2212)),
    ] + GreekProjectGlyphs.presets + [
        GlyphSet(id: "greek", title: "Grego (bloco Unicode)", codes: block(0x370...0x3CE)),
    ] + CyrillicProjectGlyphs.presets + [
        GlyphSet(id: "cyrillic", title: "Cirílico (bloco Unicode)", codes: block(0x400...0x45F)),
        GlyphSet(id: "adlam", title: "Adlam", codes: block(0x1E900...0x1E95F)),
        GlyphSet(id: "arabic", title: "Árabe", codes: block(0x0600...0x06FF)),
        GlyphSet(id: "armenian", title: "Armênio", codes: block(0x0530...0x058F)),
        GlyphSet(id: "balinese", title: "Balinês", codes: block(0x1B00...0x1B7F)),
        GlyphSet(id: "batak", title: "Batak", codes: block(0x1BC0...0x1BFF)),
        GlyphSet(id: "bengali", title: "Bengali", codes: block(0x0980...0x09FF)),
        GlyphSet(id: "brahmi", title: "Brahmi", codes: block(0x11000...0x1107F)),
        GlyphSet(id: "braille", title: "Braile", codes: block(0x2800...0x28FF)),
        GlyphSet(id: "buginese", title: "Buginês", codes: block(0x1A00...0x1A1F)),
        GlyphSet(id: "cham", title: "Cham", codes: block(0xAA00...0xAA5F)),
        GlyphSet(id: "chinese", title: "Chinês · Amostra inicial", codes:
            sample("汉字中文天地日月星山水火木金土风雨云雪春夏秋冬东西南北上下左右大小多少长高远近人男女子父母兄弟姐妹朋友我你他她它们好家学校生年月时分秒一二三四五六七八九十百千万人口手心目耳门车马鱼鸟花草树书画语言国城市工作学习爱是的了在有不来去看听说读写")),
        GlyphSet(id: "korean", title: "Coreano · Jamo e amostra de sílabas", codes:
            block(0x1100...0x11FF) + sample("가나다라마바사아자차카타파하한글대한민국서울안녕하세요")),
        GlyphSet(id: "devanagari", title: "Devanágari", codes: block(0x0900...0x097F)),
        GlyphSet(id: "elymaic", title: "Elymaic", codes: block(0x10FE0...0x10FFF)),
        GlyphSet(id: "emoji", title: "Emojis · Emoticons", codes: block(0x1F600...0x1F64F)),
        GlyphSet(id: "ethiopic", title: "Etíope", codes: block(0x1200...0x137F)),
        GlyphSet(id: "georgian", title: "Georgiano", codes: block(0x10A0...0x10FF)),
        GlyphSet(id: "gujarati", title: "Gujarati", codes: block(0x0A80...0x0AFF)),
        GlyphSet(id: "gurmukhi", title: "Gurmukhi", codes: block(0x0A00...0x0A7F)),
        GlyphSet(id: "hebrew", title: "Hebraico", codes: block(0x0590...0x05FF)),
        GlyphSet(id: "hiragana", title: "Hiragana", codes: block(0x3040...0x309F)),
        GlyphSet(id: "katakana", title: "Katakana", codes: block(0x30A0...0x30FF)),
        GlyphSet(id: "kannada", title: "Canarês", codes: block(0x0C80...0x0CFF)),
        GlyphSet(id: "khmer", title: "Khmer", codes: block(0x1780...0x17FF)),
        GlyphSet(id: "lao", title: "Laosiano", codes: block(0x0E80...0x0EFF)),
        GlyphSet(id: "malayalam", title: "Malaiala", codes: block(0x0D00...0x0D7F)),
        GlyphSet(id: "myanmar", title: "Birmanês", codes: block(0x1000...0x109F)),
        GlyphSet(id: "sinhala", title: "Cingalês", codes: block(0x0D80...0x0DFF)),
        GlyphSet(id: "tamil", title: "Tâmil", codes: block(0x0B80...0x0BFF)),
        GlyphSet(id: "telugu", title: "Telugu", codes: block(0x0C00...0x0C7F)),
        GlyphSet(id: "tibetan", title: "Tibetano", codes: block(0x0F00...0x0FFF)),
        GlyphSet(id: "thai", title: "Tailandês", codes: block(0x0E00...0x0E7F)),
    ]

    // One canonical ordering across presets, with shared glyphs only once.
    static let orderedStarters: [ProjectGlyph] = {
        var seen = Set<String>()
        let combined = CyrillicProjectGlyphs.ordered + GreekProjectGlyphs.ordered
        return combined.filter { seen.insert($0.name).inserted }
    }()

    public static func glyphCount(for sets: [GlyphSet]) -> Int {
        let encoded = Set(sets.flatMap(\.codes)).union([0x20])
        let starters = sets.flatMap(\.starters)
        let unencoded = Set(starters.filter { $0.code == nil }.map(\.name))
        return encoded.count + unencoded.count
    }

    public static func set(id: String) -> GlyphSet? { all.first { $0.id == id } }
}

extension FontDocument {
    /// Quick-start Latin letters, numbers, punctuation and a quarter-em space.
    public static func newDocument() -> FontDocument {
        let master = FontMaster(id: UUID().uuidString, name: "Regular")
        var font = FontDocument(familyName: "Nova Fonte", masters: [master])
        font.glyphs = QuickProjectGlyphs.codes.map { code in
            let layer = Layer(layerId: master.id, width: code == 0x20 ? 250 : 600)
            return Glyph(name: GlyphData.name(for: code), unicode: code, layers: [layer])
        }
        let metricTypes = Glyphs3Metrics.written + ["italic angle"]
        font.extra["metrics"] = .array(metricTypes.map { .dict(["type": .string($0)]) })
        for type in Glyphs3Metrics.written {
            let lower = type == Glyphs3Metrics.baseline || type == Glyphs3Metrics.descender
            font.setAlignmentZone(lower ? -16 : 16, master: 0, metric: type)
        }
        return font
    }

    /// A new single-master font with metrics proportional to the em and an
    /// empty glyph (or a composite, when its parts are in the sets) per character.
    public static func newProject(familyName: String, unitsPerEm: Int = 1000, sets: [GlyphSet]) -> FontDocument {
        let em = Double(unitsPerEm)
        var master = FontMaster(id: UUID().uuidString, name: "Regular", ascender: (em * 0.8).rounded(),
                                capHeight: (em * 0.7).rounded(), descender: (-em * 0.2).rounded(), xHeight: (em * 0.5).rounded())
        master.axesValues = [400]
        var font = FontDocument(familyName: familyName.isEmpty ? "Untitled" : familyName, unitsPerEm: unitsPerEm,
                                masters: [master])
        font.axes = [Axis(name: "Weight", tag: "wght")]
        let selected = Set(sets.flatMap(\.starters))
        if !selected.isEmpty {
            font.glyphs = GlyphSets.orderedStarters.filter(selected.contains).map { entry in
                let layer = Layer(layerId: master.id, width: (Double(entry.width) * em / 1000).rounded())
                return Glyph(name: entry.name, unicode: entry.code, layers: [layer])
            }
        }
        if font.glyphs.isEmpty {
            let layer = Layer(layerId: master.id, width: (em * 0.25).rounded())
            font.glyphs = [Glyph(name: "space", unicode: 0x20, layers: [layer])]
        }
        let starterCount = font.glyphs.count
        var seen = Set(font.glyphs.compactMap(\.unicode))
        let codes = sets.flatMap(\.codes).filter { seen.insert($0).inserted }
        let starterNames = Set(font.glyphs.map(\.name))
        let names = codes.map { code in
            let name = GlyphData.name(for: code)
            // A legacy block can use a starter's name for a different character (mu, Delta).
            return starterNames.contains(name) ? GlyphData.unicodeName(for: code) : name
        }
        _ = font.addGlyphs(names)
        for g in starterCount..<font.glyphs.count where font.glyphs[g].unicode == nil {
            font.glyphs[g].unicode = GlyphData.unicode(forName: font.glyphs[g].name)
        }
        return font
    }
}
