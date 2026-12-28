import Foundation

extension FontDocument {
    /// The texts of the Edit View tabs stored in the file ("DisplayStrings"),
    /// which Glyphs opens as tabs, the last one active.
    public var displayStrings: [String] {
        (extra["DisplayStrings"]?.array ?? []).compactMap(\.text).filter { !$0.isEmpty }
    }

    /// Glyph names of an Edit View text: characters by Unicode, "/name" by
    /// name (ended by a space or the next slash). Unknown ones are skipped;
    /// "/Placeholder" is kept when `placeholders` is true.
    public func glyphNames(inText text: String, placeholders: Bool = false) -> [String] {
        var names: [String] = []
        // Scan scalar separators even when a combining mark makes the
        // space after a slash name part of the same grapheme cluster.
        var rest = text.unicodeScalars[...]
        while let scalar = rest.popFirst() {
            if scalar == "/" {
                let token = rest.prefix { $0 != " " && $0 != "/" && $0 != "\n" }
                let name = String(token)
                rest = rest[token.endIndex...]
                if rest.first == " " { rest = rest.dropFirst() }
                if glyph(named: name) != nil || (placeholders && name == Self.placeholderName) {
                    names.append(name)
                }
            } else if let glyph = glyphs.first(where: { $0.unicodes.contains(scalar.value) }) {
                names.append(glyph.name)
            }
        }
        return names
    }
}
