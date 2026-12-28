import Foundation

extension Glyphs2Edits {
    private static func tuple(_ value: PlistValue) -> PlistValue {
        guard let items = value.array, items.allSatisfy({ $0.text != nil }) else { return value }
        return .string("{" + items.compactMap(\.text).joined(separator: ", ") + "}")
    }

    private static func legacyHint(_ entry: PlistValue) -> PlistValue {
        guard var fields = entry.dict else { return entry }
        let names = ["TTSnap": "Anchor", "TTShift": "Align", "TTInterpolate": "Interpolate",
                     "TTDiagonal": "Diagonal", "TTDelta": "Delta"]
        if let type = fields["type"]?.text, let name = names[type] { fields["type"] = .string(name) }
        for key in ["origin", "target", "other1", "other2", "scale", "place"] {
            guard let value = fields[key] else { continue }
            if let side = value.string, ["lsb", "rsb"].contains(side) {
                fields[key] = .string("{\(side)}")
            } else { fields[key] = tuple(value) }
        }
        return .dict(fields)
    }

    private static func positioned(_ item: PlistValue) -> PlistValue {
        guard var d = item.dict else { return item }
        if let pair = d.removeValue(forKey: "pos") { d["position"] = tuple(pair) }
        return .dict(d)
    }

    static func layerData(from a: PlistExtras, to b: PlistExtras, in fields: inout Fields) {
        for (key, encode) in [("hints", legacyHint), ("annotations", positioned)] where a[key] != b[key] {
            guard let next = b[key]?.array else { fields[key] = .value(nil); continue }
            let prior = a[key]?.array ?? []
            if prior.count == next.count {
                fields[key] = .difference(.array(prior.map(encode)), .array(next.map(encode)))
            } else {
                // Keep the spelling of existing records even if their indices
                // change. Some legacy hints carry unrecognized vendor settings.
                fields[key] = .edit { raw in
                    var unchanged: [PlistValue: [PlistValue]] = [:]
                    let items = raw?.array ?? []
                    guard items.count == prior.count else { throw Failure.unsupported("a lista \(key)") }
                    for (read, saved) in zip(prior, items).reversed() { unchanged[read, default: []].append(saved) }
                    return .array(next.map { unchanged[$0]?.popLast() ?? encode($0) })
                }
            }
        }
    }

    /// The editing API creates v3 guides when no previous guides exist.
    /// Use the corresponding v2 record in the temporary verification model.
    static func normalizeGuides(_ extra: inout PlistExtras) throws {
        guard let rows = extra["guides"]?.array else { return }
        guard extra["guideLines"] == nil else { throw Failure.unsupported("dois formatos de guia simultâneos") }
        extra["guideLines"] = .array(rows.map { item in
            guard var d = positioned(item).dict else { return item }
            if d["position"] == nil { d["position"] = .string("{0, 0}") }
            if let alignment = d.removeValue(forKey: "orientation") { d["alignment"] = alignment }
            return .dict(d)
        })
        extra["guides"] = nil
    }
}
