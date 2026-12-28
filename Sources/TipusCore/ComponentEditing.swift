import Foundation

extension Layer {
    /// Moves components by (dx, dy). A moved component stops being placed
    /// automatically (`alignment = -1`), so automatic alignment does not put
    /// it back (Tipus's choice).
    public mutating func moveComponents(_ indices: Set<Int>, dx: Double, dy: Double) {
        guard dx != 0 || dy != 0 else { return }
        for i in indices.sorted() where components.indices.contains(i) {
            var t = components[i].transform.count == 6 ? components[i].transform : [1, 0, 0, 1, 0, 0]
            t[4] += dx
            t[5] += dy
            components[i].transform = t
            components[i].extra["alignment"] = .number("-1")
        }
    }

    /// Removes components, keeping the file's order of the other shapes.
    public mutating func removeComponents(_ indices: Set<Int>) {
        let gone = indices.filter(components.indices.contains)
        guard !gone.isEmpty else { return }
        if let order = validShapeOrder {
            var seen = -1
            shapeOrder = String(order.filter { kind in
                guard kind == "C" else { return true }
                seen += 1
                return !gone.contains(seen)
            })
        }
        components = components.enumerated().filter { !gone.contains($0.offset) }.map(\.element)
    }

    /// The components (by index) whose transformed outline bounds lie
    /// entirely inside `rect` (font units), given each component's bounds.
    public static func components(in rect: (minX: Double, minY: Double, maxX: Double, maxY: Double),
                                  bounds: [(minX: Double, minY: Double, maxX: Double, maxY: Double)?]) -> Set<Int> {
        Set(bounds.enumerated().compactMap { i, b in
            guard let b, b.minX >= rect.minX, b.maxX <= rect.maxX, b.minY >= rect.minY, b.maxY <= rect.maxY else { return nil }
            return i
        })
    }
}

extension Component {
    /// Position, scale, rotation and slant of the component (Glyphs 3 fields);
    /// setting them rebuilds the matrix.
    public var fields: Glyphs3Transform {
        get { Glyphs3Transform(matrix: transform.count == 6 ? transform : [1, 0, 0, 1, 0, 0]) ?? Glyphs3Transform() }
        set { transform = newValue.matrix }
    }

    /// Whether the component is placed automatically on its anchors (the file's
    /// `alignment = -1` turns it off).
    public var automaticAlignment: Bool {
        get { extra["alignment"]?.text != "-1" }
        set { extra["alignment"] = newValue ? nil : .number("-1") }
    }
}

extension FontDocument {
    /// Translates a component until its local origin coincides with a path node.
    public func alignComponent(_ index: Int, toNode node: Int, inPath path: Int, layer: inout Layer) -> Bool {
        guard layer.components.indices.contains(index), layer.paths.indices.contains(path),
              layer.paths[path].nodes.indices.contains(node) else { return false }
        let component = layer.components[index]
        guard component.extra["locked"]?.text != "1", let base = glyph(named: component.ref),
              let source = Self.sourceLayer(of: base, for: layer) else { return false }
        let master = layer.associatedMasterId ?? layer.layerId
        let anchors = smartComponentAnchors(component, masterID: master) ?? source.anchors
        let origin = anchors.first { $0.name == "origin" }
        let position = component.apply(x: origin?.x ?? 0, y: origin?.y ?? 0)
        let target = layer.paths[path].nodes[node]
        layer.moveComponents([index], dx: target.x - position.x, dy: target.y - position.y)
        return true
    }

    /// Whether `glyph` may use `base` as a component: the base exists and does
    /// not (through its own components) use `glyph`.
    public func canUseComponent(_ base: String, in glyph: String) -> Bool {
        guard self.glyph(named: base) != nil, base != glyph else { return false }
        var pending = [base], seen: Set<String> = [base]
        while let name = pending.popLast() {
            for layer in self.glyph(named: name)?.layers ?? [] {
                for c in layer.components {
                    if c.ref == glyph { return false }
                    if seen.insert(c.ref).inserted { pending.append(c.ref) }
                }
            }
        }
        return true
    }
}

extension Layer {
    /// A name for a new anchor: `base`, or with ".1", ".2"… when taken.
    public func freeAnchorName(_ base: String) -> String {
        let names = Set(anchors.map(\.name))
        guard names.contains(base) else { return base }
        var n = 1
        while names.contains("\(base).\(n)") { n += 1 }
        return "\(base).\(n)"
    }

    /// Adds an anchor (its name made unique) and returns its index.
    @discardableResult
    public mutating func addAnchor(name: String, x: Double, y: Double) -> Int {
        anchors.append(Anchor(name: freeAnchorName(name), x: x, y: y))
        return anchors.count - 1
    }

    public mutating func moveAnchors(_ indices: Set<Int>, dx: Double, dy: Double) {
        for i in indices where anchors.indices.contains(i) {
            anchors[i].x += dx
            anchors[i].y += dy
        }
    }

    public mutating func removeAnchors(_ indices: Set<Int>) {
        anchors = anchors.enumerated().filter { !indices.contains($0.offset) }.map(\.element)
    }

    /// Renames anchor `index`; false when the name is empty or another anchor has it.
    @discardableResult
    public mutating func renameAnchor(at index: Int, to name: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard anchors.indices.contains(index), !name.isEmpty,
              !anchors.enumerated().contains(where: { $0.offset != index && $0.element.name == name }) else { return false }
        anchors[index].name = name
        return true
    }
}

/// Shapes copied from a layer in the Edit view (paths, components, anchors),
/// kept on the pasteboard as JSON.
public struct LayerClip: Codable, Equatable, Sendable {
    public var paths: [OutlinePath] = []
    public var components: [Component] = []
    public var anchors: [Anchor] = []

    public init(paths: [OutlinePath] = [], components: [Component] = [], anchors: [Anchor] = []) {
        self.paths = paths
        self.components = components
        self.anchors = anchors
    }

    public var isEmpty: Bool { paths.isEmpty && components.isEmpty && anchors.isEmpty }

    public static let pasteboardType = "org.tipus.editor.layer-clip"
    public static let legacyPasteboardType = "org.glyphsstudio.layer-clip"

    public func data() -> Data? { try? JSONEncoder().encode(self) }
    public static func from(_ data: Data) -> LayerClip? { try? JSONDecoder().decode(LayerClip.self, from: data) }
}

extension Layer {
    /// The selected shapes: whole paths that have a selected node, and the
    /// selected components and anchors. Nothing selected copies the layer.
    public func clip(pathsWithSelection paths: Set<Int>, components selectedComponents: Set<Int>,
                     anchors selectedAnchors: Set<Int>) -> LayerClip {
        if paths.isEmpty && selectedComponents.isEmpty && selectedAnchors.isEmpty {
            return LayerClip(paths: self.paths, components: components, anchors: anchors)
        }
        return LayerClip(paths: paths.sorted().filter(self.paths.indices.contains).map { self.paths[$0] },
                         components: selectedComponents.sorted().filter(components.indices.contains).map { components[$0] },
                         anchors: selectedAnchors.sorted().filter(anchors.indices.contains).map { anchors[$0] })
    }

    /// Adds a clip's shapes (anchor names made unique) and returns the new
    /// path, component and anchor indices.
    @discardableResult
    public mutating func paste(_ clip: LayerClip) -> (paths: Range<Int>, components: Range<Int>, anchors: Range<Int>) {
        let p = paths.count, c = components.count, a = anchors.count
        if let order = validShapeOrder {
            shapeOrder = order + String(repeating: "P", count: clip.paths.count) + String(repeating: "C", count: clip.components.count)
        }
        paths += clip.paths
        components += clip.components
        for anchor in clip.anchors { addAnchor(name: anchor.name, x: anchor.x, y: anchor.y) }
        return (p..<paths.count, c..<components.count, a..<anchors.count)
    }

    /// Removes whole paths (and keeps the file's shape order).
    public mutating func removePaths(_ indices: Set<Int>) {
        let gone = indices.filter(paths.indices.contains)
        guard !gone.isEmpty else { return }
        if let order = validShapeOrder {
            var seen = -1
            shapeOrder = String(order.filter { kind in
                guard kind == "P" else { return true }
                seen += 1
                return !gone.contains(seen)
            })
        }
        paths = paths.enumerated().filter { !gone.contains($0.offset) }.map(\.element)
    }
}

extension FontDocument {
    /// The layer with the given components (all when nil) turned into paths
    /// (nested and smart components resolved), added after the layer's own paths.
    public func decomposingComponents(_ indices: Set<Int>?, in layer: Layer) -> Layer {
        let chosen = (indices ?? Set(layer.components.indices)).filter(layer.components.indices.contains)
        guard !chosen.isEmpty else { return layer }
        var result = layer
        var newPaths: [OutlinePath] = []
        for i in chosen.sorted() {
            var single = Layer(layerId: layer.layerId, width: layer.width)
            single.associatedMasterId = layer.associatedMasterId
            single.components = [layer.components[i]]
            newPaths += decomposedPaths(of: single)
        }
        result.removeComponents(chosen)
        result.paste(LayerClip(paths: newPaths))
        return result
    }

    /// Glyph names that can be added as a component to `glyph`, in font order.
    public func componentCandidates(for glyph: String) -> [String] {
        glyphs.map(\.name).filter { canUseComponent($0, in: glyph) }
    }
}
