import Foundation

/// Glyphs 3.5 (3532) replaces v2 manual X/Y pairs with zeros on save and
/// refuses to write attributes on anchors. Opt-in recovery travels as an
/// opaque value in the font's userData. It is never required for plain copies.
extension FontDocument {
    static let recoveryKey = "com.myglyphs.glyphs2Recovery.v1"
    private static let signature = "MyGlyphs-v2-1"

    private static func splitFactors(_ instance: Instance) -> PlistExtras? {
        guard instance.usesManualInterpolation, let table = instance.extra["instanceInterpolations"]?.dict,
              table.values.contains(where: { $0.array?.count == 2 }) else { return nil }
        return table
    }

    public var hasLegacySplitFactors: Bool { instances.contains { Self.splitFactors($0) != nil } }
    public var hasLegacyAnchorData: Bool {
        glyphs.contains { glyph in glyph.layers.contains { layer in
            layer.anchors.contains { $0.extra["userData"] != nil }
        } }
    }

    mutating func prepareGlyphs2Recovery() throws {
        var data = extra["userData"]?.dict ?? [:]
        guard data[Self.recoveryKey] == nil, extra["userData"] == nil || extra["userData"]?.dict != nil else {
            throw Glyphs2CopyError.unsupported("os dados de recuperação preexistentes")
        }
        var styles: [PlistValue] = [], anchors: [PlistValue] = []
        for instance in instances {
            guard let table = Self.splitFactors(instance) else { continue }
            guard instances.filter({ $0.name == instance.name && $0.axesValues == instance.axesValues }).count == 1,
                  (try? InstanceFactors(font: self, instance: instance)) != nil else {
                throw Glyphs2CopyError.unsupported("os fatores de \(instance.name) sem ambiguidade")
            }
            styles.append(.dict(["name": .string(instance.name), "values": .dict(table),
                                 "axes": .array(try instance.axesValues.map(Glyphs2Edits.number))]))
        }
        for g in glyphs.indices {
            for l in glyphs[g].layers.indices {
                let layer = glyphs[g].layers[l]
                for (a, anchor) in layer.anchors.enumerated() {
                    guard let attributes = anchor.extra["userData"] else { continue }
                    guard layer.anchors.filter({ $0.name == anchor.name }).count == 1 else {
                        throw Glyphs2CopyError.unsupported("as âncoras homônimas em \(glyphs[g].name)")
                    }
                    anchors.append(.dict(["glyph": .string(glyphs[g].name), "layer": .string(layer.layerId),
                                          "name": .string(anchor.name), "data": attributes]))
                    glyphs[g].layers[l].anchors[a].extra["userData"] = nil
                }
            }
        }
        guard !styles.isEmpty || !anchors.isEmpty else { return }
        let record: PlistValue = .dict(["signature": .string(Self.signature),
            "hadData": .number(extra["userData"] == nil ? "0" : "1"),
            "axisTags": .array(axes.map { .string($0.tag) }),
            "instances": .array(styles), "anchors": .array(anchors)])
        data[Self.recoveryKey] = .data(Data(OpenStepWriter.inline(record.anyValue).utf8))
        extra["userData"] = .dict(data)
    }

    /// Glyphs 3.5 may add all six conventional v2 axes when the source has
    /// no Axes parameter. Accept the extra coordinates only in that layout,
    /// and only when they equal the v2 defaults. A custom or moved axis is
    /// a different design location even if the style name still matches.
    private func recoveryPosition(_ values: [PlistValue], tags: [PlistValue]) -> [Double]? {
        var position = values.compactMap { $0.text.flatMap(Double.init) }
        let current = axes.map(\.tag)
        guard position.count == values.count, tags.count == position.count,
              tags.compactMap(\.string) == Array(current.prefix(tags.count)) else { return nil }
        if current.count == position.count { return position }
        guard current == ["wght", "wdth", "CUS1", "CUS2", "CUS3", "CUS4"],
              !position.isEmpty, position.count < current.count else { return nil }
        for i in position.count..<current.count { position.append(i == 1 ? 100 : 0) }
        return position
    }

    /// Do not guess between duplicates or restore over a new manual setting.
    /// Retain unmatched recovery data for a later, explicit resolution.
    @discardableResult
    mutating func recoverGlyphs2Data() -> Bool {
        guard sourceFormatVersion == 2, var data = extra["userData"]?.dict,
              case let .data(bytes)? = data[Self.recoveryKey],
              let parsed = try? OpenStepParser.parse(bytes), let record = PlistValue(parsed)?.dict,
              record["signature"]?.text == Self.signature,
              let styles = record["instances"]?.array, let anchors = record["anchors"]?.array,
              !styles.isEmpty || !anchors.isEmpty else { return false }
        var unresolved = false
        for row in styles {
            guard let d = row.dict, let name = d["name"]?.string, let axes = d["axes"]?.array,
                  let values = d["values"]?.dict else { unresolved = true; continue }
            guard let tags = record["axisTags"]?.array,
                  let position = recoveryPosition(axes, tags: tags) else { unresolved = true; continue }
            let matches = instances.indices.filter { instances[$0].name == name && instances[$0].axesValues == position }
            guard matches.count == 1, let i = matches.first,
                  instances[i].usesManualInterpolation,
                  let current = instances[i].extra["instanceInterpolations"]?.dict,
                  current.keys == values.keys, Set(values.keys).isSubset(of: masters.map(\.id)) else {
                unresolved = true
                continue
            }
            if current == values { continue }
            guard current.values.allSatisfy({ $0.text.flatMap(Double.init) == 0 }) else {
                unresolved = true
                continue
            }
            var candidate = instances[i]
            candidate.extra["instanceInterpolations"] = .dict(values)
            guard Self.splitFactors(candidate) != nil,
                  (try? InstanceFactors(font: self, instance: candidate)) != nil else { unresolved = true; continue }
            instances[i] = candidate
        }
        let index = Dictionary(grouping: glyphs.indices, by: { glyphs[$0].name })
        for row in anchors {
            guard let d = row.dict, let glyph = d["glyph"]?.string, let id = d["layer"]?.string,
                  let name = d["name"]?.string, let attributes = d["data"],
                  let matches = index[glyph], matches.count == 1, let g = matches.first else {
                unresolved = true
                continue
            }
            let layers = glyphs[g].layers.indices.filter { glyphs[g].layers[$0].layerId == id }
            guard layers.count == 1, let l = layers.first else { unresolved = true; continue }
            let candidates = glyphs[g].layers[l].anchors.indices.filter { glyphs[g].layers[l].anchors[$0].name == name }
            guard candidates.count == 1, let a = candidates.first,
                  glyphs[g].layers[l].anchors[a].extra["userData"] == nil else { unresolved = true; continue }
            glyphs[g].layers[l].anchors[a].extra["userData"] = attributes
        }
        if !unresolved {
            data.removeValue(forKey: Self.recoveryKey)
            extra["userData"] = data.isEmpty && record["hadData"]?.text == "0" ? nil : .dict(data)
        }
        return true
    }
}
