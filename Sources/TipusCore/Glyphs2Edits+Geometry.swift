import Foundation

extension Glyphs2Edits {
    static func glyph(_ a: Glyph, _ b: Glyph) throws -> Fields {
        var d = extras(a.extra, b.extra, keys: ["category", "subCategory", "script", "production", "case", "color",
            "userData", "note", "lastChange", "leftKerningGroup", "rightKerningGroup", "tags", "partsSettings"],
            aliases: ["kernBottom": "bottomKerningGroup", "kernTop": "topKerningGroup", "metricBottom": "bottomMetricsKey",
                      "metricTop": "topMetricsKey", "metricVertWidth": "vertWidthMetricsKey"])
        if a.name != b.name { d["glyphname"] = .value(.string(b.name)) }
        if a.export != b.export { d["export"] = flag(b.export) }
        if a.unicodes != b.unicodes {
            let codes = b.unicodes.map { String(format: "%04X", $0) }
            d["unicode"] = .value(codes.isEmpty ? nil : .string(codes.joined(separator: ",")))
        }
        if a.leftKerningGroup != b.leftKerningGroup { d["leftKerningGroup"] = .value(b.leftKerningGroup.map(PlistValue.string)) }
        if a.rightKerningGroup != b.rightKerningGroup { d["rightKerningGroup"] = .value(b.rightKerningGroup.map(PlistValue.string)) }
        metrics(a.metricsKeys, b.metricsKeys, in: &d)
        try changeRecords("layers", a.layers, b.layers, in: &d, id: \.layerId, create: newLayer, layer)
        return d
    }

    static func metrics(_ a: MetricsKeys, _ b: MetricsKeys, in d: inout Fields) {
        for (key, old, new) in [("leftMetricsKey", a.left, b.left), ("rightMetricsKey", a.right, b.right),
                                ("widthMetricsKey", a.width, b.width)] where old != new {
            d[key] = .value(new.map(PlistValue.string))
        }
    }

    static func layer(_ a: Layer, _ b: Layer) throws -> Fields {
        guard a.layerId == b.layerId, a.associatedMasterId == b.associatedMasterId else {
            throw Failure.unsupported("a ordem ou identidade das camadas")
        }
        var d = extras(a.extra, b.extra, keys: ["userData", "vertWidth", "vertOrigin", "visible", "color", "guideLines"])
        if a.name != b.name { d["name"] = .value(b.name.map(PlistValue.string)) }
        if a.width != b.width { d["width"] = .value(try number(b.width)) }
        metrics(a.metricsKeys, b.metricsKeys, in: &d)
        try changeRecords("paths", a.paths, b.paths, in: &d, create: newPath, path)
        try changeRecords("components", a.components, b.components, in: &d, create: newComponent, component)
        try changeRecords("anchors", a.anchors, b.anchors, in: &d, create: newAnchor, anchor)
        layerData(from: a.extra, to: b.extra, in: &d)
        if a.background != b.background {
            func background(_ back: LayerBackground) -> Layer {
                var layer = Layer(layerId: a.layerId)
                layer.paths = back.paths
                layer.components = back.components
                layer.anchors = back.anchors
                layer.extra = back.extra
                return layer
            }
            if let new = b.background {
                let old = a.background ?? LayerBackground()
                d["background"] = .fields(try layer(background(old), background(new)))
            } else { d["background"] = .value(nil) }
        }
        if a.extra["backgroundImage"] != b.extra["backgroundImage"],
           let path = b.extra["backgroundImage"]?.dict?["imagePath"] {
            // Only the link changes on a move. Preserve the exact crop and
            // matrix in the source, even when the UI stores decomposed values.
            d["backgroundImage"] = .fields(["imagePath": .value(path)])
        }
        return d
    }

    static func newGlyph(_ value: Glyph) throws -> Fields {
        var fields = try glyph(Glyph(name: ""), value)
        fields["glyphname"] = .value(.string(value.name))
        return fields
    }

    private static func newLayer(_ value: Layer) throws -> Fields {
        var blank = Layer(layerId: value.layerId)
        blank.associatedMasterId = value.associatedMasterId
        var fields = try layer(blank, value)
        fields["layerId"] = .value(.string(value.layerId))
        fields["width"] = .value(try number(value.width))
        if let id = value.associatedMasterId { fields["associatedMasterId"] = .value(.string(id)) }
        return fields
    }

    private static func newAnchor(_ value: Anchor) throws -> Fields {
        var d = value.extra.mapValues { OpenStepPatch.value($0) }
        d["name"] = .value(.string(value.name))
        d["position"] = .value(try point([value.x, value.y]))
        return d
    }

    private static func newComponent(_ value: Component) throws -> Fields {
        guard value.transform.count == 6 else { throw Failure.unsupported("a matriz de \(value.ref)") }
        var d = value.extra.mapValues { OpenStepPatch.value($0) }
        d["name"] = .value(.string(value.ref))
        d["transform"] = .value(try point(value.transform))
        return d
    }

    private static func newPath(_ value: OutlinePath) throws -> Fields {
        var d = value.extra.mapValues { OpenStepPatch.value($0) }
        d["closed"] = flag(value.closed)
        d["nodes"] = .value(.array(try value.nodes.map(nodeText)))
        return d
    }

    private static func anchor(_ a: Anchor, _ b: Anchor) throws -> Fields {
        var d = extras(a.extra, b.extra, keys: ["userData"])
        if a.name != b.name { d["name"] = .value(.string(b.name)) }
        if a.x != b.x || a.y != b.y { d["position"] = .value(try point([b.x, b.y])) }
        return d
    }

    private static func component(_ a: Component, _ b: Component) throws -> Fields {
        var d = extras(a.extra, b.extra, keys: ["alignment", "anchor", "locked", "piece", "userData"])
        if a.ref != b.ref { d["name"] = .value(.string(b.ref)) }
        if a.transform != b.transform {
            guard b.transform.count == 6 else { throw Failure.unsupported("a matriz do componente \(b.ref)") }
            d["transform"] = .value(try point(b.transform))
        }
        return d
    }

    private static func path(_ a: OutlinePath, _ b: OutlinePath) throws -> Fields {
        var d = extras(a.extra, b.extra, keys: ["locked", "userData"])
        if a.closed != b.closed { d["closed"] = flag(b.closed) }
        guard a.nodes != b.nodes else { return d }
        if a.nodes.count != b.nodes.count {
            d["nodes"] = .edit { value in
                // Only rewrite the node list when it maps one-to-one to the
                // parsed nodes. Never discard a node skipped by the reader.
                guard let raw = value?.array, raw.count == a.nodes.count,
                      raw.allSatisfy({ $0.string != nil }) else { throw Failure.unsupported("os nós do contorno") }
                var existing: [Node: [PlistValue]] = [:]
                for (node, item) in zip(a.nodes, raw).reversed() { existing[node, default: []].append(item) }
                return .array(try b.nodes.map { node in
                    if let kept = existing[node]?.popLast() { return kept }
                    return try nodeText(node)
                })
            }
            return d
        }
        var nodes: [Int: OpenStepPatch] = [:]
        for i in b.nodes.indices where a.nodes[i] != b.nodes[i] {
            let old = a.nodes[i], new = b.nodes[i]
            nodes[i] = .edit { value in
                guard let text = value?.string else { throw Failure.unsupported("os nós do contorno") }
                // Keep MOVE, custom flags and embedded data literally on a drag.
                if new.type == old.type && new.smooth == old.smooth && new.extra == old.extra {
                    let parts = text.split(maxSplits: 2, whereSeparator: \.isWhitespace)
                    guard parts.count == 3 else { throw Failure.unsupported("a posição de um nó") }
                    return .string(try coordinates(new) + " " + parts[2])
                }
                return try nodeText(new)
            }
        }
        d["nodes"] = .items(nodes)
        return d
    }

    private static func coordinates(_ node: Node) throws -> String {
        try number(node.x).text! + " " + number(node.y).text!
    }

    private static func nodeText(_ node: Node) throws -> PlistValue {
        var text = try coordinates(node) + " " + node.type.rawValue
        if node.smooth { text += " SMOOTH" }
        if let extra = node.extra { text += " " + OpenStepWriter.inline(extra.anyValue) }
        return .string(text)
    }
}
