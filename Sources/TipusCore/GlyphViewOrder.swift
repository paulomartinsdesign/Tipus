extension Glyph {
    /// The part before the first dot in a suffixed glyph name. Names such as
    /// `.notdef` have no base.
    public var alternateBaseName: String? {
        guard let dot = name.firstIndex(of: "."), dot != name.startIndex,
              name.index(after: dot) != name.endIndex else { return nil }
        return String(name[..<dot])
    }
}

extension FontDocument {
    /// Groups visible alternates after their visible bases, maintaining the
    /// incoming order of the bases and the incoming order within each group.
    public func glyphIndicesWithAdjacentAlternates(_ indices: [Int]) -> [Int] {
        guard keepsAlternatesTogether else { return indices }

        let visibleNames = Set(indices.map { glyphs[$0].name })
        var alternates: [String: [Int]] = [:]
        var remaining: [Int] = []
        for index in indices {
            if let base = glyphs[index].alternateBaseName, visibleNames.contains(base) {
                alternates[base, default: []].append(index)
            } else {
                remaining.append(index)
            }
        }
        return remaining.flatMap { index in
            [index] + (alternates.removeValue(forKey: glyphs[index].name) ?? [])
        }
    }
}
