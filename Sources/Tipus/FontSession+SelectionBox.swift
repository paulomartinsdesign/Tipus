import TipusCore

extension FontSession {
    /// Direct manipulation of a cubic uses its two controls. Its resize
    /// handles must encompass the whole selected arc including both ends.
    /// Selecting two controls individually must still act on those alone.
    func sizingNodes(in layer: Layer) -> Set<NodeRef> {
        guard let end = selectedCurveEnd, selection.count == 2, layer.paths.indices.contains(end.path) else { return selection }
        let path = layer.paths[end.path]
        let nodes = path.nodes
        guard nodes.count >= 4, nodes.indices.contains(end.node), nodes[end.node].type == .curve,
              path.closed || end.node >= 3 else { return selection }
        func previous(_ distance: Int) -> NodeRef {
            NodeRef(path: end.path, node: (end.node + nodes.count - distance) % nodes.count)
        }
        guard selection == [previous(1), previous(2)], nodes[previous(1).node].type == .offcurve,
              nodes[previous(2).node].type == .offcurve, nodes[previous(3).node].type.isOnCurve else { return selection }
        return selection.union([previous(3), end])
    }

    /// Geometry shared by the inspector and the on-canvas handles.
    func selectionBox(in layer: Layer, nodes: Set<NodeRef>) -> SelectionBox? {
        var points: [(Double, Double)] = []
        for ref in nodes where layer.paths.indices.contains(ref.path)
            && layer.paths[ref.path].nodes.indices.contains(ref.node) {
            points.append((layer.paths[ref.path].nodes[ref.node].x, layer.paths[ref.path].nodes[ref.node].y))
        }
        for i in selectedAnchors where layer.anchors.indices.contains(i) {
            points.append((layer.anchors[i].x, layer.anchors[i].y))
        }
        let guides = selectedGuides.isEmpty ? [] : layer.guides
        for i in selectedGuides where guides.indices.contains(i) && !guides[i].locked {
            points.append((guides[i].x, guides[i].y))
        }
        return SelectionBox.around(points: points, boxes: Array(componentBounds(in: layer).values))
    }

    /// Resolve geometry once, including rotated component outlines. Bounds
    /// based on the control polygon would overshoot curved edges.
    func componentBounds(in layer: Layer) -> [Int: SelectionBox] {
        var result: [Int: SelectionBox] = [:]
        for i in selectedComponents where layer.components.indices.contains(i) {
            var single = Layer(layerId: layer.layerId, width: layer.width)
            single.associatedMasterId = layer.associatedMasterId ?? currentMasterID
            single.components = [layer.components[i]]
            if let b = font.outlineBounds(of: single) {
                result[i] = SelectionBox(minX: b.minX, minY: b.minY, maxX: b.maxX, maxY: b.maxY)
            }
        }
        return result
    }
}
