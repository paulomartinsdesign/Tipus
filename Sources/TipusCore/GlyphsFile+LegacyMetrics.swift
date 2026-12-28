import Foundation

extension FontDocument {
    /// Normalize the per-master Glyphs 2 fields when opening a font so the editor
    /// and both save formats use the same metric indices.
    mutating func convertGlyphs2MasterMetrics() {
        if extra["metrics"] == nil {
            convertLegacyZones()
        }
        for index in masters.indices {
            if let angle = masters[index].extra.removeValue(forKey: "italicAngle")?.text.flatMap(Double.init) {
                setItalicAngle(angle, master: index)
            }
        }
        guard extra["stems"] == nil else { return }
        let widths = masters.map { stemValues(of: $0) }
        let horizontal = widths.map { $0.horizontal.count }.max() ?? 0
        let vertical = widths.map { $0.vertical.count }.max() ?? 0
        guard horizontal + vertical > 0 else { return }
        let h: [PlistValue] = (0..<horizontal).map {
            .dict(["name": .string("hStem\($0)"), "horizontal": .number("1")])
        }
        let v: [PlistValue] = (0..<vertical).map { .dict(["name": .string("vStem\($0)")]) }
        extra["stems"] = .array(h + v)
        for (i, row) in widths.enumerated() {
            let hPadding = Array(repeating: 0.0, count: horizontal - row.horizontal.count)
            let vPadding = Array(repeating: 0.0, count: vertical - row.vertical.count)
            setStemValues(row.horizontal + hPadding + row.vertical + vPadding, master: i)
            masters[i].extra.removeValue(forKey: "horizontalStems")
            masters[i].extra.removeValue(forKey: "verticalStems")
        }
    }

    private mutating func convertLegacyZones() {
        guard masters.contains(where: { $0.extra["alignmentZones"] != nil }) else { return }
        let standard = Glyphs3Metrics.written
        var metrics: [PlistValue] = standard.map { .dict(["type": .string($0)]) }
        // Unnamed legacy zones have no shared ID. Share a custom metric only
        // when the coordinates agree, allowing repeated coordinates in a master.
        var customSlots: [Double: [Int]] = [:]
        for i in masters.indices {
            let master = masters[i]
            var values: [PlistValue] = []
            var used = Set<Int>()
            for zone in alignmentZones(of: master) {
                let type = zone.position == 0 ? Glyphs3Metrics.baseline : standard.first {
                    Glyphs3Metrics.value(of: master, type: $0) == zone.position
                }
                let slot: Int
                if let type, let index = standard.firstIndex(of: type), !used.contains(index) {
                    slot = index
                } else if let index = customSlots[zone.position]?.first(where: { !used.contains($0) }) {
                    slot = index
                } else {
                    slot = metrics.count
                    customSlots[zone.position, default: []].append(slot)
                    metrics.append(.dict(["name": .string("Zone \(slot - standard.count + 1)")]))
                }
                used.insert(slot)
                while values.count <= slot { values.append(.dict([:])) }
                values[slot] = .dict(["pos": .number(GlyphsFile.number(zone.position)),
                                      "over": .number(GlyphsFile.number(zone.size))])
            }
            // Adding the first zone to another master must not fabricate
            // an empty metricValues array on this untouched master.
            if !values.isEmpty || master.extra["alignmentZones"] != nil {
                masters[i].extra["metricValues"] = .array(values)
            }
            masters[i].extra.removeValue(forKey: "alignmentZones")
        }
        extra["metrics"] = .array(metrics)
    }
}
