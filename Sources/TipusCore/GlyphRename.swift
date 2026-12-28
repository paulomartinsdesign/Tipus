import Foundation

public enum GlyphRenameError: Error, LocalizedError, Equatable {
    case empty
    case exists(String)

    public var errorDescription: String? {
        switch self {
        case .empty: return "O nome do glifo não pode ficar vazio."
        case .exists(let name): return "Já existe um glifo chamado “\(name)”."
        }
    }
}

extension FontDocument {
    /// Renames a glyph and what points to it: components, corner components
    /// and kerning entries in every master. Feature code is left as it is.
    public mutating func renameGlyph(at index: Int, to newName: String) throws {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { throw GlyphRenameError.empty }
        let old = glyphs[index].name
        guard name != old else { return }
        guard glyph(named: name) == nil else { throw GlyphRenameError.exists(name) }
        glyphs[index].name = name
        for g in glyphs.indices {
            for l in glyphs[g].layers.indices {
                for c in glyphs[g].layers[l].components.indices where glyphs[g].layers[l].components[c].ref == old {
                    glyphs[g].layers[l].components[c].ref = name
                }
                if case .array(let hints)? = glyphs[g].layers[l].extra["hints"] {
                    glyphs[g].layers[l].extra["hints"] = .array(hints.map { hint in
                        guard var d = hint.dict, d["name"]?.text == old else { return hint }
                        d["name"] = .string(name)
                        return .dict(d)
                    })
                }
            }
        }
        for (master, table) in kerning {
            var renamed: [String: [String: Double]] = [:]
            for (left, pairs) in table {
                var row: [String: Double] = [:]
                for (right, value) in pairs { row[right == old ? name : right] = value }
                renamed[left == old ? name : left] = row
            }
            kerning[master] = renamed
        }
        for key in ["kerningRTL", "kerningVertical"] {
            renameKernKey(in: key, old, to: name, first: true, second: true)
        }
    }

    /// Unicode values from text: hex codes separated by spaces or commas
    /// ("0041 00C0", "U+0041", "uni0041"); nil when one is not valid.
    public static func parseUnicodes(_ text: String) -> [UInt32]? {
        var values: [UInt32] = []
        for part in text.split(whereSeparator: { $0 == " " || $0 == "," || $0 == ";" }) {
            var hex = part.uppercased()
            for prefix in ["U+", "UNI", "0X", "U"] where hex.hasPrefix(prefix) {
                hex = String(hex.dropFirst(prefix.count))
                break
            }
            guard let v = UInt32(hex, radix: 16), v <= 0x10FFFF else { return nil }
            if !values.contains(v) { values.append(v) }
        }
        return values
    }
}

extension FontDocument {
    /// A free name for a copy of `name`: "name.001", "name.002"…
    public func duplicateName(for name: String) -> String {
        var n = 1
        while glyph(named: String(format: "%@.%03d", name, n)) != nil { n += 1 }
        return String(format: "%@.%03d", name, n)
    }

    /// Glifo → Duplicar: a copy of the glyph right after it, named
    /// "name.001", without Unicode values (they stay with the original).
    /// Returns the copy's index.
    @discardableResult
    public mutating func duplicateGlyph(at index: Int) -> Int {
        var copy = glyphs[index]
        copy.name = duplicateName(for: copy.name)
        copy.unicode = nil
        copy.extra["unicode"] = nil
        copy.extra["unicodes"] = nil
        copy.extra["lastChange"] = nil
        glyphs.insert(copy, at: index + 1)
        return index + 1
    }
}
