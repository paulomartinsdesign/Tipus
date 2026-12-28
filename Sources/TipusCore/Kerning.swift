import Foundation

/// Physical sides in horizontal text, upper then lower glyph in vertical text.
public struct KerningPair: Hashable, Sendable {
    public var left: String
    public var right: String
    public var value: Double

    public init(left: String, right: String, value: Double) {
        self.left = left
        self.right = right
        self.value = value
    }

    public var isLeftGroup: Bool { left.hasPrefix(FontDocument.leftGroupPrefix) || left.hasPrefix(FontDocument.topGroupPrefix) }
    public var isRightGroup: Bool { right.hasPrefix(FontDocument.rightGroupPrefix) || right.hasPrefix(FontDocument.bottomGroupPrefix) }
}

extension FontDocument {
    public static let leftGroupPrefix = "@MMK_L_"
    public static let rightGroupPrefix = "@MMK_R_"

    public static let topGroupPrefix = "@MMK_T_"
    public static let bottomGroupPrefix = "@MMK_B_"

    /// A group on the bottom edge of the top glyph supplies the first key.
    public static func kerningGroupKey(_ glyph: Glyph, first: Bool, direction: EditLineDirection) -> String? {
        if direction == .topToBottom {
            guard let group = glyph.extra[first ? "kernBottom" : "kernTop"]?.text, !group.isEmpty else { return nil }
            return (first ? topGroupPrefix : bottomGroupPrefix) + group
        }
        return first ? glyph.rightKerningGroup.map { leftGroupPrefix + $0 }
                     : glyph.leftKerningGroup.map { rightGroupPrefix + $0 }
    }

    /// Keys a pair of glyphs can be kerned under, most specific first:
    /// glyph–glyph, glyph–group, group–glyph, group–group.
    private func kerningKeys(left: Glyph, right: Glyph, direction: EditLineDirection) -> [(String, String)] {
        let groups = kerningGroupKeys(left: left, right: right, direction: direction)
        let l = [left.name] + (groups.left.map { [$0] } ?? [])
        let r = [right.name] + (groups.right.map { [$0] } ?? [])
        var keys: [(String, String)] = [(l[0], r[0])]
        if r.count > 1 { keys.append((l[0], r[1])) }
        if l.count > 1 { keys.append((l[1], r[0])) }
        if l.count > 1 && r.count > 1 { keys.append((l[1], r[1])) }
        return keys
    }

    private func kerningGroupKeys(left: Glyph, right: Glyph, direction: EditLineDirection) -> (left: String?, right: String?) {
        (Self.kerningGroupKey(left, first: true, direction: direction),
         Self.kerningGroupKey(right, first: false, direction: direction))
    }

    /// Kerning between two glyphs in a master, and the entry that provides it.
    public func kerning(master: String, left: String, right: String,
                        direction: EditLineDirection = .leftToRight) -> KerningPair? {
        guard let lg = glyph(named: left), let rg = glyph(named: right) else { return nil }
        return resolvedKerning(master: master, left: lg, right: rg, direction: direction)
    }

    /// Layout already has the two glyphs. Avoid searching the document by
    /// name again for every pair in a long line.
    func resolvedKerning(master: String, left: Glyph, right: Glyph,
                         direction: EditLineDirection) -> KerningPair? {
        for (l, r) in kerningKeys(left: left, right: right, direction: direction) {
            if let value = storedKerningValue(master: master, left: l, right: r, direction: direction) {
                return KerningPair(left: l, right: r, value: value)
            }
        }
        return nil
    }

    /// Resolve adjacent glyphs supplied in logical text order. The returned
    /// pair has physical left and right sides for the editor's controls.
    public func editLineKerning(master: String, previous: String, current: String,
                                direction: EditLineDirection) -> KerningPair? {
        if direction != .rightToLeft {
            return kerning(master: master, left: previous, right: current, direction: direction)
        }
        return kerning(master: master, left: current, right: previous, direction: direction)
    }

    func storedKerningValue(master: String, left: String, right: String,
                                    direction: EditLineDirection) -> Double? {
        if direction == .leftToRight { return kerning[master]?[left]?[right] }
        if direction == .topToBottom {
            return extra["kerningVertical"]?.dict?[master]?.dict?[left]?.dict?[right]?.text.flatMap(Double.init)
        }
        // Glyphs stores the rightmost glyph first in kerningRTL.
        return extra["kerningRTL"]?.dict?[master]?.dict?[right]?.dict?[left]?.text.flatMap(Double.init)
    }

    /// Changes just one stored pair and prunes any rows that become empty.
    mutating func storeKerningValue(master: String, left: String, right: String,
                                            value: Double?, direction: EditLineDirection) {
        if direction == .leftToRight {
            var row = kerning[master]?[left] ?? [:]
            row[right] = value
            var table = kerning[master] ?? [:]
            table[left] = row.isEmpty ? nil : row
            kerning[master] = table.isEmpty ? nil : table
        } else {
            let key = direction == .topToBottom ? "kerningVertical" : "kerningRTL"
            let (first, second) = direction == .topToBottom ? (left, right) : (right, left)
            var masters = extra[key]?.dict ?? [:]
            var table = masters[master]?.dict ?? [:]
            var row = table[first]?.dict ?? [:]
            row[second] = value.map { .number(GlyphsFile.number($0)) }
            table[first] = row.isEmpty ? nil : .dict(row)
            masters[master] = table.isEmpty ? nil : .dict(table)
            extra[key] = masters.isEmpty ? nil : .dict(masters)
        }
    }

    /// Sets (or with nil removes) kerning between two physical sides. By
    /// default, use the glyphs' groups; `exception` uses their names.
    public mutating func setKerning(master: String, left: String, right: String, value: Double?,
                                    exception: Bool = false, direction: EditLineDirection = .leftToRight) {
        guard let lg = glyph(named: left), let rg = glyph(named: right) else { return }
        let groups = kerningGroupKeys(left: lg, right: rg, direction: direction)
        let l = exception ? left : groups.left ?? left
        let r = exception ? right : groups.right ?? right
        storeKerningValue(master: master, left: l, right: r, value: value, direction: direction)
    }

    /// Adds `delta` to the kerning that applies between two glyphs. The entry
    /// in force is edited in place unless a glyph–glyph exception was requested.
    public mutating func adjustKerning(master: String, left: String, right: String, by delta: Double,
                                       exception: Bool = false, direction: EditLineDirection = .leftToRight) {
        let pair = kerning(master: master, left: left, right: right, direction: direction)
        let value = (pair?.value ?? 0) + delta
        if let pair, !exception || (pair.left == left && pair.right == right) {
            storeKerningValue(master: master, left: pair.left, right: pair.right,
                              value: value == 0 ? nil : value, direction: direction)
        } else {
            setKerning(master: master, left: left, right: right, value: value == 0 ? nil : value,
                       exception: exception, direction: direction)
        }
    }

    /// Sets the value of the entry in force, or adds a pair between groups.
    public mutating func setKerningValue(master: String, left: String, right: String, value: Double,
                                         direction: EditLineDirection = .leftToRight) {
        if let pair = kerning(master: master, left: left, right: right, direction: direction) {
            storeKerningValue(master: master, left: pair.left, right: pair.right, value: value, direction: direction)
        } else {
            setKerning(master: master, left: left, right: right, value: value, direction: direction)
        }
    }

    /// A locked side uses the glyph's group. A glyph with no group counts as locked.
    public func kerningLocks(master: String, left: String, right: String,
                            direction: EditLineDirection = .leftToRight) -> (left: Bool, right: Bool) {
        guard let lg = glyph(named: left), let rg = glyph(named: right) else { return (true, true) }
        let pair = kerning(master: master, left: left, right: right, direction: direction)
        let groups = kerningGroupKeys(left: lg, right: rg, direction: direction)
        return (groups.left == nil || (pair?.isLeftGroup ?? true),
                groups.right == nil || (pair?.isRightGroup ?? true))
    }

    /// Opens a lock by making a glyph exception. Closing it makes the less
    /// specific entry apply again or moves the value to that entry.
    public mutating func setKerningLock(master: String, left: String, right: String, leftSide: Bool,
                                        locked: Bool, direction: EditLineDirection = .leftToRight) {
        guard let lg = glyph(named: left), let rg = glyph(named: right) else { return }
        let groups = kerningGroupKeys(left: lg, right: rg, direction: direction)
        guard (leftSide ? groups.left : groups.right) != nil else { return }
        var locks = kerningLocks(master: master, left: left, right: right, direction: direction)
        guard (leftSide ? locks.left : locks.right) != locked else { return }
        let current = kerning(master: master, left: left, right: right, direction: direction)
        if leftSide { locks.left = locked } else { locks.right = locked }
        let l = locks.left ? groups.left ?? left : left
        let r = locks.right ? groups.right ?? right : right
        if let current, !locked || !(locks.left && locks.right) {
            if !locked || storedKerningValue(master: master, left: l, right: r, direction: direction) == nil {
                storeKerningValue(master: master, left: l, right: r, value: current.value, direction: direction)
            }
        } else if !locked {
            storeKerningValue(master: master, left: l, right: r, value: 0, direction: direction)
        }
        if let current, locked {
            storeKerningValue(master: master, left: current.left, right: current.right, value: nil, direction: direction)
        }
    }

    /// Removes the entry in force so that a less specific entry can apply.
    public mutating func removeKerning(master: String, left: String, right: String,
                                       direction: EditLineDirection = .leftToRight) {
        guard let pair = kerning(master: master, left: left, right: right, direction: direction) else { return }
        storeKerningValue(master: master, left: pair.left, right: pair.right, value: nil, direction: direction)
    }

    /// Keeps a direction-specific table in sync when a glyph or group is renamed. The flags
    /// refer to the first and second keys in the file's logical order.
    mutating func renameKernKey(in tableKey: String, _ old: String, to new: String?, first: Bool, second: Bool) {
        guard var masters = extra[tableKey]?.dict else { return }
        for (master, value) in masters {
            guard var table = value.dict else { continue }
            if first, let removed = table.removeValue(forKey: old), let new {
                let kept = table[new]?.dict ?? [:]
                table[new] = .dict(kept.merging(removed.dict ?? [:]) { existing, _ in existing })
            }
            if second {
                for (left, value) in table {
                    guard var row = value.dict, let removed = row.removeValue(forKey: old) else { continue }
                    if let new, row[new] == nil { row[new] = removed }
                    table[left] = row.isEmpty ? nil : .dict(row)
                }
            }
            masters[master] = table.isEmpty ? nil : .dict(table)
        }
        extra[tableKey] = masters.isEmpty ? nil : .dict(masters)
    }

    /// Changes the selected stored row, which may name groups on either side.
    public mutating func editKerningEntry(master: String, pair: KerningPair, value: Double?,
                                          direction: EditLineDirection = .leftToRight) {
        guard value?.isFinite != false,
              storedKerningValue(master: master, left: pair.left, right: pair.right, direction: direction) != nil else { return }
        storeKerningValue(master: master, left: pair.left, right: pair.right, value: value, direction: direction)
    }

    func fileKerningTable(master: String, direction: EditLineDirection) -> [String: [String: Double]] {
        if direction == .leftToRight { return kerning[master] ?? [:] }
        let key = direction == .topToBottom ? "kerningVertical" : "kerningRTL"
        return extra[key]?.dict?[master]?.dict?.compactMapValues { row in
            row.dict?.compactMapValues { $0.text.flatMap(Double.init) }
        } ?? [:]
    }

    /// Stored entries in physical left/right order, sorted by their keys.
    public func kerningPairs(master: String, direction: EditLineDirection = .leftToRight) -> [KerningPair] {
        let rtl = direction == .rightToLeft
        return fileKerningTable(master: master, direction: direction).flatMap { first, row in
            row.map { second, value in
                KerningPair(left: rtl ? second : first, right: rtl ? first : second, value: value)
            }
        }.sorted { ($0.left, $0.right) < ($1.left, $1.right) }
    }

    /// Glyph names in a kerning group, for one side.
    public func glyphs(inGroup group: String, side: MetricSide) -> [String] {
        glyphs.filter { (side == .left ? $0.leftKerningGroup : $0.rightKerningGroup) == group }.map(\.name)
    }

    /// Kerning at a design location: each entry interpolated between the masters
    /// (an entry missing in a master counts as 0).
    public func interpolatedKerning(at location: [Double], direction: EditLineDirection = .leftToRight) throws -> [String: [String: Double]] {
        try interpolatedKerning(weights: masterWeights(at: location), direction: direction)
    }

    func interpolatedKerning(weights: [Double], direction: EditLineDirection) -> [String: [String: Double]] {
        var result: [String: [String: Double]] = [:]
        for (master, weight) in zip(masters, weights) where weight != 0 {
            for (l, row) in fileKerningTable(master: master.id, direction: direction) {
                for (r, value) in row { result[l, default: [:]][r, default: 0] += value * weight }
            }
        }
        return result
    }
}
