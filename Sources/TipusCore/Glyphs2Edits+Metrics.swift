import Foundation

extension Glyphs2Edits {
    /// Older sources store locations in positional keys. In late v2 files
    /// axesValues may override just a prefix of those keys. Update both where
    /// present and keep unrelated coordinates (including hidden axes) intact.
    private static func coordinates(_ old: [Double], _ new: [Double], keys: [String],
                                    extra: inout PlistExtras, fields: inout Fields) throws {
        guard old != new else { return }
        guard old.count == new.count else { throw Failure.unsupported("o número de eixos") }
        var changed: [Int: PlistValue] = [:]
        for i in new.indices where old[i] != new[i] {
            let value = try number(new[i])
            changed[i] = value
            if keys.indices.contains(i) {
                fields[keys[i]] = .value(value)
                // Positional keys are also reflected in the v2 extra metadata.
                extra[keys[i]] = value
            }
        }
        fields["axesValues"] = .edit { prior in
            guard var array = prior?.array else { return prior }
            for (i, v) in changed where array.indices.contains(i) { array[i] = v }
            return .array(array)
        }
    }

    static func design(_ old: FontDocument, _ target: inout FontDocument, changes: inout Fields) throws {
        guard old.instances.count == target.instances.count, old.masters.count == target.masters.count else {
            throw Failure.unsupported("a criação ou exclusão de masters ou instâncias")
        }
        var instances: [Int: OpenStepPatch] = [:]
        for i in target.instances.indices where old.instances[i] != target.instances[i] {
            let a = old.instances[i], b = target.instances[i]
            var fields = instance(a, b)
            try coordinates(a.axesValues, b.axesValues, keys: GlyphsFile.instanceAxisKeys,
                            extra: &target.instances[i].extra, fields: &fields)
            instances[i] = .fields(fields)
        }
        if !instances.isEmpty { changes["instances"] = .items(instances) }

        var masters: [Int: OpenStepPatch] = [:]
        for i in target.masters.indices where old.masters[i] != target.masters[i] {
            let a = old.masters[i], b = target.masters[i]
            let oldAngle = old.italicAngle(ofMaster: i)
            let angle = target.italicAngle(ofMaster: i)
            var fields = try master(a, b, preserveName: oldAngle != angle)
            if oldAngle != angle { fields["italicAngle"] = .value(try number(angle)) }
            try coordinates(a.axesValues, b.axesValues, keys: GlyphsFile.masterAxisKeys,
                            extra: &target.masters[i].extra, fields: &fields)
            try zones(old, &target, master: i, fields: &fields)
            let previous = old.stemValues(of: a), current = target.stemValues(of: b)
            for (name, from, to) in [("horizontalStems", previous.horizontal, current.horizontal),
                                      ("verticalStems", previous.vertical, current.vertical)] where from != to {
                fields[name] = .value(.array(try to.map(number)))
            }
            masters[i] = .fields(fields)
        }
        if !masters.isEmpty { changes["fontMaster"] = .items(masters) }
    }

    private static func zones(_ old: FontDocument, _ target: inout FontDocument, master i: Int,
                              fields: inout Fields) throws {
        let previous = old.alignmentZones(of: old.masters[i]).map { [$0.position, $0.size] }
        let next = target.alignmentZones(of: target.masters[i]).map { [$0.position, $0.size] }
        guard previous != next else { return }
        // Keep the original order, even when it differs from the editor's
        // metric order. Absolute zones do not move with unrelated metrics.
        fields["alignmentZones"] = .edit { original in
            var order = Array(previous.indices)
            var rows: [PlistValue] = []
            for raw in original?.array ?? [] {
                let pair = FontDocument.numbers(raw)
                guard let slot = order.firstIndex(where: { previous[$0] == pair }) else {
                    rows.append(raw)
                    continue
                }
                let index = order.remove(at: slot)
                if next.indices.contains(index) {
                    rows.append(try next[index] == pair ? raw : point(next[index]))
                }
            }
            guard order.isEmpty else { throw Failure.unsupported("as zonas de alinhamento") }
            rows += try next.dropFirst(previous.count).map(point)
            return .array(rows)
        }
        // Modeled metrics are authoritative. On re-open the reader derives
        // the matching position from the zone paired with each one.
        let types = target.metricTypeList
        var values = target.masters[i].extra["metricValues"]?.array ?? []
        for type in Glyphs3Metrics.modeled + [Glyphs3Metrics.baseline] {
            guard let slot = Glyphs3Metrics.index(of: type, in: types), values.indices.contains(slot),
                  var entry = values[slot].dict, entry["over"] != nil else { continue }
            let value = type == Glyphs3Metrics.baseline ? 0 : Glyphs3Metrics.value(of: target.masters[i], type: type)
            entry["pos"] = .number(GlyphsFile.number(value))
            values[slot] = .dict(entry)
        }
        target.masters[i].extra["metricValues"] = .array(values)
    }
}
