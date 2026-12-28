import Foundation

// Glyphs data in a GLIF's lib, under the keys glyphsLib uses (builder/glyph.py
// and components.py, Apache-2.0; reimplemented), so fontmake and glyphsLib see
// the same glyph colors, metrics keys, categories and component info.

extension UFOFormat {
    static let glyphsPrefix = "com.schriftgestaltung.Glyphs."

    /// Glyph colors 0–11 as UFO mark colors (the table glyphsLib uses).
    static let markColors = [
        "0.85,0.26,0.06,1", "0.99,0.62,0.11,1", "0.65,0.48,0.2,1", "0.97,1,0,1",
        "0.67,0.95,0.38,1", "0.04,0.57,0.04,1", "0,0.67,0.91,1", "0.18,0.16,0.78,1",
        "0.5,0.09,0.79,1", "0.98,0.36,0.67,1", "0.75,0.75,0.75,1", "0.25,0.25,0.25,1",
    ]

    /// Keys this file writes from the model (and reads back into it).
    static let modeledGlyphLibKeys: Set<String> = Set(["Export", "category", "subCategory", "script",
        "glyph.leftMetricsKey", "glyph.rightMetricsKey", "glyph.widthMetricsKey",
        "layer.leftMetricsKey", "layer.rightMetricsKey", "layer.widthMetricsKey", "ComponentInfo"].map { glyphsPrefix + $0 })
        .union(["public.markColor", "com.schriftgestaltung.smartComponentAxes", hintsKey, glyphsPrefix + "shapeOrder",
                annotationsKey,
                "com.schriftgestaltung.componentsLocked", "com.schriftgestaltung.componentsSmartComponentValues"])

    static let hintsKey = "com.schriftgestaltung.hints"
    static let annotationsKey = "com.schriftgestaltung.annotations"
    static let backgroundImagePrefix = "com.schriftgestaltung.backgroundImage."

    /// Glyphs guides as UFO guidelines, by glyphsLib's rules: only x for a
    /// vertical guide through y 0, only y for a horizontal one through x 0;
    /// "[locked]", a color and an identifier ride in the name.
    static func ufoGuidelines(_ guides: [PlistValue]) -> [[String: Any]] {
        guides.compactMap(\.dict).map { g in
            let pos = FontDocument.numbers(g["pos"] ?? g["position"])
            let x = pos.count == 2 ? pos[0] : 0, y = pos.count == 2 ? pos[1] : 0
            let rawAngle = g["angle"]?.text.flatMap(Double.init) ?? 0
            let angle = rawAngle.truncatingRemainder(dividingBy: 360) + (rawAngle < 0 ? 360 : 0)
            var out: [String: Any] = [:]
            if y == 0 && (angle == 90 || angle == 270) {
                out["x"] = x
            } else if x == 0 && (angle == 0 || angle == 180) {
                out["y"] = y
            } else {
                out["x"] = x; out["y"] = y; out["angle"] = angle
            }
            var name = g["name"]?.text
            if let n = name, let r = n.range(of: #" \[#([^\]]+)\]$"#, options: .regularExpression) {
                out["identifier"] = String(n[r].dropFirst(3).dropLast())
                name = String(n[..<r.lowerBound])
            }
            if let n = name, let r = n.range(of: #" \[([0-1.,eE+-]+)\]$"#, options: .regularExpression) {
                out["color"] = String(n[r].dropFirst(2).dropLast())
                name = String(n[..<r.lowerBound])
            }
            if g["locked"]?.text == "1" { name = (name ?? "") + " [locked]" }
            if let name, !name.isEmpty { out["name"] = name }
            return out
        }
    }

    /// UFO guidelines back as Glyphs 3 guides.
    static func guidesFromUFO(_ items: [[String: Any]]) -> PlistValue {
        .array(items.map { u in
            var out: [String: PlistValue] = [:]
            var name = u["name"] as? String
            if let n = name, n.hasSuffix(" [locked]") {
                name = String(n.dropLast(9))
                out["locked"] = .number("1")
            }
            if let color = u["color"] as? String { name = (name ?? "") + " [\(color)]" }
            if let id = u["identifier"] as? String { name = (name ?? "") + " [#\(id)]" }
            if let name { out["name"] = .string(name) }
            let x = double(u["x"]) ?? 0, y = double(u["y"]) ?? 0
            if x != 0 || y != 0 { out["pos"] = .array([.number(GlyphsFile.number(x)), .number(GlyphsFile.number(y))]) }
            var angle = double(u["angle"]).map { $0.truncatingRemainder(dividingBy: 360) }
            if angle == nil, u["y"] == nil || y == 0, u["angle"] == nil, u["x"] != nil { angle = 90 }
            if let angle, angle != 0 { out["angle"] = .number(GlyphsFile.number(angle)) }
            return .dict(out)
        })
    }

    static func guidelineElements(_ layer: Layer) -> String {
        ufoGuidelines(layer.extra["guides"]?.array ?? []).map { g in
            var attrs: [String] = []
            for key in ["x", "y", "angle"] { if let v = g[key] as? Double { attrs.append("\(key)=\"\(number(v))\"") } }
            for key in ["name", "color", "identifier"] { if let v = g[key] as? String { attrs.append("\(key)=\"\(xml(v))\"") } }
            return "  <guideline \(attrs.joined(separator: " "))/>\n"
        }.joined()
    }

    /// The layer's background image as a GLIF `<image>` element (the file
    /// name as Glyphs stores it, the matrix from pos/scale/angle/slant).
    static func backgroundImageElement(_ layer: Layer) -> String? {
        guard let d = layer.extra["backgroundImage"]?.dict, let path = d["imagePath"]?.text else { return nil }
        let t = backgroundImageMatrix(d)
        var attrs = "fileName=\"\(xml(path))\""
        for (key, value, identity) in [("xScale", t[0], 1.0), ("xyScale", t[1], 0), ("yxScale", t[2], 0),
                                       ("yScale", t[3], 1), ("xOffset", t[4], 0), ("yOffset", t[5], 0)]
        where value != identity {
            attrs += " \(key)=\"\(number(value))\""
        }
        return "<image \(attrs)/>"
    }

    static func backgroundImageMatrix(_ d: [String: PlistValue]) -> [Double] {
        if let t = d["transform"] {
            let values = (t.array?.compactMap { $0.text.flatMap(Double.init) })
                ?? FontDocument.numbers(t)
            if values.count == 6 { return values }
        }
        func pair(_ key: String, _ fallback: Double) -> (Double, Double) {
            let v = FontDocument.numbers(d[key])
            return v.count == 2 ? (v[0], v[1]) : (fallback, fallback)
        }
        let pos = pair("pos", 0), scale = pair("scale", 1), slant = pair("slant", 0)
        return Glyphs3Transform(x: pos.0, y: pos.1, scaleX: scale.0, scaleY: scale.1,
                                angle: d["angle"]?.text.flatMap(Double.init) ?? 0, slantX: slant.0, slantY: slant.1).matrix
    }
    static let nodeUserDataPrefix = glyphsPrefix + "nodeUserData."

    /// Annotations as glyphsLib writes them: angle when not 0, position, text
    /// and type when set, width (100 by default).
    static func annotationsLib(_ layer: Layer) -> [[String: Any]]? {
        let items = (layer.extra["annotations"]?.array ?? []).compactMap(\.dict)
        guard !items.isEmpty else { return nil }
        return items.map { a in
            var out: [String: Any] = [:]
            if let angle = a["angle"].map(plain) as? NSNumber, angle.doubleValue != 0 { out["angle"] = angle }
            out["position"] = (a["pos"] ?? a["position"]).map(plain) ?? [0, 0]
            if let text = a["text"]?.text, !text.isEmpty { out["text"] = text }
            if let type = a["type"], type.text != "0" { out["type"] = plain(type) }
            out["width"] = a["width"].map(plain) ?? 100
            return out
        }
    }

    /// Annotations of a GLIF lib in the Glyphs 3 file's form (defaults left out).
    static func annotationsFromLib(_ items: [[String: Any]]) -> PlistValue {
        .array(items.map { a in
            var out: [String: PlistValue] = [:]
            for key in ["angle", "text", "type"] { if let v = a[key].flatMap(PlistValue.init) { out[key] = v } }
            if let pos = a["position"].flatMap(PlistValue.init), pos.array?.compactMap(\.text) != ["0", "0"] { out["pos"] = pos }
            if let width = a["width"].flatMap(PlistValue.init), width.text != "100" { out["width"] = width }
            return .dict(out)
        })
    }

    /// Layer hints (stems, corner and cap components…) as glyphsLib writes
    /// them: every hint with horizontal, options and stem (defaults false, 0, −2).
    static func hintsLib(_ layer: Layer) -> [[String: Any]]? {
        let hints = (layer.extra["hints"]?.array ?? []).compactMap(\.dict)
        guard !hints.isEmpty else { return nil }
        return hints.map { h in
            var out: [String: Any] = [
                "horizontal": h["horizontal"]?.text == "1",
                "options": h["options"]?.text.flatMap(Int.init) ?? 0,
                "stem": h["stem"]?.text.flatMap(Int.init) ?? -2,
            ]
            for key in ["type", "name"] { if let v = h[key]?.text { out[key] = v } }
            for key in ["origin", "other1", "other2", "target", "place", "scale"] {
                if let v = h[key] { out[key] = plain(v) }
            }
            return out
        }
    }

    /// The hints of a GLIF lib in the Glyphs file's form (defaults left out).
    static func hintsFromLib(_ hints: [[String: Any]]) -> PlistValue {
        .array(hints.map { h in
            var out: [String: PlistValue] = [:]
            if h["horizontal"] as? Bool == true { out["horizontal"] = .number("1") }
            if let o = h["options"] as? Int, o != 0 { out["options"] = .number(String(o)) }
            if let s = h["stem"] as? Int, s != -2 { out["stem"] = .number(String(s)) }
            for key in ["type", "name", "origin", "other1", "other2", "target", "place", "scale"] {
                if let v = h[key].flatMap(PlistValue.init) { out[key] = v }
            }
            return .dict(out)
        })
    }

    static func plain(_ value: PlistValue) -> Any {
        switch value {
        case .number(let n):
            if let i = Int(n) { return i }
            return Double(n) ?? 0
        case .array(let a): return a.map(plain)
        case .dict(let d): return d.mapValues(plain)
        default: return value.anyValue
        }
    }

    /// The lib of a glyph layer: what came from a UFO, then the model's values.
    /// `original`: the layer before smart components were decomposed.
    static func glyphLib(_ glyph: Glyph, _ layer: Layer, original: Layer?) -> [String: Any] {
        var lib = UFOStash.get(layer.extra, UFOStash.glyphLib) as? [String: Any] ?? [:]
        let p = glyphsPrefix
        switch glyph.extra["color"] {
        case .number(let n)?:
            if let i = Int(n), markColors.indices.contains(i) { lib["public.markColor"] = markColors[i] }
        case .array(let values)? where values.count == 4:
            let v = values.compactMap { $0.text.flatMap(Double.init) }
            if v.count == 4, v.allSatisfy({ (0..<256).contains($0) }) {
                lib["public.markColor"] = v.map { $0 == 0 ? "0" : $0 == 255 ? "1" : String(format: "%.3f", $0 / 255) }
                    .joined(separator: ",")
            }
        default: break
        }
        if !glyph.export { lib[p + "Export"] = false }
        for key in ["category", "subCategory", "script"] {
            if let value = glyph.extra[key]?.text, !value.isEmpty { lib[p + key] = value }
        }
        for (scope, keys) in [("glyph.", glyph.metricsKeys), ("layer.", layer.metricsKeys)] {
            if let v = keys.left { lib[p + scope + "leftMetricsKey"] = v }
            if let v = keys.right { lib[p + scope + "rightMetricsKey"] = v }
            if let v = keys.width { lib[p + scope + "widthMetricsKey"] = v }
        }
        let components = (original ?? layer).components
        var info: [[String: Any]] = []
        for (index, c) in components.enumerated() {
            let alignment = c.extra["alignment"]?.text.flatMap(Int.init) ?? 0
            let anchor = c.extra["anchor"]?.text
            guard alignment != 0 || anchor != nil else { continue }
            var item: [String: Any] = ["name": c.ref, "index": index]
            if let anchor { item["anchor"] = anchor }
            if alignment != 0 { item["alignment"] = alignment }
            info.append(item)
        }
        if !info.isEmpty { lib[p + "ComponentInfo"] = info }
        let locked = components.map { $0.extra["locked"]?.text == "1" }
        if locked.contains(true) { lib["com.schriftgestaltung.componentsLocked"] = locked }
        let pieces = components.map { c in (c.extra["piece"]?.dict ?? [:]).mapValues(plain) }
        if pieces.contains(where: { !$0.isEmpty }) { lib["com.schriftgestaltung.componentsSmartComponentValues"] = pieces }
        if let axes = glyph.extra["partsSettings"]?.array, !axes.isEmpty {
            lib["com.schriftgestaltung.smartComponentAxes"] = axes.map(plain)
        }
        if let hints = hintsLib(original ?? layer) { lib[hintsKey] = hints }
        if let annotations = annotationsLib(layer) { lib[annotationsKey] = annotations }
        if let image = layer.extra["backgroundImage"]?.dict, image["imagePath"] != nil {
            let crop = FontDocument.numbers(image["crop"])
            lib[backgroundImagePrefix + "crop"] = crop.count == 4 ? crop.map { $0 == $0.rounded() ? Int($0) as Any : $0 } : [0, 0, 0, 0]
            lib[backgroundImagePrefix + "locked"] = image["locked"]?.text == "1"
            lib[backgroundImagePrefix + "alpha"] = image["alpha"]?.text.flatMap(Int.init) ?? 50
        }
        // Node userData (the name goes on the point itself), keyed "path.node" in Glyphs order.
        for (p, path) in layer.paths.enumerated() {
            for (i, node) in path.nodes.enumerated() {
                guard let data = node.extra?.dict?.filter({ $0.key != "name" && $0.key != "UFO.identifier" }),
                      !data.isEmpty else { continue }
                lib[nodeUserDataPrefix + "\(p).\(i)"] = data.mapValues(plain)
            }
        }
        let shapes = original ?? layer
        if !shapes.paths.isEmpty && !shapes.components.isEmpty {
            lib[p + "shapeOrder"] = shapes.validShapeOrder
                ?? String(repeating: "P", count: shapes.paths.count) + String(repeating: "C", count: shapes.components.count)
        }
        return lib
    }

    /// Reads the modeled keys of a GLIF lib into the glyph and layer; the rest
    /// stays in the layer's UFO stash.
    static func applyGlyphLib(_ lib: [String: Any], to glyph: inout Glyph, layer: inout Layer) {
        let p = glyphsPrefix
        if let color = lib["public.markColor"] as? String {
            if let i = markColors.firstIndex(of: color) {
                glyph.extra["color"] = .number(String(i))
            } else {
                let v = color.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                if v.count == 4 { glyph.extra["color"] = .array(v.map { .number(String(Int(($0 * 255).rounded()))) }) }
            }
        }
        if lib[p + "Export"] as? Bool == false { glyph.export = false }
        for key in ["category", "subCategory", "script"] {
            if let value = lib[p + key] as? String { glyph.extra[key] = .string(value) }
        }
        glyph.metricsKeys.left = lib[p + "glyph.leftMetricsKey"] as? String ?? glyph.metricsKeys.left
        glyph.metricsKeys.right = lib[p + "glyph.rightMetricsKey"] as? String ?? glyph.metricsKeys.right
        glyph.metricsKeys.width = lib[p + "glyph.widthMetricsKey"] as? String ?? glyph.metricsKeys.width
        layer.metricsKeys.left = lib[p + "layer.leftMetricsKey"] as? String
        layer.metricsKeys.right = lib[p + "layer.rightMetricsKey"] as? String
        layer.metricsKeys.width = lib[p + "layer.widthMetricsKey"] as? String
        if let axes = lib["com.schriftgestaltung.smartComponentAxes"] as? [[String: Any]] {
            glyph.extra["partsSettings"] = PlistValue(axes)
        }
        if let hints = lib[hintsKey] as? [[String: Any]] { layer.extra["hints"] = hintsFromLib(hints) }
        if let items = lib[annotationsKey] as? [[String: Any]] { layer.extra["annotations"] = annotationsFromLib(items) }
        if case .dict(var image)? = layer.extra["backgroundImage"] {
            let crop = (lib[backgroundImagePrefix + "crop"] as? [NSNumber])?.map(\.doubleValue) ?? []
            if crop.count == 4, crop.contains(where: { $0 != 0 }) {
                let n = crop.map(GlyphsFile.number)
                image["crop"] = .string("{{\(n[0]), \(n[1])}, {\(n[2]), \(n[3])}}")
            }
            if lib[backgroundImagePrefix + "locked"] as? Bool == true { image["locked"] = .number("1") }
            if let alpha = lib[backgroundImagePrefix + "alpha"] as? Int, alpha != 50 { image["alpha"] = .number(String(alpha)) }
            layer.extra["backgroundImage"] = .dict(image)
        }
        for (key, value) in lib where key.hasPrefix(nodeUserDataPrefix) {
            let parts = key.dropFirst(nodeUserDataPrefix.count).split(separator: ".").compactMap { Int($0) }
            guard parts.count == 2, layer.paths.indices.contains(parts[0]),
                  layer.paths[parts[0]].nodes.indices.contains(parts[1]),
                  let data = (value as? [String: Any]).flatMap(PlistValue.init)?.dict else { continue }
            var merged = layer.paths[parts[0]].nodes[parts[1]].extra?.dict ?? [:]
            merged.merge(data) { _, new in new }
            layer.paths[parts[0]].nodes[parts[1]].extra = .dict(merged)
        }
        if let order = lib[p + "shapeOrder"] as? String, order.contains("CP") { layer.shapeOrder = order }
        // Component info stays in the stash when the components were decomposed.
        let kept = layer.components.isEmpty
        let hasImage = layer.extra["backgroundImage"] != nil
        let rest = lib.filter { !modeledGlyphLibKeys.contains($0.key) && !$0.key.hasPrefix(nodeUserDataPrefix)
            && !(hasImage && $0.key.hasPrefix(backgroundImagePrefix))
            || (kept && ($0.key == p + "ComponentInfo" || $0.key.hasPrefix("com.schriftgestaltung.components"))) }
        UFOStash.set(&layer.extra, UFOStash.glyphLib, rest)
        if !kept {
            for (index, item) in (lib[p + "ComponentInfo"] as? [[String: Any]] ?? []).enumerated() {
                let i = item["index"] as? Int ?? index
                guard layer.components.indices.contains(i) else { continue }
                if let a = item["alignment"] as? Int { layer.components[i].extra["alignment"] = .number(String(a)) }
                if let a = item["anchor"] as? String { layer.components[i].extra["anchor"] = .string(a) }
            }
        }
    }
}
