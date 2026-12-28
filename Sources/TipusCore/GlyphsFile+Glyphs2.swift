import Foundation

/// Reading Glyphs 2 files: values that format 3 stores differently.
extension GlyphsFile {

    /// Glyphs 2 masters have no `name`; it is built from width, weight and custom,
    /// leaving out "Regular", which is also the fallback.
    static func glyphs2MasterName(_ d: [String: Any]) -> String {
        var parts = ["width", "weight", "custom"].compactMap { string(d[$0]) }
            .filter { !$0.isEmpty && $0 != "Regular" }
        let custom = string(d["custom"]) ?? ""
        if (double(d["italicAngle"]) ?? 0) != 0, !custom.contains("Italic"), !custom.contains("Oblique") {
            parts.append("Italic")
        }
        return parts.isEmpty ? "Regular" : parts.joined(separator: " ")
    }

    // MARK: - Glyphs 2 axes

    static let masterAxisKeys = ["weightValue", "widthValue", "customValue", "customValue1", "customValue2", "customValue3"]
    static let instanceAxisKeys = ["interpolationWeight", "interpolationWidth", "interpolationCustom",
                                   "interpolationCustom1", "interpolationCustom2", "interpolationCustom3"]

    /// Later v2 writers can specify an instance's location as an array.
    /// Fill unspecified trailing coordinates from the legacy positional fields.
    static func glyphs2Location(_ d: [String: Any], keys: [String]) -> [Double] {
        let explicit = array(d["axesValues"])
        return (0..<max(keys.count, explicit.count)).map { i in
            if i < explicit.count, let value = double(explicit[i]) { return value }
            return (i < keys.count ? double(d[keys[i]]) : nil) ?? (i < 2 ? 100 : 0)
        }
    }

    /// Explicit axis definitions take precedence. Without them, preserve
    /// non-default coordinates even when only one master or instance uses them.
    static func glyphs2Axes(_ root: [String: Any]) -> [Axis] {
        for case let param as [String: Any] in array(root["customParameters"])
        where string(param["name"]) == "Axes" && bool(param["disabled"]) != true {
            let axes = array(param["value"]).compactMap { item -> Axis? in
                guard let d = item as? [String: Any] else { return nil }
                return Axis(name: string(d["Name"]) ?? "Axis", tag: string(d["Tag"]) ?? "XXXX",
                            hidden: bool(d["Hidden"]) ?? false)
            }
            if !axes.isEmpty { return axes }
        }
        var count = 1
        for (section, keys) in [("fontMaster", masterAxisKeys), ("instances", instanceAxisKeys)] {
            for case let record as [String: Any] in array(root[section]) {
                count = max(count, array(record["axesValues"]).count)
                for (i, key) in keys.enumerated() {
                    if let value = double(record[key]), value != (i < 2 ? 100 : 0) { count = max(count, i + 1) }
                }
            }
        }
        return (0..<count).map { i in
            switch i {
            case 0: return Axis(name: "Weight", tag: "wght")
            case 1: return Axis(name: "Width", tag: "wdth")
            case 2: return Axis(name: "Custom", tag: "XXXX")
            default: return Axis(name: "Custom \(i - 2)", tag: String(format: "X%03X", i - 2))
            }
        }
    }

    /// glyphsLib applies even disabled v2 Axes parameters when reading a v3
    /// file. Keep those inactive definitions as source metadata so they cannot
    /// replace the native axes. Preserve a pre-existing user-data entry.
    static func retireLegacyParameter(_ name: String, in extra: inout PlistExtras) {
        guard let parameters = extra["customParameters"]?.array else { return }
        let matching = parameters.filter { $0.dict?["name"]?.text == name }
        guard !matching.isEmpty else { return }
        let active = parameters.filter { $0.dict?["name"]?.text != name }
        extra["customParameters"] = active.isEmpty ? nil : .array(active)
        let disabled = matching.filter { $0.dict?["disabled"]?.text == "1" }
        if !disabled.isEmpty {
            storeLegacy(.array(disabled), as: "com.myglyphs.legacy.disabledParameters", in: &extra)
        }
        // Converting Axes and Master Name consumes just their modeled fields.
        // Retain nonstandard subkeys, duplicates and incomplete definitions.
        let converted = matching.filter { $0.dict?["disabled"]?.text != "1" }
        let extended = converted.filter { item in
            guard converted.count == 1, let record = item.dict, let value = record["value"],
                  Set(record.keys).isSubset(of: parameterKeys) else { return true }
            if name == "Master Name" { return value.string?.isEmpty != false }
            guard let axes = value.array, !axes.isEmpty else { return true }
            return axes.contains { axis in
                guard let d = axis.dict, d["Name"]?.string != nil, d["Tag"]?.string != nil else { return true }
                return !Set(d.keys).isSubset(of: ["Name", "Tag", "Hidden"])
            }
        }
        if !extended.isEmpty {
            storeLegacy(.array(extended), as: "com.myglyphs.legacy.convertedParameters", in: &extra)
        }
    }

    /// Keep existing user entries, even when a plugin already used this key.
    static func storeLegacy(_ value: PlistValue, as base: String, in extra: inout PlistExtras) {
        var userData = extra["userData"]?.dict ?? [:]
        var key = base
        var suffix = 1
        while userData[key] != nil { key = "\(base).\(suffix)"; suffix += 1 }
        userData[key] = value
        extra["userData"] = .dict(userData)
    }

    /// Keeps one location value per axis.
    static func trimLocations(_ font: inout FontDocument) {
        let n = font.axes.count
        func fit(_ v: [Double]) -> [Double] { Array((v + Array(repeating: 0, count: max(0, n - v.count))).prefix(n)) }
        guard font.sourceFormatVersion < 3 else { return }
        for i in font.masters.indices { font.masters[i].axesValues = fit(font.masters[i].axesValues) }
        for i in font.instances.indices { font.instances[i].axesValues = fit(font.instances[i].axesValues) }
    }

    /// Legacy booleans can be quoted. Convert only fields declared as flags,
    /// never a numeric-looking string inside user data or a parameter value.
    static func numericFlags(_ record: PlistExtras, keys: [String]) -> PlistExtras {
        var result = record
        for key in keys {
            if let text = record[key]?.string, text == "0" || text == "1" { result[key] = .number(text) }
        }
        return result
    }

    private static let parameterKeys: Set<String> = ["name", "value", "disabled"]

    static func legacyRecord(_ record: PlistExtras) -> PlistExtras {
        var result = numericFlags(record, keys: ["locked", "visible", "manualInterpolation", "isBold", "isItalic"])
        if let parameters = record["customParameters"]?.array {
            var archived: [PlistValue] = []
            var live: [PlistValue] = []
            for (index, item) in parameters.enumerated() {
                let fields = item.dict ?? [:]
                let valid = fields["name"]?.text?.isEmpty == false && fields["value"] != nil
                let foreign = !Set(fields.keys).isSubset(of: parameterKeys)
                if !valid || foreign {
                    archived.append(.dict(["index": .number(String(index)), "record": item]))
                }
                guard valid else { continue }
                let standard = fields.filter { parameterKeys.contains($0.key) }
                live.append(.dict(numericFlags(standard, keys: ["disabled"])))
            }
            result["customParameters"] = live.isEmpty ? nil : .array(live)
            if !archived.isEmpty {
                storeLegacy(.array(archived), as: "com.myglyphs.legacy.parameterRecords", in: &result)
            }
        }
        return result
    }

    /// Pairs in v2 use brace-delimited text, whereas v3 expects two numbers.
    /// Preserve the precision of the source and leave malformed entries alone.
    static func legacyPair(_ value: PlistValue) -> PlistValue {
        guard let text = value.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              text.first == "{", text.last == "}" else { return value }
        let parts = text.dropFirst().dropLast().split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard parts.count == 2, parts.allSatisfy({ Double($0)?.isFinite == true }) else { return value }
        return .array(parts.map(PlistValue.number))
    }

    static let legacySettingKeys = ["gridLength", "gridSubDivision", "keyboardIncrement", "keyboardIncrementBig",
                    "keyboardIncrementHuge", "snapToObjects", "disablesAutomaticAlignment",
                    "disablesNiceNames", "keepAlternatesTogether", "previewRemoveOverlap"]

    /// Convert old root settings that v3 puts under `settings`. Keep an
    /// explicit nested value when the document already has one.
    static func legacySettings(from extra: PlistExtras) -> [String: Any]? {
        var settings = extra["settings"]?.dict ?? [:]
        for key in legacySettingKeys
        where settings[key] == nil {
            settings[key] = extra[key]
        }
        settings = numericFlags(settings, keys: ["snapToObjects", "disablesAutomaticAlignment", "disablesNiceNames",
                                                  "keepAlternatesTogether", "previewRemoveOverlap"])
        return settings.isEmpty ? nil : settings.mapValues(\.anyValue)
    }

    /// Retain properties already edited in the v3 representation. Supply a
    /// missing default from the v2 field without replacing its translations.
    static func legacyProperties(of source: FontDocument) -> [Any]? {
        var font = source
        for property in FontProperty.allCases {
            guard let old = source.extra[property.glyphs2Key]?.text, !old.isEmpty else { continue }
            let entry = source.extra["properties"]?.array?.first { $0.dict?["key"]?.text == property.rawValue }?.dict
            if entry?["value"] != nil { continue }
            let hasDefault = entry?["values"]?.array?.contains {
                ["dflt", "default"].contains($0.dict?["language"]?.text ?? "")
            } ?? false
            if !hasDefault { font.setProperty(property, old) }
        }
        return font.extra["properties"]?.array?.map(\.anyValue)
    }

    /// A v2 class is a style label or a numeric override. The v3 field is numeric.
    static func legacyClass(_ key: String, in extra: PlistExtras, fromLabel: (String) -> Int) -> Int? {
        if let override = FontDocument.parameter(extra, key)?.text.flatMap(Int.init) { return override }
        guard let label = extra[key]?.text else { return nil }
        return Int(label) ?? fromLabel(label)
    }

    /// Format 2 uses `guideLines` and a point encoded as "{x, y}".
    static func legacyGuides(from extra: PlistExtras) -> [Any]? {
        if let native = extra["guides"]?.array { return native.map(\.anyValue) }
        guard let lines = extra["guideLines"]?.array, !lines.isEmpty else { return nil }
        return lines.map { item in
            guard var guide = legacyPositionedItem(item).dict else { return item.anyValue }
            let alignment = guide.removeValue(forKey: "alignment")
            if guide["orientation"] == nil { guide["orientation"] = alignment }
            return numericFlags(guide, keys: ["locked", "lockAngle", "showMeasurement"]).mapValues(\.anyValue)
        }
    }

    /// Both guides and annotations changed from a point string to a pair of numbers.
    static func legacyPositionedItem(_ item: PlistValue) -> PlistValue {
        guard var entry = item.dict, let position = entry["position"] else { return item }
        let coordinates = FontDocument.numbers(position)
        guard coordinates.count == 2 else { return item }
        if entry["pos"] == nil {
            entry["pos"] = .array(coordinates.map { .number(number($0)) })
        }
        entry.removeValue(forKey: "position")
        return .dict(entry)
    }

    /// Kerning group and metrics key names in Glyphs 3 and Glyphs 2.
    static let groupAndMetricsKeys: Set<String> = [
        "kernLeft", "kernRight", "leftKerningGroup", "rightKerningGroup",
        "metricLeft", "metricRight", "metricWidth", "leftMetricsKey", "rightMetricsKey", "widthMetricsKey",
    ]

    /// Metrics keys of a glyph or layer (Glyphs 3 or Glyphs 2 names).
    static func metricsKeys(_ d: [String: Any]) -> MetricsKeys {
        MetricsKeys(left: string(d["metricLeft"]) ?? string(d["leftMetricsKey"]),
                    right: string(d["metricRight"]) ?? string(d["rightMetricsKey"]),
                    width: string(d["metricWidth"]) ?? string(d["widthMetricsKey"]))
    }
}
