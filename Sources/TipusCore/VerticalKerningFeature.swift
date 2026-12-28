import Foundation

extension FontDocument {
    // An authored feature (including one deliberately disabled) takes precedence.
    var generatesVerticalKerning: Bool {
        guard extra["kerningVertical"]?.dict?.isEmpty == false,
              !features.contains(where: { $0.tag == "vkrn" }) else { return false }
        // A UFO's features.fea is kept as one prefix, including feature blocks.
        return !featurePrefixes.contains { prefix in
            !prefix.disabled && prefix.code.range(of: #"(?m)^\s*feature\s+vkrn\s*\{"#, options: .regularExpression) != nil
        }
    }

    /// Emit one pair per entry, with explicit YAdvance. Inline classes avoid
    /// leaking arbitrary group names into the feature language. Exceptions
    /// precede class rules so that a pair is never adjusted twice.
    func verticalKerningCode(tables: [[String: [String: Double]]], locations: [String] = []) -> String {
        guard !tables.isEmpty else { return "" }
        let exported = Set(glyphs.filter(\.export).map(\.name))
        var groups: [String: [String]] = [:]
        for glyph in glyphs where exported.contains(glyph.name) {
            for first in [true, false] {
                if let key = Self.kerningGroupKey(glyph, first: first, direction: .topToBottom) {
                    groups[key, default: []].append(glyph.name)
                }
            }
        }
        func operand(_ key: String) -> String? {
            if let group = groups[key] { return "[" + group.joined(separator: " ") + "]" }
            return exported.contains(key) ? key : nil
        }
        var keys: [String: Set<String>] = [:]
        for table in tables {
            for (a, row) in table { keys[a, default: []].formUnion(row.keys) }
        }
        var rules = [[String]](repeating: [], count: 4)
        for a in keys.keys.sorted() {
            guard let left = operand(a) else { continue }
            for b in keys[a, default: []].sorted() {
                guard let right = operand(b) else { continue }
                let values = tables.map { table -> String in
                    let value = table[a]?[b] ?? 0
                    return String(otRound(min(32767, max(-32768, value))))
                }
                let adjustment: String
                if locations.count == tables.count, Set(values).count > 1 {
                    let points = zip(locations, values).map { $0 + ":" + $1 }
                    adjustment = "(" + points.joined(separator: " ") + ")"
                } else {
                    adjustment = values[0]
                }
                let order = (groups[a] == nil ? 0 : 2) + (groups[b] == nil ? 0 : 1)
                let prefix = order == 1 || order == 2 ? "enum " : ""
                rules[order].append("\(prefix)pos \(left) \(right) <0 0 0 \(adjustment)>;")
            }
        }
        return rules.flatMap { $0 }.joined(separator: "\n")
    }

    /// fontmake consumes a disposable source with a feature, since glyphsLib
    /// does not carry kerningVertical into UFO kerning. Variable scalars take
    /// user coordinates, while static instances need their own replacement.
    func withVerticalKerningFeature(variable: Bool) throws -> FontDocument {
        guard generatesVerticalKerning, !masters.isEmpty else { return self }
        let tables = masters.map { fileKerningTable(master: $0.id, direction: .topToBottom) }
        var copy = self
        if variable {
            let axesInUse = axes.indices.filter { i in
                Set(masters.compactMap { $0.axesValues.indices.contains(i) ? $0.axesValues[i] : nil }).count > 1
            }
            let maps = axesInUse.map { axisMap($0)?.points.map { ($0.design, $0.user) } ?? [] }
            let locations = masters.map { master in
                zip(axesInUse, maps).map { i, map in
                    let design = master.axesValues.indices.contains(i) ? master.axesValues[i] : 0
                    return axes[i].tag + "=" + GlyphsFile.number(Self.piecewise(design, map))
                }.joined(separator: ",")
            }
            let code = verticalKerningCode(tables: tables, locations: axesInUse.isEmpty ? [] : locations)
            if !code.isEmpty { copy.features.append(Feature(tag: "vkrn", code: code)) }
        } else {
            let defaultCode = verticalKerningCode(tables: [tables[0]])
            // Keep a replaceable feature even if only a later master has pairs.
            copy.features.append(Feature(tag: "vkrn", code: defaultCode.isEmpty ? "# Empty master" : defaultCode))
            func replace(_ extra: inout PlistExtras, _ table: [String: [String: Double]]) {
                let code = verticalKerningCode(tables: [table])
                guard code != defaultCode else { return }
                var params = extra["customParameters"]?.array ?? []
                params.append(.dict(["name": .string("Replace Feature"), "value": .string("vkrn;" + code)]))
                extra["customParameters"] = .array(params)
            }
            if instances.contains(where: \.active) {
                for i in instances.indices where instances[i].active && instances[i].extra["type"]?.text != "variable" {
                    let factors = try InstanceFactors(font: self, instance: instances[i])
                    let table = interpolatedKerning(weights: factors.y, direction: .topToBottom)
                    replace(&copy.instances[i].extra, table)
                }
            } else {
                for i in masters.indices { replace(&copy.masters[i].extra, tables[i]) }
            }
        }
        return copy
    }
}
