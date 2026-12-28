import AppKit
import CoreText
import TipusCore

/// A writing system can include several independently selectable repertoires.
struct ProjectScript {
    let id: String
    let title: String
    let mark: String
    let sets: [GlyphSet]

    static let catalog: [ProjectScript] = {
        let samples = [
            ("adlam", "Adlam", "𞤉"), ("arabic", "Arábico", "ض"), ("armenian", "Armênio", "Գ"), ("balinese", "Balinês", "ᬪ"),
            ("batak", "Batak", "ᯉ"), ("bengali", "Bengali", "ব"), ("brahmi", "Brahmi", "𑀅"), ("braille", "Braile", "⠿"),
            ("buginese", "Buginês", "ᨊ"), ("cham", "Cham", "ꨀ"), ("chinese", "Chinês", "字"), ("cyrillic", "Cirílico", "Я"),
            ("korean", "Coreano", "한"), ("devanagari", "Devanagari", "क"), ("elymaic", "Elymaic", "𐿠"), ("emoji", "Emojis", "😀"),
            ("ethiopic", "Etíope", "ገ"), ("georgian", "Georgiano", "ქ"), ("greek", "Grego", "Ω"), ("gujarati", "Gujarati", "અ"),
            ("gurmukhi", "Gurmukhi", "ਗ"), ("hebrew", "Hebraico", "א"), ("hiragana", "Hiragana", "あ"), ("kannada", "Canarês", "ಕ"),
            ("katakana", "Katakana", "カ"), ("khmer", "Khmer", "ក"), ("lao", "Laosiano", "ກ"), ("latin", "Latino", "A"),
            ("malayalam", "Malaiala", "മ"), ("myanmar", "Birmanês", "က"), ("punctuation", "Pontuação", "⁂"), ("sinhala", "Cingalês", "අ"),
            ("thai", "Tailandês", "ก"), ("tamil", "Tâmil", "அ"), ("telugu", "Telugu", "అ"), ("tibetan", "Tibetano", "ཀ"),
        ]
        let groups = Dictionary(grouping: GlyphSets.all) { String($0.id.prefix { $0 != "-" }) }
        return samples.compactMap { id, title, mark in
            guard let sets = groups[id], !sets.isEmpty else { return nil }
            return ProjectScript(id: id, title: title, mark: mark, sets: sets)
        }
    }()

    func matches(_ query: String) -> Bool {
        query.isEmpty || title.localizedStandardContains(query) || mark.contains(query)
            || sets.contains { $0.title.localizedStandardContains(query) || $0.id.localizedStandardContains(query) }
    }

    func initialSet(for query: String) -> GlyphSet {
        if !query.isEmpty, let match = sets.first(where: {
            $0.title.localizedStandardContains(query) || $0.id.localizedStandardContains(query)
        }) { return match }
        return sets[0]
    }

    /// Use a native Core Text outline for each scalar, including supplementary
    /// characters. Color emoji are drawn as attributed text instead.
    func outline() -> CGPath? {
        guard id != "emoji" else { return nil }
        let chars = Array(mark.utf16)
        let base = CTFontCreateWithName("Helvetica Neue Bold" as CFString, 60, nil)
        let fallback = CTFontCreateForString(base, mark as CFString, CFRange(location: 0, length: chars.count))
        let font = CTFontCreateCopyWithSymbolicTraits(fallback, 60, nil, .boldTrait, .boldTrait) ?? fallback
        var glyphs = [CGGlyph](repeating: 0, count: chars.count)
        CTFontGetGlyphsForCharacters(font, chars, &glyphs, chars.count)
        if glyphs[0] != 0, !(CTFontCopyPostScriptName(font) as String).contains("LastResort"),
           let path = CTFontCreatePathForGlyph(font, glyphs[0], nil) { return path }
        // Older macOS font collections can lack Elymaic. Keep a vector
        // monogram for this tile instead of displaying the missing-glyph box.
        guard id == "elymaic" else { return nil }
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: 0))
        path.addCurve(to: CGPoint(x: 24, y: 32), control1: CGPoint(x: 21, y: 0), control2: CGPoint(x: 24, y: 12))
        path.addCurve(to: CGPoint(x: 0, y: 32), control1: CGPoint(x: 24, y: 53), control2: CGPoint(x: 0, y: 52))
        path.addCurve(to: CGPoint(x: 15, y: 21), control1: CGPoint(x: 0, y: 24), control2: CGPoint(x: 6, y: 21))
        path.addLine(to: CGPoint(x: 43, y: 21))
        path.move(to: CGPoint(x: 43, y: -3))
        path.addLine(to: CGPoint(x: 43, y: 46))
        return path.copy(strokingWithWidth: 8, lineCap: .butt, lineJoin: .round, miterLimit: 2)
    }
}
