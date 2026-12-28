import Foundation

extension GlyphsFile {
    private static let legacyHintTypes: [String: String] = {
        let current = ["TopGhost", "BottomGhost", "Stem", "Flex", "TTStem", "TTShift", "TTSnap",
                       "TTInterpolate", "TTDiagonal", "TTDelta", "Tag", "Corner", "Cap",
                       "Brush", "Segment", "Auto", "Unknown"]
        var types = Dictionary(uniqueKeysWithValues: current.map { ($0.lowercased(), $0) })
        for (name, modern) in [("anchor", "TTSnap"), ("align", "TTShift"), ("interpolate", "TTInterpolate"),
                               ("diagonal", "TTDiagonal"), ("delta", "TTDelta")] {
            types[name] = modern
            types["tt" + name] = modern
        }
        return types
    }()

    /// A v2 node, inflection or intersection is a brace-delimited index path.
    /// Sidebearings and ghost directions remain symbolic in v3.
    static func legacyHintReference(_ value: PlistValue) -> PlistValue {
        guard let text = value.string, text.first == "{", text.last == "}" else { return value }
        let parts = text.dropFirst().dropLast().split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        if parts.count == 1, ["lsb", "rsb", "up", "down"].contains(parts[0]) {
            return .string(parts[0])
        }
        let indices = parts.compactMap(UInt32.init)
        guard (2...4).contains(parts.count), indices.count == parts.count else { return value }
        return .array(indices.map { .number(String($0)) })
    }

    /// Convert only fields whose representation changed. Preserve record order,
    /// settings and additional keys, even for instructions the editor cannot execute.
    static func legacyHint(_ item: PlistValue) -> PlistValue {
        guard var hint = item.dict else { return item }
        for key in ["origin", "target", "other1", "other2"] {
            if let ref = hint[key] { hint[key] = legacyHintReference(ref) }
        }
        for key in ["place", "scale"] {
            if let value = hint[key] { hint[key] = legacyPair(value) }
        }
        hint = numericFlags(hint, keys: ["horizontal"])
        if let type = hint["type"]?.text, let modern = legacyHintTypes[type.lowercased()] {
            hint["type"] = .string(modern)
        } else if hint["type"] == nil, hint["name"] == nil, hint["target"]?.array != nil {
            hint["type"] = .string("Stem")
        }
        if let type = hint["type"]?.text, type == "TopGhost" || type == "BottomGhost" {
            hint["horizontal"] = .number("1")
            hint["target"] = .string(type == "TopGhost" ? "down" : "up")
        }
        return .dict(hint)
    }
}

extension Layer {
    /// Map shape indices only. The third entry identifies an inflection, while
    /// four entries mean two shape/node pairs. Never redirect a hint onto an
    /// unrelated node if a projected outline became a component again.
    mutating func remapHintShapes(_ indices: [Int?]) -> Bool {
        guard let value = extra["hints"] else { return true }
        guard var hints = value.array else { return false }
        for i in hints.indices {
            guard var hint = hints[i].dict else { return false }
            for key in ["origin", "target", "other1", "other2"] {
                guard let ref = hint[key] else { continue }
                let canonical = GlyphsFile.legacyHintReference(ref)
                if let symbol = canonical.string, ["lsb", "rsb", "up", "down"].contains(symbol) { continue }
                guard var parts = canonical.array, (2...4).contains(parts.count) else { return false }
                for offset in parts.count == 4 ? [0, 2] : [0] {
                    guard let old = parts[offset].text.flatMap(Int.init), indices.indices.contains(old),
                          let new = indices[old] else { return false }
                    parts[offset] = .number(String(new))
                }
                hint[key] = .array(parts)
            }
            hints[i] = .dict(hint)
        }
        extra["hints"] = .array(hints)
        return true
    }
}
