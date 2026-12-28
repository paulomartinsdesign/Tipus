import Foundation

/// One validated graph for canvas drawing and static COLR v1. A colored
/// component reuses a base glyph's entire paint, including its gradient space.
/// Only path runs (and foreground strokes) require new outline glyphs.
public struct ColorPaintGraph {
    public enum Item {
        case outline(Layer, ColorPaint)
        case component(Component)
    }

    public private(set) var paints: [String: [Item]] = [:]

    /// When editing a color layer, render just that layer at the root. All
    /// referenced glyphs still use their full color definition for the master.
    public init(font: FontDocument, glyph: Glyph, masterID: String, layer: Layer? = nil) throws {
        let builder = Builder(font: font, masterID: masterID, exported: nil)
        try builder.visit(glyph, layer: layer)
        paints = builder.paints
    }

    init(font: FontDocument, masterID: String, exported: [Glyph]) throws {
        guard exported.contains(where: { $0.layers.contains(where: \.isPaintLayer) }) else { return }
        let lookup = Dictionary(uniqueKeysWithValues: exported.map { ($0.name, $0) })
        let builder = Builder(font: font, masterID: masterID, exported: lookup)
        for glyph in exported where glyph.layers.contains(where: \.isPaintLayer) {
            try builder.visit(glyph)
        }
        paints = builder.paints
    }

    private final class Builder {
        let font: FontDocument
        let masterID: String
        let exported: [String: Glyph]?
        var paints: [String: [Item]] = [:]
        private var visiting = Set<String>()
        private var sizes: [String: (depth: Int, count: Int)] = [:]

        init(font: FontDocument, masterID: String, exported: [String: Glyph]?) {
            self.font = font
            self.masterID = masterID
            self.exported = exported
        }

        func visit(_ glyph: Glyph, layer: Layer? = nil) throws {
            if sizes[glyph.name] != nil { return }
            guard visiting.insert(glyph.name).inserted else { throw ColorExportError.cycle(glyph.name) }
            defer { visiting.remove(glyph.name) }
            guard visiting.count <= 32 else { throw ColorExportError.capacity }
            var result: [Item] = []
            for source in layer.map({ [$0] }) ?? glyph.layers
            where source.isPaintLayer && (source.associatedMasterId ?? source.layerId) == masterID {
                try append(source, name: glyph.name, to: &result)
            }
            // Acyclic graphs may still multiply into exponentially many draws.
            // Track the expanded cost without expanding shared references.
            var depth = 1, count = result.count
            for case .component(let ref) in result {
                guard let child = sizes[ref.ref], child.count > 0 else {
                    throw ColorExportError.reference(glyph.name, ref.ref)
                }
                depth = max(depth, child.depth + 1)
                count += child.count
            }
            guard result.count <= 255, depth <= 32, count <= 65535 else { throw ColorExportError.capacity }
            sizes[glyph.name] = (depth, count)
            if !result.isEmpty { paints[glyph.name] = result }
        }

        // Use only the selected master's monochrome outlines. Normal drawing
        // allows partial previews of a broken component, but exporting a stroke
        // of a truncated component would change the source geometry silently.
        private func foregroundPaths(_ component: Component, base: Glyph, remaining: inout Int) throws -> [OutlinePath] {
            guard visiting.insert(base.name).inserted else { throw ColorExportError.cycle(base.name) }
            defer { visiting.remove(base.name) }
            remaining -= 1
            guard visiting.count <= 32, remaining >= 0 else { throw ColorExportError.capacity }
            guard let layer = base.layers.first(where: { $0.layerId == masterID }) else {
                throw ColorExportError.reference(base.name, masterID)
            }
            let source = font.decomposingSmartComponents(in: layer)
            var paths = source.paths
            for sub in source.components {
                guard let next = exported?[sub.ref] ?? font.glyph(named: sub.ref) else {
                    throw ColorExportError.reference(base.name, sub.ref)
                }
                paths += try foregroundPaths(sub, base: next, remaining: &remaining)
            }
            for i in paths.indices {
                for j in paths[i].nodes.indices {
                    let point = component.apply(x: paths[i].nodes[j].x, y: paths[i].nodes[j].y)
                    guard point.x.isFinite, point.y.isFinite else { throw ColorExportError.capacity }
                    paths[i].nodes[j].x = point.x
                    paths[i].nodes[j].y = point.y
                }
            }
            return paths
        }

        private func append(_ layer: Layer, name: String, to result: inout [Item]) throws {
            let order = layer.validShapeOrder ?? String(repeating: "P", count: layer.paths.count)
                + String(repeating: "C", count: layer.components.count)
            var run = Layer(layerId: layer.layerId, width: layer.width)
            run.associatedMasterId = masterID
            run.extra["attr"] = layer.extra["attr"]
            var p = 0, c = 0
            func flush() throws {
                guard !run.paths.isEmpty else { return }
                for group in try run.paintGroups(glyphName: name) {
                    result.append(.outline(group.layer, group.paint))
                }
                run.paths = []
            }
            var foreground = false
            for shape in order {
                if shape == "P" {
                    if foreground { try flush(); foreground = false }
                    run.paths.append(layer.paths[p])
                    p += 1
                    continue
                }
                let component = layer.components[c]
                c += 1
                guard component.transform.count == 6, component.transform.allSatisfy({ $0.isFinite }),
                      let base = exported?[component.ref] ?? font.glyph(named: component.ref) else {
                    throw ColorExportError.reference(name, component.ref)
                }
                if base.layers.contains(where: { $0.isPaintLayer && ($0.associatedMasterId ?? $0.layerId) == masterID }) {
                    guard exported == nil || exported?[base.name] != nil else {
                        throw ColorExportError.reference(name, base.name)
                    }
                    try flush()
                    foreground = false
                    try visit(base)
                    result.append(.component(component))
                } else {
                    // An uncolored component in a Color layer uses the default
                    // foreground stroke applied to the transformed contours.
                    if !foreground { try flush(); foreground = true }
                    var remaining = 65535
                    let outlines = try foregroundPaths(component, base: base, remaining: &remaining)
                    guard !outlines.isEmpty else { throw ColorExportError.reference(name, base.name) }
                    for var path in outlines {
                        path.extra.removeValue(forKey: "attr")
                        run.paths.append(path)
                    }
                }
            }
            try flush()
        }
    }
}
