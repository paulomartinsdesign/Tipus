import AppKit
import TipusCore

extension EditorView {
    /// A closed path stores the incoming segment type on its endpoint.
    /// Duplicate that point so the first and last ends can be moved apart.
    func openContour(at hit: NodeRef) -> Bool {
        guard let layer = session.currentLayer, layer.paths.indices.contains(hit.path) else { return false }
        let path = layer.paths[hit.path]
        guard path.closed, path.nodes.indices.contains(hit.node), path.nodes[hit.node].type.isOnCurve else { return false }
        var first = path.nodes[hit.node]
        first.type = .line
        let after = path.nodes.index(after: hit.node)
        let reordered = [first] + Array(path.nodes[after...]) + Array(path.nodes[..<after])
        session.mutateCurrentLayer { layer in
            layer.paths[hit.path].closed = false
            layer.paths[hit.path].nodes = reordered
        }
        session.selection = [NodeRef(path: hit.path, node: 0)]
        session.selectedComponents.removeAll()
        session.selectedAnchors.removeAll()
        session.selectedGuides.removeAll()
        needsDisplay = true
        return true
    }

    /// Finish the existing drag transaction, including the join in its undo.
    func joinDroppedEnd(_ hit: NodeRef) {
        guard var layer = session.currentLayer, layer.paths.indices.contains(hit.path) else { return }
        let source = layer.paths[hit.path]
        guard !source.closed, source.nodes.count >= 2, hit.node == 0 || hit.node == source.nodes.count - 1,
              source.nodes[hit.node].type.isOnCurve else { return }
        let moved = source.nodes[hit.node]
        var target: NodeRef?
        var distance = 5 / Double(scale)
        for (i, path) in layer.paths.enumerated() where !path.closed && path.nodes.count >= 2 {
            for j in [0, path.nodes.count - 1] where path.nodes[j].type.isOnCurve {
                if i == hit.path && (j == hit.node || path.nodes.count < 3) { continue }
                let d = hypot(moved.x - path.nodes[j].x, moved.y - path.nodes[j].y)
                if d <= distance { distance = d; target = NodeRef(path: i, node: j) }
            }
        }
        guard let other = target else { return }
        let end = layer.paths[other.path].nodes[other.node]
        layer.moveNodes([(hit.path, hit.node)], dx: end.x - moved.x, dy: end.y - moved.y)
        var path = layer.paths[hit.path]
        if hit.path == other.path {
            let closing = path.nodes.removeLast()
            path.nodes[0].type = closing.type
            path.closed = true
            layer.paths[hit.path] = path
            session.selection = [NodeRef(path: hit.path, node: 0)]
        } else {
            if hit.node == 0 { path = path.reversed() }
            var tail = layer.paths[other.path]
            if other.node != 0 { tail = tail.reversed() }
            let joint = path.nodes.count - 1
            path.nodes.append(contentsOf: tail.nodes.dropFirst())
            layer.paths[hit.path] = path
            layer.removePaths([other.path])
            session.selection = [NodeRef(path: hit.path - (other.path < hit.path ? 1 : 0), node: joint)]
        }
        penPathIndex = nil
        session.storeCurrentLayer(layer)
        session.notifyChange()
    }

    /// Preview the first compatible mark on the selected base anchor.
    func accentPreview(layer: Layer) -> CGPath? {
        guard session.selectedAnchors.count == 1, let i = session.selectedAnchors.first,
              layer.anchors.indices.contains(i), !session.editingBackground else { return nil }
        let anchor = layer.anchors[i]
        guard !anchor.name.hasPrefix("_") else { return nil }
        let mark = "_" + anchor.name
        let master = session.currentMasterID
        for glyph in session.font.glyphs {
            guard let other = glyph.layer(for: master),
                  let match = other.anchors.first(where: { $0.name == mark }) else { continue }
            let outline = GlyphPathBuilder.path(for: other, font: session.font, masterID: master)
            guard !outline.isEmpty else { continue }
            var translation = CGAffineTransform(translationX: anchor.x - match.x, y: anchor.y - match.y)
            return outline.copy(using: &translation)
        }
        return nil
    }
}
