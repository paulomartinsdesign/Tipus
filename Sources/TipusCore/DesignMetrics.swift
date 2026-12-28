import Foundation

/// A row in a master's metricValues array. Its slot, not its display name,
/// identifies it across masters, even for duplicate or filtered definitions.
public struct DesignMetric: Equatable, Sendable {
    public let slot: Int
    public let type: String
    public let name: String
    public let position: Double
    public let overshoot: Double
    public let filtered: Bool
    public let primary: Bool
    public var custom: Bool { type.isEmpty && !filtered }
}

extension FontDocument {
    private var metricDefinitions: [PlistValue] {
        extra["metrics"]?.array ?? Glyphs3Metrics.written.map { .dict(["type": .string($0)]) }
    }

    public func designMetrics(of master: FontMaster) -> [DesignMetric] {
        let definitions = metricDefinitions
        let types = metricTypeList
        let values = master.extra["metricValues"]?.array ?? []
        return definitions.indices.compactMap { i in
            let (type, filtered) = types[i]
            guard type != "italic angle" else { return nil }
            let primary = Glyphs3Metrics.index(of: type, in: types) == i && Glyphs3Metrics.written.contains(type)
            let data = values.indices.contains(i) ? values[i].dict : nil
            let pos = primary && type != "baseline" ? Glyphs3Metrics.value(of: master, type: type)
                : data?["pos"]?.text.flatMap(Double.init) ?? 0
            let over = data?["over"]?.text.flatMap(Double.init) ?? 0
            return DesignMetric(slot: i, type: type, name: definitions[i].dict?["name"]?.text ?? "",
                                position: pos, overshoot: over, filtered: filtered, primary: primary)
        }
    }

    /// Do not apply a script-specific exception globally.
    public func drawingMetrics(of master: FontMaster) -> [DesignMetric] {
        designMetrics(of: master).filter { !$0.filtered && $0.position.isFinite && $0.overshoot.isFinite }
    }

    public mutating func setDesignMetric(master index: Int, slot: Int, position: Double? = nil, overshoot: Double? = nil) {
        guard masters.indices.contains(index), position?.isFinite != false, overshoot?.isFinite != false,
              let row = designMetrics(of: masters[index]).first(where: { $0.slot == slot }) else { return }
        var values = masters[index].extra["metricValues"]?.array ?? []
        var entry = values.indices.contains(slot) ? values[slot].dict ?? [:] : [:]
        var write = false
        if let position, position != row.position {
            switch row.primary ? row.type : "" {
            case "ascender": masters[index].ascender = position
            case "cap height": masters[index].capHeight = position
            case "x-height": masters[index].xHeight = position
            case "descender": masters[index].descender = position
            default:
                entry["pos"] = position == 0 ? nil : .number(GlyphsFile.number(position))
                write = true
            }
        }
        if let overshoot, overshoot != row.overshoot {
            entry["over"] = overshoot == 0 ? nil : .number(GlyphsFile.number(overshoot))
            write = true
        }
        guard write else { return }
        if extra["metrics"] == nil { extra["metrics"] = .array(metricDefinitions) }
        while values.count <= slot { values.append(.dict([:])) }
        values[slot] = .dict(entry)
        masters[index].extra["metricValues"] = .array(values)
    }

    /// Custom metrics and named numbers share a definition across masters,
    /// but every master has its own value at the corresponding index.
    public enum NamedValue: String, Sendable {
        case metric = "metrics", number = "numbers"
        var values: String { self == .metric ? "metricValues" : "numberValues" }
        var zero: PlistValue { self == .metric ? .dict([:]) : .number("0") }
    }

    public mutating func addNamedValue(_ kind: NamedValue, name: String) {
        let rows = kind == .metric ? metricDefinitions : extra[kind.rawValue]?.array ?? []
        extra[kind.rawValue] = .array(rows + [.dict(["name": .string(name)])])
        for m in masters.indices {
            var values = masters[m].extra[kind.values]?.array ?? []
            while values.count < rows.count { values.append(kind.zero) }
            values.insert(kind.zero, at: rows.count)
            masters[m].extra[kind.values] = .array(values)
        }
    }

    public mutating func removeNamedValue(_ kind: NamedValue, at slot: Int) {
        guard var rows = extra[kind.rawValue]?.array, rows.indices.contains(slot),
              rows[slot].dict?["type"] == nil, rows[slot].dict?["filter"] == nil else { return }
        rows.remove(at: slot)
        extra[kind.rawValue] = rows.isEmpty && kind == .number ? nil : .array(rows)
        for m in masters.indices {
            guard var values = masters[m].extra[kind.values]?.array, values.indices.contains(slot) else { continue }
            values.remove(at: slot)
            masters[m].extra[kind.values] = values.isEmpty ? nil : .array(values)
        }
    }

    public mutating func setNamedNumber(_ value: Double, master index: Int, slot: Int) {
        guard value.isFinite, masters.indices.contains(index), extra["numbers"]?.array?.indices.contains(slot) == true else { return }
        var values = masters[index].extra["numberValues"]?.array ?? []
        while values.count <= slot { values.append(.number("0")) }
        values[slot] = .number(GlyphsFile.number(value))
        masters[index].extra["numberValues"] = .array(values)
    }
}
