import Foundation

/// A matrix that projects both source axes onto one horizontal or vertical
/// line cannot always be expressed by the v3 scale, rotation and slant fields.
/// Store its actual paths for other readers, and a reversible link in userData.
private let projectionKey = "com.myglyphs.projectedComponents.v1"

private extension Layer {
    var orderedShapes: String {
        validShapeOrder ?? String(repeating: "P", count: paths.count) + String(repeating: "C", count: components.count)
    }

    /// A background shares its parent's master but has its own shapes and data.
    mutating func editBackground(_ edit: (inout Layer) throws -> Void) rethrows {
        guard var back = background else { return }
        var layer = Layer(layerId: layerId)
        layer.associatedMasterId = associatedMasterId
        layer.paths = back.paths
        layer.components = back.components
        layer.shapeOrder = back.shapeOrder
        layer.extra = back.extra
        try edit(&layer)
        back.paths = layer.paths
        back.components = layer.components
        back.shapeOrder = layer.shapeOrder
        back.extra = layer.extra
        background = back
    }
}

extension FontDocument {
    /// Only the disk copy is transformed. UFO and DesignSpace retain the matrix directly.
    func preparedForGlyphs3() throws -> FontDocument {
        try checkWritable()
        var copy = self
        for (g, glyph) in glyphs.enumerated() {
            for (l, original) in glyph.layers.enumerated() {
                var layer = original
                func prepare(_ part: inout Layer, background: Bool) throws {
                    let location = (original.name ?? original.layerId) + (background ? ", fundo" : "")
                    if !part.prepareImageForGlyphs3() {
                        throw FontFileError.unsupportedTransform(glyph: glyph.name, layer: location, item: "imagem de fundo")
                    }
                    var needsPaths = false
                    for i in part.components.indices {
                        let item = part.components[i]
                        if let t = Glyphs3Transform(matrix: item.transform), t.scaleX != 0 || t.scaleY != 0 { continue }
                        // An empty base has no paths to project. Preserve its live
                        // reference, so a later edit of the base can still reach it.
                        if item.ref != glyph.name, let base = self.glyph(named: item.ref),
                           let source = Self.sourceLayer(of: base, for: part),
                           (item.transform.prefix(4).allSatisfy({ $0 == 0 }) ||
                            (source.paths.isEmpty && source.components.isEmpty && base.smartAxes.isEmpty)),
                           part.components[i].preserveCollapsedLink() { continue }
                        needsPaths = true
                    }
                    if needsPaths { try projectComponents(in: &part, glyph: glyph.name, location: location) }
                }
                try prepare(&layer, background: false)
                try layer.editBackground { try prepare(&$0, background: true) }
                if layer != original { copy.glyphs[g].layers[l] = layer }
            }
        }
        return copy
    }

    /// Resolve every dependency or fail the conversion. A partial outline would
    /// silently lose missing or recursive components. Match the editor's depth limit.
    private func projectedPaths(_ component: Component, in host: Layer, visiting: Set<String>) -> [OutlinePath]? {
        guard visiting.count <= 8, !visiting.contains(component.ref),
              component.transform.count == 6, component.transform.allSatisfy(\.isFinite),
              let base = glyph(named: component.ref), let source = Self.sourceLayer(of: base, for: host) else { return nil }
        var paths: [OutlinePath]
        if !base.smartAxes.isEmpty {
            guard let smart = smartComponentPaths(component, masterID: host.associatedMasterId ?? host.layerId) else { return nil }
            paths = smart
        } else {
            paths = pathsApplyingCorners(of: source) ?? source.paths
            for child in source.components {
                guard let nested = projectedPaths(child, in: source, visiting: visiting.union([component.ref])) else { return nil }
                paths += nested
            }
            for p in paths.indices {
                for n in paths[p].nodes.indices {
                    let node = paths[p].nodes[n]
                    let point = component.apply(x: node.x, y: node.y)
                    paths[p].nodes[n].x = point.x
                    paths[p].nodes[n].y = point.y
                }
            }
        }
        // Do not round between nested transforms.
        if visiting.count > 1 { return paths.isEmpty ? nil : paths }
        // Source node metadata belongs to the referenced glyph, not to the
        // temporary outline. Compare against the exact precision written on disk.
        for p in paths.indices {
            paths[p].extra = [:]
            guard !paths[p].nodes.isEmpty else { return nil }
            for n in paths[p].nodes.indices {
                let node = paths[p].nodes[n]
                guard node.x.isFinite, node.y.isFinite,
                      let x = Double(GlyphsFile.number(node.x)), let y = Double(GlyphsFile.number(node.y)) else { return nil }
                paths[p].nodes[n] = Node(x: x, y: y, type: node.type, smooth: node.smooth)
            }
        }
        return paths.isEmpty ? nil : paths
    }

    private func projectComponents(in layer: inout Layer, glyph: String, location: String) throws {
        var records: [PlistValue] = []
        var paths: [OutlinePath] = [], components: [Component] = []
        var order = "", p = 0, c = 0
        var newIndices: [Int?] = []
        for kind in layer.orderedShapes {
            newIndices.append(kind == "P" ? paths.count + components.count : nil)
            if kind == "P" {
                paths.append(layer.paths[p])
                p += 1
                order.append(kind)
                continue
            }
            let component = layer.components[c]
            c += 1
            if Glyphs3Transform(matrix: component.transform) != nil {
                components.append(component)
                order.append(kind)
                continue
            }
            guard layer.extra["userData"] == nil || layer.extra["userData"]?.dict != nil,
                  let projected = projectedPaths(component, in: layer, visiting: [glyph]) else {
                throw FontFileError.unsupportedTransform(glyph: glyph, layer: location, item: "componente “\(component.ref)”")
            }
            records.append(.dict([
                "shape": .number(String(paths.count + components.count)), "count": .number(String(projected.count)),
                "ref": .string(component.ref), "matrix": .array(component.transform.map { .string(String($0)) }),
                "extra": .dict(component.extra)
            ]))
            paths += projected
            order += String(repeating: "P", count: projected.count)
        }
        guard layer.remapHintShapes(newIndices) else {
            throw FontFileError.unsupportedTransform(glyph: glyph, layer: location, item: "componente com instruções ambíguas")
        }
        GlyphsFile.storeLegacy(.array(records), as: projectionKey, in: &layer.extra)
        layer.paths = paths
        layer.components = components
        layer.shapeOrder = order.contains("CP") ? order : nil
    }

    /// Only reattach a component if its projected paths still match. External
    /// edits to nodes, shape attributes or the base must remain authoritative.
    mutating func restoreProjectedComponents() {
        for g in glyphs.indices {
            for l in glyphs[g].layers.indices {
                var layer = glyphs[g].layers[l]
                guard layer.extra["userData"] != nil || layer.background?.extra["userData"] != nil else { continue }
                let name = glyphs[g].name
                func restore(_ part: inout Layer) {
                    part.restoreCollapsedImage()
                    guard var data = part.extra["userData"]?.dict else { return }
                    for key in data.keys.sorted() where key == projectionKey || key.hasPrefix(projectionKey + ".") {
                        guard let records = data[key]?.array, !records.isEmpty,
                              let restored = restoring(records, in: part, glyph: name) else { continue }
                        part = restored
                        data.removeValue(forKey: key)
                        part.extra["userData"] = data.isEmpty ? nil : .dict(data)
                        break
                    }
                }
                restore(&layer)
                layer.editBackground { restore(&$0) }
                if layer != glyphs[g].layers[l] { glyphs[g].layers[l] = layer }
            }
        }
    }

    private func restoring(_ records: [PlistValue], in layer: Layer, glyph: String) -> Layer? {
        var result = layer
        var order = Array(layer.orderedShapes)
        var limit = order.count
        var originalIndices = order.indices.map { order[$0] == "P" ? $0 : nil }
        for record in records.reversed() {
            guard let fields = record.dict, let start = fields["shape"]?.text.flatMap(Int.init),
                  let count = fields["count"]?.text.flatMap(Int.init),
                  start >= 0, start < limit, count > 0, count <= limit - start,
                  order[start..<(start + count)].allSatisfy({ $0 == "P" }),
                  let name = fields["ref"]?.string, let matrix = fields["matrix"]?.array, matrix.count == 6,
                  let extra = fields["extra"]?.dict else { return nil }
            let values = matrix.compactMap { $0.text.flatMap(Double.init) }
            guard values.count == 6, Glyphs3Transform(matrix: values) == nil else { return nil }
            var component = Component(ref: name, transform: values)
            component.extra = extra
            let p = order[..<start].filter { $0 == "P" }.count
            guard let expected = projectedPaths(component, in: layer, visiting: [glyph]),
                  expected.count == count, result.paths[p..<(p + count)].elementsEqual(expected) else { return nil }
            result.paths.removeSubrange(p..<(p + count))
            result.components.insert(component, at: start - p)
            order.replaceSubrange(start..<(start + count), with: ["C"])
            originalIndices.replaceSubrange(start..<(start + count), with: [nil])
            limit = start
        }
        var restoredIndices = [Int?](repeating: nil, count: layer.paths.count + layer.components.count)
        for (new, old) in originalIndices.enumerated() {
            if let old { restoredIndices[old] = new }
        }
        guard result.remapHintShapes(restoredIndices) else { return nil }
        let restoredOrder = String(order)
        result.shapeOrder = restoredOrder.contains("CP") ? restoredOrder : nil
        return result
    }
}
