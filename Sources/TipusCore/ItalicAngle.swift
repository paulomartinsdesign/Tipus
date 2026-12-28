import Foundation

extension FontDocument {
    /// A master's italic angle (Glyphs sign: positive leans right).
    public func italicAngle(ofMaster index: Int) -> Double {
        guard masters.indices.contains(index) else { return 0 }
        return ExportParameters(font: self, master: masters[index]).italicAngle
    }

    /// Sets a master's italic angle: the Glyphs 2 `italicAngle` key when the
    /// master has it, else the "italic angle" metric of Glyphs 3 (added to the
    /// font's metric list when missing).
    public mutating func setItalicAngle(_ angle: Double, master index: Int) {
        guard masters.indices.contains(index) else { return }
        if masters[index].extra["italicAngle"] != nil {
            masters[index].extra["italicAngle"] = .number(GlyphsFile.number(angle))
            return
        }
        var metrics = extra["metrics"]?.array ?? Glyphs3Metrics.written.map { .dict(["type": .string($0)]) }
        var position = metrics.firstIndex { $0.dict?["type"]?.text == "italic angle" && $0.dict?["filter"] == nil }
        if position == nil {
            guard angle != 0 else { return }
            metrics.append(.dict(["type": .string("italic angle")]))
            position = metrics.count - 1
        }
        extra["metrics"] = .array(metrics)
        var values = masters[index].extra["metricValues"]?.array ?? []
        while values.count <= position! { values.append(.dict([:])) }
        var entry = values[position!].dict ?? [:]
        entry["pos"] = angle == 0 ? nil : .number(GlyphsFile.number(angle))
        values[position!] = .dict(entry)
        masters[index].extra["metricValues"] = .array(values)
    }
}

extension FontDocument {
    /// The font's metric types in file order (`metrics`, else the default list).
    var metricTypeList: [(type: String, filtered: Bool)] {
        (extra["metrics"]?.array ?? Glyphs3Metrics.written.map { .dict(["type": .string($0)]) }).map {
            ($0.dict?["type"]?.text ?? "", $0.dict?["filter"] != nil)
        }
    }

    /// The alignment zone size ("over") of a master's metric, 0 when none.
    public func alignmentZone(ofMaster index: Int, metric type: String) -> Double {
        guard masters.indices.contains(index),
              let i = Glyphs3Metrics.index(of: type, in: metricTypeList),
              let values = masters[index].extra["metricValues"]?.array, values.indices.contains(i) else { return 0 }
        return values[i].dict?["over"]?.text.flatMap(Double.init) ?? 0
    }

    /// Sets the alignment zone of a master's metric (ascender, cap height,
    /// x-height, baseline, descender); 0 removes it.
    public mutating func setAlignmentZone(_ size: Double, master index: Int, metric type: String) {
        guard masters.indices.contains(index), let i = Glyphs3Metrics.index(of: type, in: metricTypeList) else { return }
        if extra["metrics"] == nil { extra["metrics"] = .array(Glyphs3Metrics.written.map { .dict(["type": .string($0)]) }) }
        var values = masters[index].extra["metricValues"]?.array ?? []
        while values.count <= i { values.append(.dict([:])) }
        var entry = values[i].dict ?? [:]
        entry["over"] = size == 0 ? nil : .number(GlyphsFile.number(size))
        values[i] = .dict(entry)
        masters[index].extra["metricValues"] = .array(values)
    }
}

/// A stem definition of the font (Glyphs 3 `stems`), valued per master.
public struct StemDefinition: Equatable, Sendable {
    public var name: String
    public var horizontal: Bool

    public init(name: String, horizontal: Bool) {
        self.name = name
        self.horizontal = horizontal
    }
}

extension FontDocument {
    /// The font's stems in file order.
    public var stems: [StemDefinition] {
        (extra["stems"]?.array ?? []).compactMap(\.dict).map {
            StemDefinition(name: $0["name"]?.text ?? "", horizontal: $0["horizontal"]?.text == "1")
        }
    }

    /// A master's stem values, one per stem (0 where the file has none).
    public func stemValues(ofMaster index: Int) -> [Double] {
        guard masters.indices.contains(index) else { return [] }
        var values = (masters[index].extra["stemValues"]?.array ?? []).map { $0.text.flatMap(Double.init) ?? 0 }
        while values.count < stems.count { values.append(0) }
        return Array(values.prefix(stems.count))
    }

    public mutating func setStemValues(_ values: [Double], master index: Int) {
        guard masters.indices.contains(index) else { return }
        masters[index].extra["stemValues"] = values.isEmpty ? nil : .array(values.map { .number(GlyphsFile.number($0)) })
    }

    /// Adds a stem to the font, with 0 in every master.
    public mutating func addStem(name: String, horizontal: Bool) {
        var list = extra["stems"]?.array ?? []
        var d: [String: PlistValue] = ["name": .string(name)]
        if horizontal { d["horizontal"] = .number("1") }
        list.append(.dict(d))
        let previous = masters.indices.map(stemValues(ofMaster:))
        extra["stems"] = .array(list)
        for i in masters.indices { setStemValues(previous[i] + [0], master: i) }
    }

    /// Renames stem `index` (its values stay).
    public mutating func renameStem(at index: Int, to name: String) {
        guard var list = extra["stems"]?.array, list.indices.contains(index), var d = list[index].dict else { return }
        d["name"] = .string(name)
        list[index] = .dict(d)
        extra["stems"] = .array(list)
    }

    /// Removes stem `index` from the font and its value from every master.
    public mutating func removeStem(at index: Int) {
        guard var list = extra["stems"]?.array, list.indices.contains(index) else { return }
        let previous = masters.indices.map(stemValues(ofMaster:))
        list.remove(at: index)
        extra["stems"] = list.isEmpty ? nil : .array(list)
        for i in masters.indices {
            var values = previous[i]
            if values.indices.contains(index) { values.remove(at: index) }
            setStemValues(values, master: i)
        }
    }
}
