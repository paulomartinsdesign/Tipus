import Foundation

extension GlyphsFile {

    // MARK: - Serialization (Glyphs 3 format)

    /// Writes the document as a Glyphs 3 file. Keys read from a Glyphs 3 file that
    /// Tipus does not model are written back unchanged. Unrecognized
    /// legacy fields are kept in userData instead of activating them as v3 keys.
    public static func serialize(_ font: FontDocument) -> String {
        OpenStepWriter.string(from: serializedRoot(font)) + "\n"
    }

    /// The file's root dictionary, as `serialize` writes it.
    static func serializedRoot(_ font: FontDocument) -> [String: Any] {
        let writer = Writer(keepExtras: font.sourceFormatVersion >= 3)
        var root: [String: Any] = [:]
        var children: [PlistValue] = []
        // Numeric writer revision, independent of the document format version.
        root[".appVersion"] = "1"
        root[".formatVersion"] = 3
        root["familyName"] = font.familyName
        root["unitsPerEm"] = font.unitsPerEm
        // Absent keys mean version 1.000; files that omit them keep omitting them.
        let hasVersion = font.extra["versionMajor"] != nil || font.extra["versionMinor"] != nil
        if font.versionMajor != 1 || font.versionMinor != 0 || hasVersion || !writer.keepExtras {
            root["versionMajor"] = font.versionMajor
            root["versionMinor"] = font.versionMinor
        }

        // Metric definitions: the file's own list when there is one, so filtered
        // and extra metrics (italic angle, overshoots) survive; masters' values are
        // updated in place for the metrics Tipus models.
        let fileMetrics = font.extra["metrics"]?.array
        let metricTypes = fileMetrics.map { list in
            list.map { (type: $0.dict?["type"]?.string ?? "", filtered: $0.dict?["filter"] != nil) }
        } ?? Glyphs3Metrics.written.map { (type: $0, filtered: false) }
        root["metrics"] = fileMetrics?.map(\.anyValue) ?? Glyphs3Metrics.written.map { ["type": $0] }
        if !font.axes.isEmpty {
            root["axes"] = font.axes.map { axis -> [String: Any] in
                var d: [String: Any] = ["name": axis.name, "tag": axis.tag]
                if axis.hidden { d["hidden"] = 1 }
                return writer.child(d, axis.extra, kind: "axis", name: axis.tag, records: &children)
            }
        }

        root["fontMaster"] = font.masters.map { master -> [String: Any] in
            var values = (master.extra["metricValues"]?.array ?? []).map(\.anyValue)
            while values.count < metricTypes.count { values.append([String: Any]()) }
            for type in Glyphs3Metrics.modeled {
                guard let i = Glyphs3Metrics.index(of: type, in: metricTypes) else { continue }
                var entry = values[i] as? [String: Any] ?? [:]
                let value = Glyphs3Metrics.value(of: master, type: type)
                entry["pos"] = value == 0 ? nil : value
                values[i] = entry
            }
            var d: [String: Any] = ["id": master.id, "name": master.name, "metricValues": values]
            if !master.axesValues.isEmpty { d["axesValues"] = master.axesValues }
            if !writer.keepExtras { d["guides"] = legacyGuides(from: master.extra) }
            return writer.merge(d, master.extra, compatibleKeys: ["stemValues", "iconName", "visible"],
                                converted: Writer.masterKeys)
        }

        root["glyphs"] = font.glyphs.map { glyph -> [String: Any] in
            var d: [String: Any] = [
                "glyphname": glyph.name,
                "layers": glyph.layers.map(writer.layer),
            ]
            if let u = glyph.unicode {
                let all = glyph.unicodes
                d["unicode"] = all.count > 1 ? all.map { Int($0) } as Any : Int(u)
            }
            if !glyph.export { d["export"] = 0 }
            if let group = glyph.leftKerningGroup { d["kernLeft"] = group }
            if let group = glyph.rightKerningGroup { d["kernRight"] = group }
            d.merge(metricsKeysDictionary(glyph.metricsKeys)) { modeled, _ in modeled }
            return writer.merge(d, glyph.extra.filter { $0.key != "unicode" }, compatibleKeys: [
                "category", "subCategory", "script", "color", "lastChange", "note", "production", "locked",
                "sortName", "sortNameKeep", "tags", "kernBottom", "kernTop", "metricBottom", "metricTop", "metricVertWidth",
            ])
        }

        if !font.instances.isEmpty {
            root["instances"] = font.instances.map { inst -> [String: Any] in
                var d: [String: Any] = ["name": inst.name]
                if !inst.active { d["exports"] = 0 }
                if !inst.axesValues.isEmpty { d["axesValues"] = inst.axesValues }
                if !writer.keepExtras {
                    d["weightClass"] = legacyClass("weightClass", in: inst.extra, fromLabel: ExportInfo.weightClass(for:))
                    d["widthClass"] = legacyClass("widthClass", in: inst.extra, fromLabel: ExportInfo.widthClass(for:))
                }
                return writer.merge(d, inst.extra, compatibleKeys: [
                    "instanceInterpolations", "manualInterpolation", "isBold", "isItalic", "linkStyle", "properties", "visible",
                ], converted: Writer.instanceKeys)
            }
        }
        /// Name, code and the automatic/disabled flags (written only when set).
        func code(_ d: [String: Any], automatic: Bool, disabled: Bool) -> [String: Any] {
            var d = d
            if automatic { d["automatic"] = 1 }
            if disabled { d["disabled"] = 1 }
            return d
        }
        if !font.featurePrefixes.isEmpty {
            root["featurePrefixes"] = font.featurePrefixes.map {
                writer.child(code(["name": $0.name, "code": $0.code], automatic: $0.automatic, disabled: $0.disabled), $0.extra,
                             kind: "featurePrefixes", name: $0.name, allowed: ["notes"], records: &children)
            }
        }
        if !font.features.isEmpty {
            root["features"] = font.features.map {
                writer.child(code(["tag": $0.tag, "code": $0.code], automatic: $0.automatic, disabled: $0.disabled), $0.extra,
                             kind: "features", name: $0.tag, allowed: ["notes", "labels"], records: &children)
            }
        }
        if !font.classes.isEmpty {
            root["classes"] = font.classes.map {
                writer.child(code(["name": $0.name, "code": $0.code], automatic: $0.automatic, disabled: $0.disabled), $0.extra,
                             kind: "classes", name: $0.name, allowed: ["notes"], records: &children)
            }
        }
        if !font.kerning.isEmpty {
            root["kerningLTR"] = font.kerning.mapValues { lefts in lefts.mapValues { $0 as [String: Any] } }
        }

        if !writer.keepExtras {
            root["properties"] = legacyProperties(of: font)
            root["settings"] = legacySettings(from: font.extra)
            root["kerningVertical"] = font.extra["kerningVertical"]?.anyValue
            root["kerningRTL"] = font.extra["kerningRTL"]?.anyValue
            root["DisplayStrings"] = font.extra["DisplayStrings"]?.anyValue
            root["note"] = font.extra["note"]?.anyValue
            root["date"] = font.extra["date"]?.anyValue
            // The old Axes parameter has already been converted to root.axes.
            var extras = font.extra
            retireLegacyParameter("Axes", in: &extras)
            if !children.isEmpty {
                storeLegacy(.array(children), as: "com.myglyphs.legacy.children", in: &extras)
            }
            return writer.merge(root, extras, compatibleKeys: ["stems"], converted: Writer.rootKeys)
        }
        return writer.merge(root, font.extra)
    }

    public static func write(_ font: FontDocument, to url: URL) throws {
        let data = Data(try serialize(font.preparedForGlyphs3()).utf8)
        let fm = FileManager.default
        let target = url.resolvingSymlinksInPath()
        let exists = fm.fileExists(atPath: target.path)
        if exists, try target.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile != true {
            throw OutputError("O destino precisa ser um arquivo regular.")
        }
        // Copy first so Finder tags, extended attributes and permissions survive the swap.
        try StagedOutput.run(in: target.deletingLastPathComponent(), names: [target.lastPathComponent],
                             requireNew: !exists) { folder in
            let copy = folder.appendingPathComponent(target.lastPathComponent)
            guard exists else {
                try data.write(to: copy, options: [.withoutOverwriting])
                return
            }
            try fm.copyItem(at: target, to: copy)
            let handle = try FileHandle(forWritingTo: copy)
            defer { try? handle.close() }
            try handle.truncate(atOffset: 0)
            try handle.write(contentsOf: data)
            try handle.synchronize()
        }
    }

    /// Builds file dictionaries, adding each object's unknown keys when allowed.
    private struct Writer {
        var keepExtras: Bool

        /// Keys whose Glyphs 2 and Glyphs 3 forms are the same (or that the app
        /// converts when reading), kept even for Glyphs 2 sources.
        static let sharedKeys: Set<String> = ["attr", "partsSettings", "piece", "partSelection", "customParameters", "userData"]

        static let masterKeys = Set(masterAxisKeys + ["width", "weight", "custom", "guideLines", "guides"])
        static let instanceKeys = Set(instanceAxisKeys + ["widthClass", "weightClass"])
        static let rootKeys = Set(legacySettingKeys + FontProperty.allCases.map(\.glyphs2Key))

        /// Only fields with v3 semantics are live. Archive the other values,
        /// including their original plist types, on the object they came from.
        func merge(_ modeled: [String: Any], _ extra: PlistExtras, compatibleKeys: Set<String> = [],
                   converted: Set<String> = []) -> [String: Any] {
            if keepExtras { return modeled.merging(extras: extra) }
            var fields = extra.filter { Self.sharedKeys.contains($0.key) || compatibleKeys.contains($0.key) }
            let unknown = extra.filter { fields[$0.key] == nil && modeled[$0.key] == nil && !converted.contains($0.key) }
            if !unknown.isEmpty {
                storeLegacy(.dict(unknown), as: "com.myglyphs.legacy.fields", in: &fields)
            }
            return modeled.merging(extras: GlyphsFile.legacyRecord(fields))
        }

        /// Paths, axes and feature records do not have a v3 userData dictionary.
        /// Keep their extensions on their parent with an identifier or path index.
        func child(_ modeled: [String: Any], _ extra: PlistExtras, kind: String, name: String,
                   allowed: Set<String> = [], records: inout [PlistValue]) -> [String: Any] {
            if keepExtras { return modeled.merging(extras: extra) }
            let unknown = extra.filter { !allowed.contains($0.key) && modeled[$0.key] == nil }
            if !unknown.isEmpty {
                records.append(.dict(["kind": .string(kind), "name": .string(name), "fields": .dict(unknown)]))
            }
            return modeled.merging(extras: legacyRecord(extra.filter { allowed.contains($0.key) }))
        }

        func layer(_ layer: Layer) -> [String: Any] {
            var children: [PlistValue] = []
            var paths = layer.paths.enumerated().map { i, path -> Any in
                child(["closed": path.closed ? 1 : 0, "nodes": path.nodes.map(nodeTuple)], path.extra,
                      kind: "path", name: String(i), allowed: ["attr", "locked"], records: &children)
            }.makeIterator()
            var components = layer.components.map {
                merge(componentDictionary($0), $0.extra, compatibleKeys: ["alignment", "anchor", "locked", "keepWeight"]) as Any
            }.makeIterator()
            let order = layer.validShapeOrder
                ?? String(repeating: "P", count: layer.paths.count) + String(repeating: "C", count: layer.components.count)
            let shapes: [Any] = order.compactMap { $0 == "P" ? paths.next() : components.next() }
            var d: [String: Any] = ["layerId": layer.layerId, "width": layer.width]
            if !shapes.isEmpty { d["shapes"] = shapes }
            if let master = layer.associatedMasterId { d["associatedMasterId"] = master }
            d.merge(metricsKeysDictionary(layer.metricsKeys)) { modeled, _ in modeled }
            if let name = layer.name { d["name"] = name }
            if !keepExtras {
                d["guides"] = legacyGuides(from: layer.extra)
            }
            if !layer.anchors.isEmpty {
                d["anchors"] = layer.anchors.map { anchor in
                    merge(["name": anchor.name, "pos": pointTuple(anchor.x, anchor.y)], anchor.extra)
                }
            }
            if let background = layer.background {
                var back = Layer(layerId: "", width: 0)
                back.paths = background.paths
                back.components = background.components
                back.anchors = background.anchors
                back.shapeOrder = background.shapeOrder
                back.extra = background.extra
                var bd = self.layer(back)
                bd["layerId"] = nil
                bd["width"] = nil
                d["background"] = bd
            }
            var extra = layer.extra
            if !children.isEmpty {
                storeLegacy(.array(children), as: "com.myglyphs.legacy.children", in: &extra)
            }
            return merge(d, extra, compatibleKeys: ["annotations", "backgroundImage", "hints", "color", "vertOrigin", "vertWidth", "visible"],
                         converted: ["guideLines", "guides"])
        }
    }

    private static func metricsKeysDictionary(_ keys: MetricsKeys) -> [String: Any] {
        var d: [String: Any] = [:]
        if let key = keys.left { d["metricLeft"] = key }
        if let key = keys.right { d["metricRight"] = key }
        if let key = keys.width { d["metricWidth"] = key }
        return d
    }

    /// `(x,y,type)` with l/c/q/o and an `s` suffix for smooth nodes.
    private static func nodeTuple(_ node: Node) -> OpenStepTuple {
        let codes: [NodeType: String] = [.line: "l", .curve: "c", .qcurve: "q", .offcurve: "o"]
        let code = codes[node.type]! + (node.smooth ? "s" : "")
        var tokens: [Any] = [number(node.x), number(node.y), code]
        if let userData = node.extra { tokens.append(userData.anyValue) }
        return OpenStepTuple(tokens: tokens)
    }

    private static func componentDictionary(_ component: Component) -> [String: Any] {
        var d: [String: Any] = ["ref": component.ref]
        guard let t = Glyphs3Transform(matrix: component.transform) else {
            // Only the in-memory serializer can reach this fallback. Keep the
            // raw values for reimport here, never emit a legacy matrix to disk.
            d["transform"] = component.transform
            return d
        }
        if t.x != 0 || t.y != 0 { d["pos"] = pointTuple(t.x, t.y) }
        if t.angle != 0 { d["angle"] = (t.angle * 1e6).rounded() / 1e6 }
        if t.scaleX != 1 || t.scaleY != 1 { d["scale"] = pointTuple(t.scaleX, t.scaleY) }
        if t.slantX != 0 || t.slantY != 0 { d["slant"] = pointTuple(t.slantX, t.slantY) }
        return d
    }

    private static func pointTuple(_ x: Double, _ y: Double) -> OpenStepTuple {
        OpenStepTuple(tokens: [number(x), number(y)])
    }

    public static func number(_ value: Double) -> String {
        if value == value.rounded(), abs(value) < 1e15 {
            return String(Int64(value))
        }
        // Preserve the shortest round-trippable digits. Some OpenStep readers
        // interpret a scientific-notation token as a string, not a number.
        let text = String(value)
        guard let e = text.firstIndex(of: "e"), let exponent = Int(text[text.index(after: e)...]) else {
            return text
        }
        if exponent >= 0 { return String(format: "%.0f", value) }
        let digits = text[..<e].filter(\.isNumber)
        let sign = value < 0 ? "-" : ""
        return sign + "0." + String(repeating: "0", count: -exponent - 1) + digits
    }
}

/// An inline OpenStep array of bare tokens, written as `(a,b,c)`.
struct OpenStepTuple {
    /// Bare strings, or values written inline.
    var tokens: [Any]
}

/// Minimal OpenStep plist writer, matching the text format Glyphs uses.
enum OpenStepWriter {
    static func string(from value: Any) -> String {
        if let dict = value as? [String: Any] {
            return dictString(dict, indent: 0)
        }
        if value is [Any] { return valueString(value, indent: 0) }
        return scalar(value)
    }

    private static func dictString(_ dict: [String: Any], indent: Int) -> String {
        if dict.isEmpty { return "{}" }
        let pad = String(repeating: "\t", count: indent)
        let innerPad = String(repeating: "\t", count: indent + 1)
        var out = "{\n"
        for key in dict.keys.sorted() {
            guard let v = dict[key] else { continue }
            out += innerPad + quote(key) + " = " + valueString(v, indent: indent + 1) + ";\n"
        }
        out += pad + "}"
        return out
    }

    private static func valueString(_ value: Any, indent: Int) -> String {
        if let tuple = value as? OpenStepTuple {
            return "(" + tuple.tokens.map { $0 as? String ?? inline($0) }.joined(separator: ",") + ")"
        }
        if let dict = value as? [String: Any] {
            return dictString(dict, indent: indent)
        }
        if let array = value as? [Any] {
            if array.isEmpty { return "()" }
            let pad = String(repeating: "\t", count: indent)
            let innerPad = String(repeating: "\t", count: indent + 1)
            var out = "(\n"
            // The Glyphs 3 point reader rejects a comma after the final
            // coordinate even when a generic OpenStep parser accepts it.
            for (index, item) in array.enumerated() {
                if index > 0 { out += ",\n" }
                out += innerPad + valueString(item, indent: indent + 1)
            }
            out += "\n" + pad + ")"
            return out
        }
        return scalar(value)
    }

    /// A value on one line, as Glyphs writes node userData: `{key = value;}`.
    static func inline(_ value: Any) -> String {
        if let dict = value as? [String: Any] {
            return "{" + dict.keys.sorted().map { quote($0) + " = " + inline(dict[$0]!) + ";" }.joined() + "}"
        }
        if let array = value as? [Any] {
            return "(" + array.map(inline).joined(separator: ",") + ")"
        }
        return scalar(value)
    }

    private static func scalar(_ value: Any) -> String {
        if let n = value as? PlistNumber { return n.text }
        if let s = value as? String { return quote(s) }
        if let d = value as? Data { return "<" + d.map { String(format: "%02x", $0) }.joined() + ">" }
        if let n = value as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() {
                return n.boolValue ? "1" : "0"
            }
            let d = n.doubleValue
            if d == d.rounded(), abs(d) < 1e15 { return String(n.int64Value) }
            return GlyphsFile.number(d)
        }
        if let i = value as? Int { return String(i) }
        if let d = value as? Double { return GlyphsFile.number(d) }
        if let b = value as? Bool { return b ? "1" : "0" }
        return quote(String(describing: value))
    }

    /// Bare when made only of ASCII letters, digits, `_` and `.` and not readable
    /// as a number (numbers are written from `PlistNumber`); quoted otherwise.
    private static func quote(_ s: String) -> String {
        let bare = !s.isEmpty && s.unicodeScalars.allSatisfy {
            $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "_" || $0 == ".")
        } && !PlistNumber.looksNumeric(s)
        if bare { return s }
        var out = "\""
        for ch in s.unicodeScalars {
            switch ch {
            case "\\": out += "\\\\"
            case "\"": out += "\\\""
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default: out.unicodeScalars.append(ch)
            }
        }
        out += "\""
        return out
    }
}
