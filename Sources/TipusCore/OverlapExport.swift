import Foundation

extension FontDocument {
    /// A layer's outline as the exporters draw it: corner components applied,
    /// open corners erased, components (smart ones interpolated) decomposed.
    public func flattenedPaths(of layer: Layer, masterID: String, depth: Int = 0) -> [OutlinePath] {
        let layer = decomposingSmartComponents(in: layer)
        var paths = pathsApplyingCorners(of: layer) ?? layer.paths.map { $0.erasingOpenCorners() }
        guard depth < 8 else { return paths }
        for component in layer.components {
            guard let ref = glyph(named: component.ref), let refLayer = ref.layer(for: masterID) else { continue }
            for var path in flattenedPaths(of: refLayer, masterID: masterID, depth: depth + 1) {
                for i in path.nodes.indices {
                    let p = component.apply(x: path.nodes[i].x, y: path.nodes[i].y)
                    path.nodes[i].x = p.x
                    path.nodes[i].y = p.y
                }
                paths.append(path)
            }
        }
        return paths
    }

    /// Remove Overlap at export: each master layer of `masterID` is flattened
    /// and its closed paths merged. False (nothing done) before macOS 14,
    /// which has no path booleans.
    @discardableResult
    public mutating func removeOverlapsForExport(masterID: String) -> Bool {
        guard #available(macOS 14, *) else { return false }
        let source = self
        for g in glyphs.indices {
            if let control = ExportControl.current, (try? control.check()) == nil { return false }
            guard let l = glyphs[g].layers.firstIndex(where: { $0.layerId == masterID }) else { continue }
            let layer = glyphs[g].layers[l]
            // Merging a Color master would destroy the individual fills.
            guard !layer.isPaintLayer, !layer.paths.isEmpty || !layer.components.isEmpty else { continue }
            var flat = layer
            flat.paths = source.flattenedPaths(of: layer, masterID: masterID)
            flat.components = []
            flat.shapeOrder = nil
            // Corner hints point at nodes of the old paths; they are applied already.
            if var hints = flat.extra["hints"]?.array {
                hints.removeAll { ($0.dict?["type"]?.text ?? "").uppercased() == "CORNER" }
                flat.extra["hints"] = hints.isEmpty ? nil : .array(hints)
            }
            flat.removeOverlap()
            // Stem and ghost hints follow their nodes into the merged paths.
            var original = layer
            original.extra["hints"] = flat.extra["hints"]
            flat.remapPostScriptHints(from: original)
            glyphs[g].layers[l] = flat
        }
        return true
    }
}
