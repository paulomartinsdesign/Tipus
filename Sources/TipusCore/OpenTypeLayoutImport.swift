import Foundation

/// Recover only positioning and substitutions the editor can represent.
/// A damaged or excessive optional table must not make the outlines inaccessible.
struct OpenTypeLayoutImport {
    private let count: Int
    private var work = 4_000_000
    private var pairs: [Int: Int] = [:]

    static func apply(_ tables: [String: FontBytes], to font: inout FontDocument, master: String, names: [String]) {
        font.kerning[master] = kerning(tables, names: names)
        if let gsub = tables["GSUB"] {
            var reader = Self(count: names.count)
            font.features = (try? reader.substitutions(gsub, names: names)) ?? []
        }
    }

    private static func kerning(_ tables: [String: FontBytes], names: [String]) -> [String: [String: Double]]? {
        var reader = Self(count: names.count)
        if let gpos = tables["GPOS"] {
            do { try reader.positioning(gpos) }
            catch { reader = Self(count: names.count) }
        }
        if reader.pairs.isEmpty, let kern = tables["kern"] {
            do { try reader.legacy(kern) }
            catch { return nil }
        }
        guard !reader.pairs.isEmpty else { return nil }
        var result: [String: [String: Double]] = [:]
        for (key, value) in reader.pairs where value != 0 {
            result[names[key >> 16], default: [:]][names[key & 65535]] = Double(value)
        }
        return result
    }

    private mutating func spend(_ n: Int = 1) throws {
        work -= n
        if work < 0 || pairs.count > 300_000 { throw FontImportError.tooLarge }
    }

    private mutating func legacy(_ table: FontBytes) throws {
        guard try table.word(0) == 0 else { return }
        var p = 4
        for _ in 0..<(try table.word(2)) {
            let size = try table.word(p + 2), flags = try table.word(p + 4)
            guard size >= 6 else { throw FontImportError.invalid }
            let sub = try table.slice(p, size)
            p += size
            guard flags & 0xff07 == 1 else { continue }
            for i in 0..<(try sub.word(6)) {
                try spend()
                let key = try sub.long(14 + i * 6), value = try sub.signed(18 + i * 6)
                if key >> 16 < count, key & 65535 < count {
                    pairs[key] = (flags & 8 == 0 ? pairs[key] ?? 0 : 0) + value
                }
            }
        }
    }

    private mutating func positioning(_ table: FontBytes) throws {
        let features = try table.slice(table.word(6)), lookups = try table.slice(table.word(8))
        var indices = Set<Int>()
        for i in 0..<(try features.word(0)) where try features.tag(2 + i * 6) == "kern" {
            let feature = try features.slice(features.word(6 + i * 6))
            let n = try feature.word(2)
            try spend(n)
            for j in 0..<n { indices.insert(try feature.word(4 + 2 * j)) }
        }
        for i in indices.sorted() {
            guard i < (try lookups.word(0)) else { throw FontImportError.invalid }
            let lookup = try lookups.slice(lookups.word(2 + i * 2)), type = try lookup.word(0)
            guard type == 2 || type == 9 else { continue }
            // First matching subtable wins within a lookup. Distinct lookups add.
            var seen = Set<Int>(), covered = Set<Int>()
            for j in 0..<(try lookup.word(4)) {
                try spend()
                var sub = try lookup.slice(lookup.word(6 + 2 * j))
                if type == 9 {
                    guard try sub.word(0) == 1, try sub.word(2) == 2 else { continue }
                    sub = try sub.slice(sub.long(4))
                }
                let f1 = try sub.word(4), f2 = try sub.word(6)
                guard f1 & 4 != 0, f1 | f2 <= 255 else { continue }
                let stride = 2 * (f1.nonzeroBitCount + f2.nonzeroBitCount)
                let advance = 2 * (f1 & 3).nonzeroBitCount
                let left = try coverage(sub.slice(sub.word(2)))
                switch try sub.word(0) {
                case 1:
                    guard left.count == (try sub.word(8)) else { throw FontImportError.invalid }
                    for (row, first) in left.enumerated() where !covered.contains(first) {
                        let set = try sub.slice(sub.word(10 + 2 * row))
                        for k in 0..<(try set.word(0)) {
                            try spend()
                            let p = 2 + k * (2 + stride), second = try set.word(p)
                            let key = first << 16 | second
                            guard second < count, seen.insert(key).inserted else { continue }
                            let n = try set.signed(p + 2 + advance)
                            if n != 0 { pairs[key, default: 0] += n }
                            if seen.count > 300_000 { throw FontImportError.tooLarge }
                        }
                    }
                case 2:
                    let rows = try sub.word(12), cols = try sub.word(14)
                    try spend(rows * cols + 2 * count)
                    let first = try classes(sub.slice(sub.word(8)), limit: rows)
                    let second = try classes(sub.slice(sub.word(10)), limit: cols)
                    let byRow = Dictionary(grouping: left.filter { !covered.contains($0) }, by: { first[$0] })
                    let byColumn = Dictionary(grouping: second.indices, by: { second[$0] })
                    for (r, a) in byRow {
                        for (c, b) in byColumn {
                            let n = try sub.signed(16 + (r * cols + c) * stride + advance)
                            if n == 0 { continue }
                            try spend(a.count * b.count)
                            for l in a {
                                for r in b {
                                    let key = l << 16 | r
                                    if !seen.contains(key) { pairs[key, default: 0] += n }
                                    if pairs.count > 300_000 { throw FontImportError.tooLarge }
                                }
                            }
                        }
                    }
                    covered.formUnion(left)
                default: continue
                }
            }
        }
    }

    private mutating func coverage(_ t: FontBytes) throws -> [Int] {
        let format = try t.word(0), n = try t.word(2)
        try spend(n)
        guard format == 1 || format == 2 else { throw FontImportError.invalid }
        var result: [Int] = []
        for i in 0..<n {
            let p = 4 + i * (format == 1 ? 2 : 6)
            let first = try t.word(p), last = format == 1 ? first : try t.word(p + 2)
            guard first <= last, first > (result.last ?? -1), last < count else { throw FontImportError.invalid }
            if format == 2, try t.word(p + 4) != result.count { throw FontImportError.invalid }
            try spend(last - first + 1)
            result.append(contentsOf: first...last)
        }
        return result
    }

    private func classes(_ t: FontBytes, limit: Int) throws -> [Int] {
        guard limit > 0 else { throw FontImportError.invalid }
        var result = [Int](repeating: 0, count: count)
        switch try t.word(0) {
        case 1:
            let start = try t.word(2), n = try t.word(4)
            guard start + n <= count else { throw FontImportError.invalid }
            for i in 0..<n { result[start + i] = try t.word(6 + 2 * i) }
        case 2:
            var previous = -1
            for i in 0..<(try t.word(2)) {
                let p = 4 + 6 * i, start = try t.word(p), end = try t.word(p + 2), value = try t.word(p + 4)
                guard start > previous, start <= end, end < count else { throw FontImportError.invalid }
                for gid in start...end { result[gid] = value }
                previous = end
            }
        default: throw FontImportError.invalid
        }
        guard result.allSatisfy({ $0 < limit }) else { throw FontImportError.invalid }
        return result
    }
}

extension OpenTypeLayoutImport {
    /// A single non-contextual lookup with the same definition across language
    /// systems can be written as simple feature code. Never guess from names.
    private mutating func substitutions(_ table: FontBytes, names: [String]) throws -> [Feature] {
        let features = try table.slice(table.word(6)), lookups = try table.slice(table.word(8))
        let tags = Set(FontDocument.featureOrder).subtracting(["aalt", "locl", "ccmp", "frac"])
        var byTag: [String: Set<Int>] = [:]
        for i in 0..<(try features.word(0)) {
            let tag = try features.tag(2 + 6 * i)
            guard tags.contains(tag) else { continue }
            let feature = try features.slice(features.word(6 + 6 * i))
            let n = try feature.word(2)
            try spend(n)
            for j in 0..<n { byTag[tag, default: []].insert(try feature.word(4 + 2 * j)) }
        }
        var result: [Feature] = []
        for tag in FontDocument.featureOrder {
            guard let group = byTag[tag], group.count == 1, let index = group.first,
                  index < (try lookups.word(0)) else { continue }
            let lookup = try lookups.slice(lookups.word(2 + 2 * index))
            if let code = try simpleRules(lookup, names: names) { result.append(Feature(tag: tag, code: code)) }
        }
        return result
    }

    private mutating func simpleRules(_ lookup: FontBytes, names: [String]) throws -> String? {
        let kind = try lookup.word(0)
        guard [1, 4, 7].contains(kind), try lookup.word(2) == 0 else { return nil }
        var lines: [String] = [], seen = Set<String>()
        // Only identifiers are interpolated into feature code, never arbitrary font text.
        func identifier(_ gid: Int) -> String? {
            guard names.indices.contains(gid) else { return nil }
            let name = names[gid]
            guard name.utf8.count <= 63, let first = name.utf8.first, !(48...57).contains(first),
                  name.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) ||
                      (48...57).contains($0) || $0 == 46 || $0 == 95 }) else { return nil }
            return name
        }
        for j in 0..<(try lookup.word(4)) {
            try spend()
            var type = kind, sub = try lookup.slice(lookup.word(6 + j * 2))
            if type == 7 {
                guard try sub.word(0) == 1 else { return nil }
                type = try sub.word(2)
                sub = try sub.slice(sub.long(4))
            }
            let format = try sub.word(0), inputs = try coverage(sub.slice(sub.word(2)))
            guard (type == 1 && (format == 1 || format == 2)) || (type == 4 && format == 1) else { return nil }
            if type == 4 || format == 2 {
                guard try sub.word(4) == inputs.count else { return nil }
            }
            for (i, gid) in inputs.enumerated() {
                guard let first = identifier(gid) else { return nil }
                if type == 1 {
                    let to = try format == 1 ? (gid + sub.signed(4)) & 65535 : sub.word(6 + 2 * i)
                    guard let name = identifier(to) else { return nil }
                    if seen.insert(first).inserted { lines.append("sub \(first) by \(name);") }
                } else {
                    let set = try sub.slice(sub.word(6 + 2 * i))
                    for k in 0..<(try set.word(0)) {
                        let rule = try set.slice(set.word(2 + 2 * k)), n = try rule.word(2)
                        guard (2...64).contains(n), let name = try identifier(rule.word(0)) else { return nil }
                        try spend(n)
                        var sequence = first
                        for c in 1..<n {
                            guard let component = try identifier(rule.word(2 + 2 * c)) else { return nil }
                            sequence += " " + component
                        }
                        if seen.insert(sequence).inserted { lines.append("sub \(sequence) by \(name);") }
                    }
                }
                if lines.count > 50_000 { throw FontImportError.tooLarge }
            }
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }
}
