import Foundation

/// Editing a layer's background (Handbook, Background: Edit Background ⌘B,
/// Selection to Background ⌘J, Add Selection ⌥⌘J, Swap ⌃⌘J, Clear).
extension Layer {
    /// The background as a layer with this layer's id and width, so it can be
    /// edited with the same tools as the foreground.
    public var backgroundLayer: Layer {
        var layer = Layer(layerId: layerId, width: width)
        layer.associatedMasterId = associatedMasterId
        if let background {
            layer.paths = background.paths
            layer.components = background.components
            layer.anchors = background.anchors
            layer.shapeOrder = background.shapeOrder
            // A note read from a UFO background layer goes back to it.
            if let note = UFOStash.get(background.extra, UFOStash.layerNote) { UFOStash.set(&layer.extra, UFOStash.layerNote, note) }
        }
        return layer
    }

    /// Stores the outlines of `layer` (from `backgroundLayer`, edited) as the background.
    public mutating func setBackground(from layer: Layer) {
        var updated = background ?? LayerBackground()
        updated.paths = layer.paths
        updated.components = layer.components
        updated.anchors = layer.anchors
        updated.shapeOrder = layer.validShapeOrder
        UFOStash.set(&updated.extra, UFOStash.layerNote, UFOStash.get(layer.extra, UFOStash.layerNote))
        background = updated
    }

    /// Selection to Background: the background becomes the given paths (all
    /// outlines, components and anchors when `paths` is nil); `add` keeps what
    /// the background already has.
    public mutating func selectionToBackground(paths selected: [Int]? = nil, add: Bool = false) {
        var target = add ? backgroundLayer : Layer(layerId: layerId, width: width)
        if let selected {
            target.paths += selected.filter(paths.indices.contains).map { paths[$0] }
        } else {
            target.paths += paths
            target.components += components
            target.anchors += anchors
        }
        if !add { target.shapeOrder = selected == nil ? validShapeOrder : nil }
        setBackground(from: target)
    }

    /// Swap with Background: foreground and background outlines change places.
    public mutating func swapWithBackground() {
        let front = self
        let back = backgroundLayer
        paths = back.paths
        components = back.components
        anchors = back.anchors
        shapeOrder = back.shapeOrder
        setBackground(from: front)
    }

    /// Clear Background: keeps the background's other keys, empties its outlines.
    public mutating func clearBackground() {
        guard background != nil else { return }
        setBackground(from: Layer(layerId: layerId, width: width))
    }
}
