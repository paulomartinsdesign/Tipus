import Foundation

/// Kerning groups as a whole: listing, renaming, merging, removing and
/// assigning them to many glyphs at once.
public enum KerningSide: String, Sendable {
    /// The glyph's left side (it kerns as the second glyph of a pair, "@MMK_R_").
    case left
    /// The glyph's right side (it kerns as the first glyph of a pair, "@MMK_L_").
    case right

    var prefix: String { self == .left ? FontDocument.rightGroupPrefix : FontDocument.leftGroupPrefix }
}

extension FontDocument {

    /// Group name → member glyph names, for one side.
    public func kerningGroups(side: KerningSide) -> [String: [String]] {
        var groups: [String: [String]] = [:]
        for glyph in glyphs {
            if let group = side == .left ? glyph.leftKerningGroup : glyph.rightKerningGroup {
                groups[group, default: []].append(glyph.name)
            }
        }
        return groups
    }

    /// Renames a group on every glyph and in every master's kerning. A name
    /// already in use merges the two (pairs the target already has keep their
    /// value); nil removes the group and its pairs.
    public mutating func renameKerningGroup(_ old: String, to new: String?, side: KerningSide) {
        let new = new?.trimmingCharacters(in: .whitespaces)
        let target = new?.isEmpty == false ? new : nil
        guard target != old else { return }
        for g in glyphs.indices {
            switch side {
            case .left where glyphs[g].leftKerningGroup == old: glyphs[g].leftKerningGroup = target
            case .right where glyphs[g].rightKerningGroup == old: glyphs[g].rightKerningGroup = target
            default: break
            }
        }
        let oldKey = side.prefix + old, newKey = target.map { side.prefix + $0 }
        for (master, table) in kerning {
            var table = table
            if side == .right, let pairs = table.removeValue(forKey: oldKey), let newKey {
                table[newKey] = (table[newKey] ?? [:]).merging(pairs) { kept, _ in kept }
            }
            if side == .left {
                for (left, pairs) in table {
                    guard let value = pairs[oldKey] else { continue }
                    var pairs = pairs
                    pairs.removeValue(forKey: oldKey)
                    if let newKey, pairs[newKey] == nil { pairs[newKey] = value }
                    table[left] = pairs.isEmpty ? nil : pairs
                }
            }
            kerning[master] = table
        }
        renameKernKey(in: "kerningRTL", oldKey, to: newKey, first: side == .left, second: side == .right)
    }

    /// Sets one side's group on the glyphs whose names match any of the
    /// space-separated patterns (`*` and `?` wildcards). An empty group clears
    /// it. Returns the names that changed.
    @discardableResult
    public mutating func assignKerningGroup(_ group: String?, side: KerningSide, toGlyphsMatching patterns: String) -> [String] {
        let group = group?.trimmingCharacters(in: .whitespaces)
        let value = group?.isEmpty == false ? group : nil
        let list = patterns.split(whereSeparator: { $0 == " " || $0 == "," || $0 == "\n" }).map(String.init)
        var changed: [String] = []
        for g in glyphs.indices where list.contains(where: { Self.glob($0, glyphs[g].name) }) {
            switch side {
            case .left where glyphs[g].leftKerningGroup != value: glyphs[g].leftKerningGroup = value
            case .right where glyphs[g].rightKerningGroup != value: glyphs[g].rightKerningGroup = value
            default: continue
            }
            changed.append(glyphs[g].name)
        }
        return changed
    }

    /// Shell-style match of a whole name: `*` any run, `?` one character.
    static func glob(_ pattern: String, _ name: String) -> Bool {
        let p = Array(pattern), n = Array(name)
        var memo: [[Bool?]] = Array(repeating: Array(repeating: nil, count: n.count + 1), count: p.count + 1)
        func match(_ i: Int, _ j: Int) -> Bool {
            if let known = memo[i][j] { return known }
            let result: Bool
            if i == p.count {
                result = j == n.count
            } else if p[i] == "*" {
                result = match(i + 1, j) || (j < n.count && match(i, j + 1))
            } else {
                result = j < n.count && (p[i] == "?" || p[i] == n[j]) && match(i + 1, j + 1)
            }
            memo[i][j] = result
            return result
        }
        return match(0, 0)
    }
}
