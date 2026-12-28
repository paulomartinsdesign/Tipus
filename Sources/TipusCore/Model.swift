import Foundation

/// A point type in a Glyphs outline.
public enum NodeType: String, Codable, Sendable {
    case line = "LINE"
    case curve = "CURVE"
    case qcurve = "QCURVE"
    case offcurve = "OFFCURVE"

    public var isOnCurve: Bool { self != .offcurve }
}

public struct Node: Codable, Hashable, Sendable {
    /// Glyphs 3 node userData (the optional fourth tuple element), kept for saving.
    public var extra: PlistValue?
    public var x: Double
    public var y: Double
    public var type: NodeType
    public var smooth: Bool

    public init(x: Double, y: Double, type: NodeType, smooth: Bool = false) {
        self.x = x
        self.y = y
        self.type = type
        self.smooth = smooth
    }

    public var point: CGPointLike { CGPointLike(x: x, y: y) }
}

/// A tiny cross-platform point so the core does not depend on CoreGraphics.
public struct CGPointLike: Hashable, Sendable {
    public var x: Double
    public var y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
}

public struct OutlinePath: Codable, Hashable, Sendable {
    /// Keys of this object Tipus does not model, written back on save.
    public var extra: PlistExtras = [:]
    public var closed: Bool
    public var nodes: [Node]

    public init(closed: Bool = false, nodes: [Node] = []) {
        self.closed = closed
        self.nodes = nodes
    }

    public var onCurveNodes: [Node] { nodes.filter { $0.type.isOnCurve } }
}

public struct Component: Codable, Hashable, Sendable {
    /// Keys of this object Tipus does not model, written back on save.
    public var extra: PlistExtras = [:]
    public var ref: String
    /// Glyphs transform string order: a, b, c, d, tx, ty.
    public var transform: [Double]

    public init(ref: String, transform: [Double] = [1, 0, 0, 1, 0, 0]) {
        self.ref = ref
        self.transform = transform
    }

    public func apply(x: Double, y: Double) -> CGPointLike {
        let t = transform.count == 6 ? transform : [1, 0, 0, 1, 0, 0]
        return CGPointLike(x: t[0] * x + t[2] * y + t[4],
                           y: t[1] * x + t[3] * y + t[5])
    }
}

public struct Anchor: Codable, Hashable, Sendable {
    /// Keys of this object Tipus does not model, written back on save.
    public var extra: PlistExtras = [:]
    public var name: String
    public var x: Double
    public var y: Double

    public init(name: String, x: Double, y: Double) {
        self.name = name
        self.x = x
        self.y = y
    }
}

/// Formulas that link sidebearings or width to other glyphs, as typed in Glyphs:
/// "=a", "=|a", "=|", "=H+10" (the leading "=" is optional in files).
public struct MetricsKeys: Codable, Hashable, Sendable {
    public var left: String?
    public var right: String?
    public var width: String?

    public init(left: String? = nil, right: String? = nil, width: String? = nil) {
        self.left = left
        self.right = right
        self.width = width
    }

    public var isEmpty: Bool { left == nil && right == nil && width == nil }
}

public struct Layer: Codable, Hashable, Sendable {
    /// Keys of this object Tipus does not model, written back on save.
    public var extra: PlistExtras = [:]
    public var layerId: String
    /// Set on non-master layers (backup, brace, bracket): the master they belong to.
    public var associatedMasterId: String?
    /// Layer name; master layers usually have none.
    public var name: String?
    /// Metrics keys of this layer only (override the glyph's).
    public var metricsKeys = MetricsKeys()
    public var width: Double
    public var paths: [OutlinePath]
    public var components: [Component]
    public var anchors: [Anchor]
    /// The file's order of paths ("P") and components ("C") when they are
    /// interleaved or components come first; nil means paths, then components.
    public var shapeOrder: String?
    /// The layer's background (the file's `background`), nil when it has none.
    public var background: LayerBackground?

    public var isMasterLayer: Bool { associatedMasterId == nil }

    /// Index in `paths` of the shape at `shapeIndex` in the file's shape list
    /// (nil for a component or an index out of range).
    public func pathIndex(forShape shapeIndex: Int) -> Int? {
        let order = validShapeOrder.map(Array.init)
            ?? Array(repeating: Character("P"), count: paths.count) + Array(repeating: "C", count: components.count)
        guard order.indices.contains(shapeIndex), order[shapeIndex] == "P" else { return nil }
        return order[..<shapeIndex].filter { $0 == "P" }.count
    }

    /// `shapeOrder` when it still matches the paths and components.
    public var validShapeOrder: String? {
        guard let order = shapeOrder, order.filter({ $0 == "P" }).count == paths.count,
              order.filter({ $0 == "C" }).count == components.count, order.count == paths.count + components.count
        else { return nil }
        return order
    }

    public init(layerId: String, width: Double = 600) {
        self.layerId = layerId
        self.width = width
        self.paths = []
        self.components = []
        self.anchors = []
    }
}

/// Outlines kept behind a layer for reference: paths, components and anchors
/// (other keys, such as guides or hints, stay in `extra`).
public struct LayerBackground: Codable, Hashable, Sendable {
    public var extra: PlistExtras = [:]
    public var paths: [OutlinePath] = []
    public var components: [Component] = []
    public var anchors: [Anchor] = []
    public var shapeOrder: String?

    public init(paths: [OutlinePath] = [], components: [Component] = [], anchors: [Anchor] = []) {
        self.paths = paths
        self.components = components
        self.anchors = anchors
    }

    public var isEmpty: Bool { paths.isEmpty && components.isEmpty && anchors.isEmpty }
}

public struct Glyph: Codable, Hashable, Sendable {
    /// Keys of this object Tipus does not model, written back on save.
    public var extra: PlistExtras = [:]
    public var name: String
    public var unicode: UInt32?
    public var export: Bool
    public var layers: [Layer]
    /// Kerning group of the glyph's left side (used when it is the second glyph of a pair).
    public var leftKerningGroup: String?
    /// Kerning group of the glyph's right side (used when it is the first glyph of a pair).
    public var rightKerningGroup: String?
    /// Metrics keys for every layer; a layer's own keys take precedence.
    public var metricsKeys = MetricsKeys()

    public init(name: String, unicode: UInt32? = nil, export: Bool = true, layers: [Layer] = []) {
        self.name = name
        self.unicode = unicode
        self.export = export
        self.layers = layers
    }

    public func layer(for masterID: String) -> Layer? {
        layers.first { $0.layerId == masterID } ?? layers.first
    }

    public mutating func ensureLayer(for masterID: String, width: Double = 600) {
        if !layers.contains(where: { $0.layerId == masterID }) {
            layers.append(Layer(layerId: masterID, width: width))
        }
    }

    public var displayUnicode: String {
        guard let u = unicode else { return "—" }
        return String(format: "U+%04X", u)
    }
}

public struct FontMaster: Codable, Hashable, Sendable {
    /// Keys of this object Tipus does not model, written back on save.
    public var extra: PlistExtras = [:]
    public var id: String
    public var name: String
    public var ascender: Double
    public var capHeight: Double
    public var descender: Double
    public var xHeight: Double
    /// Design location, one value per font axis.
    public var axesValues: [Double] = []

    public init(id: String, name: String, ascender: Double = 800, capHeight: Double = 700,
                descender: Double = -200, xHeight: Double = 500) {
        self.id = id
        self.name = name
        self.ascender = ascender
        self.capHeight = capHeight
        self.descender = descender
        self.xHeight = xHeight
    }
}

public struct Instance: Codable, Hashable, Sendable {
    /// Keys of this object Tipus does not model, written back on save.
    public var extra: PlistExtras = [:]
    public var name: String
    public var active: Bool
    /// Design location, one value per font axis.
    public var axesValues: [Double]

    public init(name: String, active: Bool = true, axesValues: [Double] = []) {
        self.name = name
        self.active = active
        self.axesValues = axesValues
    }
}

/// A design axis of the font (Glyphs 3 `axes`).
public struct Axis: Codable, Hashable, Sendable {
    /// Keys of this object Tipus does not model, written back on save.
    public var extra: PlistExtras = [:]
    public var name: String
    public var tag: String
    public var hidden: Bool

    public init(name: String, tag: String, hidden: Bool = false) {
        self.name = name
        self.tag = tag
        self.hidden = hidden
    }
}

public struct Feature: Codable, Hashable, Sendable {
    /// Keys of this object Tipus does not model, written back on save.
    public var extra: PlistExtras = [:]
    public var tag: String
    public var code: String
    /// Generated from glyph names; regenerating replaces its code.
    public var automatic = false
    /// Kept in the file but not compiled.
    public var disabled = false
    public init(tag: String, code: String) { self.tag = tag; self.code = code }
}

/// Feature code placed before classes and features (languagesystem, lookups…).
public struct FeaturePrefix: Codable, Hashable, Sendable {
    /// Keys of this object Tipus does not model, written back on save.
    public var extra: PlistExtras = [:]
    public var name: String
    public var code: String
    public var automatic = false
    public var disabled = false
    public init(name: String, code: String) { self.name = name; self.code = code }
}

public struct GlyphClass: Codable, Hashable, Sendable {
    /// Keys of this object Tipus does not model, written back on save.
    public var extra: PlistExtras = [:]
    public var name: String
    public var code: String
    public var automatic = false
    public var disabled = false
    public init(name: String, code: String) { self.name = name; self.code = code }
}

public struct FontDocument: Codable, Equatable, Sendable {
    /// Keys of the file's top level Tipus does not model, written back on save.
    public var extra: PlistExtras = [:]
    /// `.formatVersion` of the file this document was read from (2 or 3).
    public var sourceFormatVersion = 3
    public var familyName: String
    public var unitsPerEm: Int
    public var versionMajor: Int
    public var versionMinor: Int
    public var axes: [Axis] = []
    public var featurePrefixes: [FeaturePrefix] = []
    public var masters: [FontMaster]
    public var glyphs: [Glyph]
    public var instances: [Instance]
    public var features: [Feature]
    public var classes: [GlyphClass]
    public var kerning: [String: [String: [String: Double]]]

    public init(familyName: String = "Untitled",
                unitsPerEm: Int = 1000,
                versionMajor: Int = 1,
                versionMinor: Int = 0,
                masters: [FontMaster] = [],
                glyphs: [Glyph] = []) {
        self.familyName = familyName
        self.unitsPerEm = unitsPerEm
        self.versionMajor = versionMajor
        self.versionMinor = versionMinor
        self.masters = masters
        self.glyphs = glyphs
        self.instances = []
        self.features = []
        self.classes = []
        self.kerning = [:]
    }

    public var primaryMaster: FontMaster? { masters.first }

    public func glyph(named name: String) -> Glyph? {
        glyphs.first { $0.name == name }
    }

    public func glyphIndex(named name: String) -> Int? {
        glyphs.firstIndex { $0.name == name }
    }

    public struct Bounds {
        public var minX: Double
        public var minY: Double
        public var maxX: Double
        public var maxY: Double
        public var width: Double { maxX - minX }
        public var height: Double { maxY - minY }
        public var isEmpty: Bool { minX > maxX || minY > maxY }
    }

    /// Bounds of a layer including components, resolving nested references.
    public func bounds(of layer: Layer, depth: Int = 0) -> Bounds? {
        var minX = Double.greatestFiniteMagnitude
        var minY = Double.greatestFiniteMagnitude
        var maxX = -Double.greatestFiniteMagnitude
        var maxY = -Double.greatestFiniteMagnitude
        var found = false
        func include(_ x: Double, _ y: Double) {
            minX = min(minX, x); minY = min(minY, y)
            maxX = max(maxX, x); maxY = max(maxY, y)
            found = true
        }
        for path in layer.paths {
            for node in path.nodes { include(node.x, node.y) }
        }
        if depth < 8 {
            for component in layer.components {
                guard let ref = glyph(named: component.ref),
                      let refLayer = ref.layer(for: layer.layerId),
                      let b = bounds(of: refLayer, depth: depth + 1) else { continue }
                let corners = [component.apply(x: b.minX, y: b.minY),
                               component.apply(x: b.maxX, y: b.minY),
                               component.apply(x: b.minX, y: b.maxY),
                               component.apply(x: b.maxX, y: b.maxY)]
                for c in corners { include(c.x, c.y) }
            }
        }
        guard found else { return nil }
        return Bounds(minX: minX, minY: minY, maxX: maxX, maxY: maxY)
    }
}
