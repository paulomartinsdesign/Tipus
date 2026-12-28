import Foundation

/// Kerning window tools: filtering the list, removing entries that do nothing,
/// and turning glyph-to-glyph pairs into group pairs.
extension FontDocument {

    /// Glyph or group name of a kerning key, without the group prefix.
    public static func kerningKeyName(_ key: String) -> String {
        for prefix in [leftGroupPrefix, rightGroupPrefix, topGroupPrefix, bottomGroupPrefix] where key.hasPrefix(prefix) {
            return String(key.dropFirst(prefix.count))
        }
        return key
    }

    /// Entries of a master whose left or right side (glyph or group name)
    /// contains `query`, ignoring case; all of them for an empty query.
    public func kerningPairs(master: String, matching query: String, direction: EditLineDirection = .leftToRight) -> [KerningPair] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let pairs = kerningPairs(master: master, direction: direction)
        guard !q.isEmpty else { return pairs }
        return pairs.filter {
            Self.kerningKeyName($0.left).lowercased().contains(q) || Self.kerningKeyName($0.right).lowercased().contains(q)
        }
    }

    /// Removes entries of a master that do nothing: value 0, or a side naming
    /// neither a glyph nor a group some glyph belongs to. Returns how many.
    @discardableResult
    public mutating func cleanUpKerning(master: String, direction: EditLineDirection = .leftToRight) -> Int {
        let leftGroups = Set(glyphs.compactMap { Self.kerningGroupKey($0, first: true, direction: direction) })
        let rightGroups = Set(glyphs.compactMap { Self.kerningGroupKey($0, first: false, direction: direction) })
        var removed = 0
        for pair in kerningPairs(master: master, direction: direction)
        where pair.value == 0
            || (!leftGroups.contains(pair.left) && glyph(named: pair.left) == nil)
            || (!rightGroups.contains(pair.right) && glyph(named: pair.right) == nil) {
            storeKerningValue(master: master, left: pair.left, right: pair.right, value: nil, direction: direction)
            removed += 1
        }
        return removed
    }

    /// Turns glyph-side entries into group entries where the glyphs have
    /// groups: an entry equal to the group pair already there is dropped; when
    /// there is no group pair, the glyph entries that would form it move there
    /// if they all agree on the value. Different values stay as exceptions.
    /// Returns how many entries were removed or moved.
    @discardableResult
    public mutating func compressKerning(master: String, direction: EditLineDirection = .leftToRight) -> Int {
        var targets: [String: [String: [KerningPair]]] = [:]
        for pair in kerningPairs(master: master, direction: direction) {
            let l = glyph(named: pair.left).flatMap { Self.kerningGroupKey($0, first: true, direction: direction) } ?? pair.left
            let r = glyph(named: pair.right).flatMap { Self.kerningGroupKey($0, first: false, direction: direction) } ?? pair.right
            guard l != pair.left || r != pair.right else { continue }
            targets[l, default: [:]][r, default: []].append(pair)
        }
        var changed = 0
        for (l, row) in targets {
            for (r, pairs) in row {
                if let existing = storedKerningValue(master: master, left: l, right: r, direction: direction) {
                    for pair in pairs where pair.value == existing {
                        storeKerningValue(master: master, left: pair.left, right: pair.right, value: nil, direction: direction)
                        changed += 1
                    }
                } else if let value = pairs.first?.value, pairs.allSatisfy({ $0.value == value }) {
                    for pair in pairs { storeKerningValue(master: master, left: pair.left, right: pair.right, value: nil, direction: direction) }
                    storeKerningValue(master: master, left: l, right: r, value: value, direction: direction)
                    changed += pairs.count
                }
            }
        }
        return changed
    }
}

extension FontDocument {
    /// The glyphs a kerning key stands for: a group's members (in font order),
    /// or the glyph itself.
    public func kerningMembers(of key: String) -> [String] {
        if key.hasPrefix(Self.topGroupPrefix) || key.hasPrefix(Self.bottomGroupPrefix) {
            let first = key.hasPrefix(Self.topGroupPrefix)
            return glyphs.filter { Self.kerningGroupKey($0, first: first, direction: .topToBottom) == key }.map(\.name)
        }
        if key.hasPrefix(Self.leftGroupPrefix) {
            let group = String(key.dropFirst(Self.leftGroupPrefix.count))
            return glyphs.filter { $0.rightKerningGroup == group }.map(\.name)
        }
        if key.hasPrefix(Self.rightGroupPrefix) {
            let group = String(key.dropFirst(Self.rightGroupPrefix.count))
            return glyphs.filter { $0.leftKerningGroup == group }.map(\.name)
        }
        return glyph(named: key) == nil ? [] : [key]
    }

    /// Edit View text showing a kerning pair: the first glyph of each side.
    public func kerningPairText(left: String, right: String, direction: EditLineDirection = .leftToRight) -> String? {
        guard let l = kerningMembers(of: left).first, let r = kerningMembers(of: right).first else { return nil }
        return direction != .rightToLeft ? "/" + l + "/" + r : "/" + r + "/" + l
    }
}
