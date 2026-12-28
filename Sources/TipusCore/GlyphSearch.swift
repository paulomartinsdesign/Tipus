import Foundation

/// Where a glyph search looks: names, Unicode values (hex), or both.
public enum GlyphSearchScope: Sendable { case name, unicode, all }

extension FontDocument {
    /// Glyphs for the Edit View's find-to-insert: every space-separated term
    /// must match (name contains it, ignoring case; or a Unicode value whose
    /// hex contains it). A query of one character also finds that
    /// character's glyph, listed first. Results keep the font's order.
    public func searchGlyphs(_ query: String, scope: GlyphSearchScope = .all) -> [Int] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return [] }
        let terms = trimmed.lowercased().split(separator: " ").map(String.init)
        func matches(_ glyph: Glyph, _ term: String) -> Bool {
            let byName = scope != .unicode && glyph.name.lowercased().contains(term)
            let byCode = scope != .name && glyph.unicodes.contains { String(format: "%04x", $0).contains(term) }
            return byName || byCode
        }
        var found = glyphs.indices.filter { i in terms.allSatisfy { matches(glyphs[i], $0) } }
        if trimmed.unicodeScalars.count == 1, let scalar = trimmed.unicodeScalars.first,
           let i = glyphs.firstIndex(where: { $0.unicodes.contains(scalar.value) }) {
            found.removeAll { $0 == i }
            found.insert(i, at: 0)
        }
        return found
    }
}
