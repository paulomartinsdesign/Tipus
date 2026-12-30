import Foundation

public enum GlyphsFileError: Error, LocalizedError {
    case invalidPlist
    case missingRoot

    public var errorDescription: String? {
        switch self {
        case .invalidPlist: return "O arquivo não contém uma lista de propriedades válida."
        case .missingRoot: return "A lista de propriedades não contém os dados de uma fonte."
        }
    }
}

/// Reads and writes Glyphs 3 documents (`.glyphs`), which are plist files.
/// The parser also accepts Glyphs 2 `paths`/`components` keys.
public enum GlyphsFile {

    // MARK: - Parsing

    public static func parse(url: URL) throws -> FontDocument {
        try parse(data: Data(contentsOf: url))
    }

    public static func parse(data: Data) throws -> FontDocument {
        var font = try parseStored(data: data)
        font.recoverGlyphs2Data()
        return font
    }

    static func parseStored(data: Data) throws -> FontDocument {
        let any: Any
        do {
            any = try OpenStepParser.parse(data)
        } catch {
            throw GlyphsFileError.invalidPlist
        }
        guard let root = any as? [String: Any] else { throw GlyphsFileError.missingRoot }
        return try checkedDocument(root)
    }

    /// Reject input that would silently lose nodes or shapes when re-saved.
    static func checkedDocument(_ root: [String: Any]) throws -> FontDocument {
        if let raw = root["unitsPerEm"] {
            guard let em = int(raw), (1...65535).contains(em) else {
                throw OutputError("Unidades por em fora do intervalo válido.")
            }
        }
        if (int(root[".formatVersion"]) ?? 2) <= FontDocument.newestWritableFormat {
            for case let glyph as [String: Any] in array(root["glyphs"]) {
                let name = string(glyph["glyphname"]) ?? "?"
                func validate(_ layer: [String: Any]) throws {
                    let unsupported = OutputError("Forma ou nó não suportado em \(name). A abertura foi interrompida para evitar perda de dados.")
                    if let back = layer["background"] as? [String: Any] { try validate(back) }
                    for raw in array(layer["shapes"] ?? layer["paths"]) {
                        guard let item = raw as? [String: Any] else { throw unsupported }
                        guard let nodes = item["nodes"] as? [Any] else {
                            if string(item["ref"] ?? item["name"]) != nil { continue }
                            throw unsupported
                        }
                        for node in nodes {
                            if let text = node as? String {
                                guard parseNode(text) != nil else { throw unsupported }
                            } else {
                                let parts = array(node)
                                guard parts.count >= 3, let code = string(parts[2]),
                                      ["l","ls","c","cs","o","os","q","qs"].contains(code),
                                      parseNodeTuple(parts) != nil else { throw unsupported }
                            }
                        }
                    }
                }
                for case let layer as [String: Any] in array(glyph["layers"]) { try validate(layer) }
            }
        }
        return parse(root: root)
    }

    /// The "familyNames" property's default value ("dflt", else English, else the first).
    static func defaultFamilyName(_ root: [String: Any]) -> String? { defaultProperty(root, "familyNames") }

    /// A localizable property's default value ("dflt", else English, else the first).
    static func defaultProperty(_ object: [String: Any], _ key: String) -> String? {
        for case let p as [String: Any] in array(object["properties"]) where string(p["key"]) == key {
            if let value = string(p["value"]) { return value }
            let values = array(p["values"]).compactMap { $0 as? [String: Any] }
            for language in ["dflt", "default", "ENG"] {
                if let v = values.first(where: { string($0["language"]) == language }), let text = string(v["value"]) { return text }
            }
            return values.first.flatMap { string($0["value"]) }
        }
        return nil
    }

    public static func parse(root: [String: Any]) -> FontDocument {
        // Format 4 has no familyName key: it is the default of the familyNames property.
        let familyName = string(root["familyName"]) ?? defaultFamilyName(root) ?? "Untitled"
        let unitsPerEm = int(root["unitsPerEm"]) ?? 1000
        let versionMajor = int(root["versionMajor"]) ?? 1
        let versionMinor = int(root["versionMinor"]) ?? 0
        let formatVersion = int(root[".formatVersion"]) ?? 2

        // Glyphs 3 defines metric types once per font; masters hold values by index.
        let metricTypes = array(root["metrics"]).map { item -> (type: String, filtered: Bool) in
            let d = item as? [String: Any] ?? [:]
            return (string(d["type"]) ?? "", d["filter"] != nil)
        }

        var masters: [FontMaster] = []
        for item in array(root["fontMaster"]) {
            guard let d = item as? [String: Any] else { continue }
            let id = string(d["id"]) ?? UUID().uuidString
            var master = FontMaster(
                id: id,
                name: string(d["name"]) ?? glyphs2MasterName(d),
                ascender: double(d["ascender"]) ?? 800,
                capHeight: double(d["capHeight"]) ?? 700,
                descender: double(d["descender"]) ?? -200,
                xHeight: double(d["xHeight"]) ?? 500
            )
            let values = array(d["metricValues"])
            func metric(_ type: String) -> Double? {
                // Prefer the unfiltered definition (e.g. x-height without a category filter).
                let indices = metricTypes.indices.filter { metricTypes[$0].type == type }
                guard let i = indices.first(where: { !metricTypes[$0].filtered }) ?? indices.first,
                      i < values.count else { return nil }
                return double((values[i] as? [String: Any])?["pos"]) ?? 0
            }
            if let v = metric(Glyphs3Metrics.ascender) { master.ascender = v }
            if let v = metric(Glyphs3Metrics.capHeight) { master.capHeight = v }
            if let v = metric(Glyphs3Metrics.descender) { master.descender = v }
            if let v = metric(Glyphs3Metrics.xHeight) { master.xHeight = v }
            master.axesValues = formatVersion >= 3
                ? array(d["axesValues"]).compactMap { double($0) }
                : glyphs2Location(d, keys: masterAxisKeys)
            // metricValues stays in `extra`: the writer updates the modeled values in place.
            master.extra = PlistValue.extras(d, except: ["id", "name", "ascender", "capHeight", "descender",
                                                         "xHeight", "axesValues"])
            if formatVersion < 3, let name = FontDocument.parameter(master.extra, "Master Name")?.text, !name.isEmpty {
                master.name = name
            }
            if formatVersion < 3 { retireLegacyParameter("Master Name", in: &master.extra) }
            masters.append(master)
        }
        if masters.isEmpty {
            masters = [FontMaster(id: "master-1", name: "Regular")]
        }
        let primaryID = masters[0].id

        var glyphs: [Glyph] = []
        for item in array(root["glyphs"]) {
            guard let g = item as? [String: Any] else { continue }
            let name = string(g["glyphname"]) ?? string(g["name"]) ?? "unnamed"
            let unicode = parseUnicode(g["unicode"], decimal: formatVersion >= 3)
            let export = bool(g["export"]) ?? true
            var layers: [Layer] = []
            for l in array(g["layers"]) {
                guard let ld = l as? [String: Any] else { continue }
                layers.append(parseLayer(ld, formatVersion: formatVersion))
            }
            if layers.isEmpty {
                layers = [Layer(layerId: primaryID)]
            }
            // Master layers with an unknown id go to the first master. Non-master
            // layers keep their own id and point to their master instead.
            for i in layers.indices where layers[i].isMasterLayer {
                if !masters.contains(where: { $0.id == layers[i].layerId }) {
                    layers[i].layerId = primaryID
                }
            }
            var glyph = Glyph(name: name, unicode: unicode, export: export, layers: layers)
            glyph.leftKerningGroup = string(g["kernLeft"]) ?? string(g["leftKerningGroup"])
            glyph.rightKerningGroup = string(g["kernRight"]) ?? string(g["rightKerningGroup"])
            glyph.metricsKeys = metricsKeys(g)
            glyph.extra = PlistValue.extras(g, except: Set(["glyphname", "export", "layers", "unicode"])
                                            .union(Self.groupAndMetricsKeys))
            if formatVersion < 3 {
                for (old, new) in [("bottomKerningGroup", "kernBottom"), ("topKerningGroup", "kernTop"),
                                   ("bottomMetricsKey", "metricBottom"), ("topMetricsKey", "metricTop"),
                                   ("vertWidthMetricsKey", "metricVertWidth")] {
                    let oldValue = glyph.extra.removeValue(forKey: old)
                    if glyph.extra[new] == nil { glyph.extra[new] = oldValue }
                }
            }
            // Several code points: the model keeps the first, `unicodes` all of them.
            if formatVersion >= 3, array(g["unicode"]).count > 1, let raw = g["unicode"].flatMap(PlistValue.init) {
                glyph.extra["unicode"] = raw
            } else if formatVersion < 3, let text = string(g["unicode"]), text.contains(",") {
                glyph.unicodes = text.split(separator: ",").compactMap {
                    UInt32($0.trimmingCharacters(in: .whitespaces), radix: 16)
                }
            }
            glyphs.append(glyph)
        }

        var instances: [Instance] = []
        for item in array(root["instances"]) {
            guard let d = item as? [String: Any] else { continue }
            var instance = Instance(
                // Format 4 instances have no name key: the styleNames property gives it.
                name: string(d["name"]) ?? defaultProperty(d, "styleNames") ?? "Instance",
                active: bool(d["active"]) ?? bool(d["exports"]) ?? true,
                axesValues: formatVersion >= 3
                    ? array(d["axesValues"]).compactMap { double($0) }
                    : glyphs2Location(d, keys: instanceAxisKeys)
            )
            instance.extra = PlistValue.extras(d, except: ["name", "active", "exports", "axesValues"])
            if formatVersion < 3, let factors = instance.extra["instanceInterpolations"]?.dict {
                instance.extra["instanceInterpolations"] = .dict(factors.mapValues(legacyPair))
            }
            instances.append(instance)
        }

        var features: [Feature] = []
        for item in array(root["features"]) {
            guard let d = item as? [String: Any] else { continue }
            let tag = string(d["tag"]) ?? string(d["name"]) ?? ""
            var feature = Feature(tag: tag, code: string(d["code"]) ?? "")
            feature.automatic = bool(d["automatic"]) ?? false
            feature.disabled = bool(d["disabled"]) ?? false
            feature.extra = PlistValue.extras(d, except: ["tag", "name", "code", "automatic", "disabled"])
            if formatVersion < 3 { feature.readLegacyNames() }
            features.append(feature)
        }

        var classes: [GlyphClass] = []
        for item in array(root["classes"]) {
            guard let d = item as? [String: Any] else { continue }
            var glyphClass = GlyphClass(name: string(d["name"]) ?? "", code: string(d["code"]) ?? "")
            glyphClass.automatic = bool(d["automatic"]) ?? false
            glyphClass.disabled = bool(d["disabled"]) ?? false
            glyphClass.extra = PlistValue.extras(d, except: ["name", "code", "automatic", "disabled"])
            classes.append(glyphClass)
        }

        var prefixes: [FeaturePrefix] = []
        for item in array(root["featurePrefixes"]) {
            guard let d = item as? [String: Any] else { continue }
            var prefix = FeaturePrefix(name: string(d["name"]) ?? "", code: string(d["code"]) ?? "")
            prefix.automatic = bool(d["automatic"]) ?? false
            prefix.disabled = bool(d["disabled"]) ?? false
            prefix.extra = PlistValue.extras(d, except: ["name", "code", "automatic", "disabled"])
            prefixes.append(prefix)
        }

        var font = FontDocument(familyName: familyName, unitsPerEm: unitsPerEm,
                                versionMajor: versionMajor, versionMinor: versionMinor,
                                masters: masters, glyphs: glyphs)
        font.instances = instances
        font.features = features
        font.classes = classes
        font.featurePrefixes = prefixes
        // Glyphs 3 names left-to-right kerning `kerningLTR`; Glyphs 2 uses `kerning`.
        font.kerning = parseKerning(root["kerningLTR"] ?? root["kerning"], primaryMaster: primaryID)
        font.sourceFormatVersion = formatVersion
        font.axes = formatVersion >= 3 ? array(root["axes"]).compactMap { item in
            guard let d = item as? [String: Any] else { return nil }
            var axis = Axis(name: string(d["name"]) ?? "Axis", tag: string(d["tag"]) ?? "XXXX",
                            hidden: bool(d["hidden"]) ?? false)
            axis.extra = PlistValue.extras(d, except: ["name", "tag", "hidden"])
            return axis
        } : glyphs2Axes(root)
        trimLocations(&font)
        if formatVersion < 3 { font.convertGlyphs2SpecialLayers() }
        // `metrics` stays in `extra`, like each master's metricValues.
        font.extra = PlistValue.extras(root, except: [
            // versionMajor/Minor stay in `extra` only to remember whether the file had them.
            ".appVersion", ".formatVersion", "familyName", "unitsPerEm", "axes",
            "fontMaster", "glyphs", "instances", "features", "classes", "featurePrefixes", "kerningLTR", "kerning",
        ])
        if formatVersion < 3 {
            let vertical = font.extra.removeValue(forKey: "vertKerning")
            if font.extra["kerningVertical"] == nil { font.extra["kerningVertical"] = vertical }
            font.convertGlyphs2MasterMetrics()
        } else if formatVersion == 3 {
            font.restoreProjectedComponents()
        }
        return font
    }

    private static func parseLayer(_ d: [String: Any], formatVersion: Int) -> Layer {
        let layerId = string(d["layerId"]) ?? "master-1"
        var layer = Layer(layerId: layerId, width: double(d["width"]) ?? 600)
        layer.associatedMasterId = string(d["associatedMasterId"])
        layer.name = string(d["name"])
        layer.metricsKeys = metricsKeys(d)
        layer.extra = PlistValue.extras(d, except: Set(["layerId", "associatedMasterId", "name", "width",
                                                        "shapes", "paths", "components", "anchors", "background"])
                                            .union(Self.groupAndMetricsKeys))
        if formatVersion < 3, let hints = layer.extra["hints"]?.array {
            layer.extra["hints"] = .array(hints.map(legacyHint))
        }
        if formatVersion < 3, let image = layer.extra["backgroundImage"]?.dict {
            layer.extra["backgroundImage"] = .dict(legacyBackgroundImage(image))
        }
        if formatVersion < 3, let annotations = layer.extra["annotations"]?.array {
            layer.extra["annotations"] = .array(annotations.map(legacyPositionedItem))
        }
        if let bd = d["background"] as? [String: Any] {
            // Parsed as a layer of its own; its unknown keys (guides, hints…) stay with it.
            let back = parseLayer(bd.merging(["layerId": layerId]) { own, _ in own }, formatVersion: formatVersion)
            var background = LayerBackground(paths: back.paths, components: back.components, anchors: back.anchors)
            background.shapeOrder = back.shapeOrder
            background.extra = back.extra
            layer.background = background
        }

        if let rawShapes = d["shapes"] as? [Any] {
            var order = ""
            for case let shape as [String: Any] in rawShapes {
                // Format 4 shape groups and images are neither paths nor components.
                if shape["nodes"] == nil && shape["ref"] == nil && shape["name"] == nil
                    && (shape["groupId"] != nil || shape["imagePath"] != nil) { continue }
                if let ref = string(shape["ref"]) ?? string(shape["name"]), shape["nodes"] == nil {
                    var component = parseComponent(ref: ref, dict: shape)
                    if formatVersion == 3 { component.restoreCollapsedLink() }
                    layer.components.append(component)
                    order.append("C")
                } else {
                    layer.paths.append(parsePath(shape))
                    order.append("P")
                }
            }
            if order.contains("CP") { layer.shapeOrder = order }
        } else {
            for p in array(d["paths"]) {
                if let pd = p as? [String: Any] { layer.paths.append(parsePath(pd)) }
            }
            for c in array(d["components"]) {
                guard let cd = c as? [String: Any] else { continue }
                let ref = string(cd["ref"]) ?? string(cd["name"]) ?? ""
                layer.components.append(parseComponent(ref: ref, dict: cd))
            }
        }

        for a in array(d["anchors"]) {
            guard let ad = a as? [String: Any] else { continue }
            let name = string(ad["name"]) ?? ""
            var anchor: Anchor
            if let pos = string(ad["pos"]) ?? string(ad["position"]) {
                let p = parsePoint(pos)
                anchor = Anchor(name: name, x: p.x, y: p.y)
            } else if let p = tuplePoint(ad["pos"]) {
                anchor = Anchor(name: name, x: p.x, y: p.y)
            } else {
                anchor = Anchor(name: name, x: double(ad["x"]) ?? 0, y: double(ad["y"]) ?? 0)
            }
            anchor.extra = PlistValue.extras(ad, except: ["name", "pos", "position", "x", "y"])
            layer.anchors.append(anchor)
        }
        return layer
    }

    private static func parsePath(_ d: [String: Any]) -> OutlinePath {
        let closed = bool(d["closed"]) ?? false
        var nodes: [Node] = []
        var approximated: [Int] = []
        for n in array(d["nodes"]) {
            if let s = string(n), let node = parseNode(s) {
                nodes.append(node)
            } else if let node = parseNodeTuple(array(n)) {
                let parts = array(n)
                if parts.count >= 3, let code = string(parts[2]), let c = code.first, "uhr".contains(c) {
                    approximated.append(nodes.count)
                }
                nodes.append(node)
            }
        }
        // An approximated (format 4) curve needs off-curves before it; with none, it is a line.
        for i in approximated {
            let previous = nodes[(i - 1 + nodes.count) % nodes.count]
            if previous.type != .offcurve && (closed || i > 0) { nodes[i].type = .line }
        }
        var path = OutlinePath(closed: closed, nodes: nodes)
        path.extra = PlistValue.extras(d, except: ["closed", "nodes"])
        return path
    }

    /// Glyphs 3 node: `(x, y, type)` where type is l/c/q/o, with an `s` suffix when smooth.
    private static func parseNodeTuple(_ parts: [Any]) -> Node? {
        guard parts.count >= 3,
              let x = double(parts[0]),
              let y = double(parts[1]), x.isFinite, y.isFinite,
              let code = string(parts[2]) else { return nil }
        // Format 4 adds quartic (u), Hobby (h) and spiral (r) on-curves and a tangent
        // (t) connection. They have no exact form here: they are read as curves
        // (an "o" before them makes it one) so the node count and shape stay
        // close. Such files are read-only, so this approximation is never saved.
        let types: [Character: NodeType] = ["l": .line, "c": .curve, "q": .qcurve, "o": .offcurve,
                                            "u": .curve, "h": .curve, "r": .curve]
        guard let first = code.first, let type = types[first] else { return nil }
        var node = Node(x: x, y: y, type: type, smooth: code.dropFirst().contains { $0 == "s" || $0 == "t" })
        if parts.count > 3 { node.extra = PlistValue(parts[3]) } // node userData
        return node
    }

    private static func parseNode(_ s: String) -> Node? {
        let dataStart = s.firstIndex(of: "{") ?? s.endIndex
        let parts = s[..<dataStart].split(whereSeparator: \.isWhitespace)
        guard parts.count >= 3,
              let x = Double(parts[0]),
              let y = Double(parts[1]) else { return nil }
        guard var type = NodeType(rawValue: parts[2].uppercased()), x.isFinite, y.isFinite else { return nil }
        var smooth = false
        for token in parts.dropFirst(3) {
            if token.uppercased() == "SMOOTH" { smooth = true }
            else if let t = NodeType(rawValue: token.uppercased()) { type = t }
        }
        var node = Node(x: x, y: y, type: type, smooth: smooth)
        // The outer plist has already unescaped the quoted node string.
        if dataStart < s.endIndex,
           let data = try? OpenStepParser.parse(Data(s[dataStart...].utf8)) as? [String: Any] {
            node.extra = PlistValue(data)
        }
        return node
    }

    private static func parseComponent(ref: String, dict: [String: Any]) -> Component {
        var transform = [1.0, 0, 0, 1, 0, 0]
        if let s = string(dict["transform"]) {
            let values = s.replacingOccurrences(of: "{", with: "")
                .replacingOccurrences(of: "}", with: "")
                .split(separator: ",")
                .compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            if values.count == 6 { transform = values }
        } else if dict["transform"] != nil {
            let values = array(dict["transform"]).compactMap { double($0) }
            if values.count == 6 { transform = values }
        } else {
            // Glyphs 3: pos, scale, angle and slant instead of a matrix.
            let pos = tuplePoint(dict["pos"]) ?? CGPointLike(x: 0, y: 0)
            let scale = tuplePoint(dict["scale"]) ?? CGPointLike(x: 1, y: 1)
            let slant = tuplePoint(dict["slant"]) ?? CGPointLike(x: 0, y: 0)
            transform = Glyphs3Transform(x: pos.x, y: pos.y, scaleX: scale.x, scaleY: scale.y,
                                         angle: double(dict["angle"]) ?? 0,
                                         slantX: slant.x, slantY: slant.y).matrix
        }
        var component = Component(ref: ref, transform: transform)
        component.extra = PlistValue.extras(dict, except: ["ref", "name", "pos", "angle", "scale", "slant", "transform"])
        return component
    }

    /// Glyphs 3 point: `(x,y)`.
    private static func tuplePoint(_ any: Any?) -> CGPointLike? {
        let values = array(any).compactMap { double($0) }
        return values.count >= 2 ? CGPointLike(x: values[0], y: values[1]) : nil
    }

    private static func parsePoint(_ s: String) -> CGPointLike {
        let values = s.replacingOccurrences(of: "{", with: "")
            .replacingOccurrences(of: "}", with: "")
            .split(separator: ",")
            .compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        if values.count >= 2 { return CGPointLike(x: values[0], y: values[1]) }
        return CGPointLike(x: 0, y: 0)
    }

    /// Glyphs 2 writes hex strings (`0041`, or `0041,0061`); Glyphs 3 writes
    /// decimal integers (`65`, or `(65,97)`). Only the first value is kept.
    private static func parseUnicode(_ any: Any?, decimal: Bool) -> UInt32? {
        if let first = array(any).first { return parseUnicode(first, decimal: decimal) }
        if let n = any as? NSNumber { return n.uint32Value }
        guard let s = string(any) else { return nil }
        let cleaned = s.split(separator: ",").first.map(String.init)?
            .trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "0x", with: "") ?? ""
        return decimal ? UInt32(cleaned) : UInt32(cleaned, radix: 16)
    }

    private static func parseKerning(_ any: Any?, primaryMaster: String) -> [String: [String: [String: Double]]] {
        guard let root = any as? [String: Any] else { return [:] }
        var result: [String: [String: [String: Double]]] = [:]
        for (masterKey, masterValue) in root {
            guard let lefts = masterValue as? [String: Any] else { continue }
            var masterKerning: [String: [String: Double]] = [:]
            for (left, rightValue) in lefts {
                guard let rights = rightValue as? [String: Any] else { continue }
                var pairs: [String: Double] = [:]
                for (right, number) in rights {
                    if let v = double(number) { pairs[right] = v }
                }
                if !pairs.isEmpty { masterKerning[left] = pairs }
            }
            if !masterKerning.isEmpty { result[masterKey] = masterKerning }
        }
        if result.isEmpty {
            // Tolerate a two-level kerning dictionary.
            var pairs: [String: [String: Double]] = [:]
            for (left, rightValue) in root {
                guard let rights = rightValue as? [String: Any] else { continue }
                var inner: [String: Double] = [:]
                for (right, number) in rights {
                    if let v = double(number) { inner[right] = v }
                }
                if !inner.isEmpty { pairs[left] = inner }
            }
            if !pairs.isEmpty { result[primaryMaster] = pairs }
        }
        return result
    }

    // MARK: - Plist helpers

    static func array(_ any: Any?) -> [Any] {
        if let a = any as? [Any] { return a }
        if let a = any as? NSArray { return a as? [Any] ?? [] }
        return []
    }

    static func string(_ any: Any?) -> String? {
        if let s = any as? String { return s }
        if let s = any as? NSString { return s as String }
        if let n = any as? PlistNumber { return n.text }
        return nil
    }

    static func double(_ any: Any?) -> Double? {
        if let n = any as? NSNumber { return n.doubleValue }
        if let d = any as? Double { return d }
        if let i = any as? Int { return Double(i) }
        if let s = any as? String { return Double(s) }
        if let n = any as? PlistNumber { return n.doubleValue }
        return nil
    }

    static func int(_ any: Any?) -> Int? {
        if let n = any as? NSNumber { return n.intValue }
        if let i = any as? Int { return i }
        if let s = any as? String { return Int(s) }
        if let n = any as? PlistNumber { return Int(n.text) ?? n.doubleValue.flatMap { Int(exactly: $0.rounded(.towardZero)) } }
        return nil
    }

    static func bool(_ any: Any?) -> Bool? {
        if let n = any as? NSNumber { return n.boolValue }
        if let b = any as? Bool { return b }
        if let s = string(any) {
            if s == "1" || s.lowercased() == "true" { return true }
            if s == "0" || s.lowercased() == "false" { return false }
        }
        return nil
    }
}
