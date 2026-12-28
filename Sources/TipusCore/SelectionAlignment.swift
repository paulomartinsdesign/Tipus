import Foundation

/// Named coordinates follow the active master; they are never saved as
/// absolute points in a font or copied between masters.
public enum MetricReference: CaseIterable, Sendable {
    case baseline, halfXHeight, xHeight, halfCapHeight, capHeight, ascender, descender, layerCenter

    public func y(in master: FontMaster) -> Double {
        switch self {
        case .baseline: return 0
        case .halfXHeight: return master.xHeight / 2
        case .xHeight: return master.xHeight
        case .halfCapHeight: return master.capHeight / 2
        case .capHeight: return master.capHeight
        case .ascender: return master.ascender
        case .descender: return master.descender
        case .layerCenter: return (master.ascender + master.descender) / 2
        }
    }
}

private extension SelectionBox {
    func coordinate(_ edge: AlignEdge) -> Double {
        switch edge {
        case .left: return minX
        case .right: return maxX
        case .centerX: return minX + width / 2
        case .bottom: return minY
        case .top: return maxY
        case .centerY: return minY + height / 2
        }
    }
}

extension Layer {
    private struct AlignmentItem {
        enum Kind {
            case contour(Int)
            case point(Int, Int, handles: Bool)
            case component(Int)
            case anchor(Int)
        }
        let kind: Kind
        let bounds: SelectionBox

        func translate(_ layer: inout Layer, horizontal: Bool, delta: Double) {
            guard delta.isFinite, delta != 0 else { return }
            let (dx, dy) = horizontal ? (delta, 0.0) : (0.0, delta)
            switch kind {
            case .contour(let p):
                for i in layer.paths[p].nodes.indices {
                    layer.paths[p].nodes[i].x += dx
                    layer.paths[p].nodes[i].y += dy
                }
            case .point(let p, let i, let handles):
                layer.moveNodes([(p, i)], dx: dx, dy: dy, handles: handles)
            case .component(let i):
                if layer.components[i].extra["locked"]?.text != "1" {
                    layer.moveComponents([i], dx: dx, dy: dy)
                }
            case .anchor(let i):
                layer.moveAnchors([i], dx: dx, dy: dy)
            }
        }
    }

    /// Plan all displacements before touching geometry. A complete contour
    /// is one object, measured at Bézier extrema, not at its control handles.
    /// An open polyline selected by itself still supports spacing its points.
    private func alignmentItems(nodes: [(path: Int, node: Int)], components selected: Set<Int>,
                                anchors chosen: Set<Int>, componentBounds: [Int: SelectionBox],
                                distributing: Bool = false) -> [AlignmentItem] {
        var items: [AlignmentItem] = []
        var byPath: [Int: Set<Int>] = [:]
        for ref in nodes where paths.indices.contains(ref.path) && paths[ref.path].nodes.indices.contains(ref.node) {
            byPath[ref.path, default: []].insert(ref.node)
        }
        let single = byPath.count == 1 && chosen.isEmpty && selected.isEmpty
        for p in byPath.keys.sorted() {
            guard let indices = byPath[p] else { continue }
            let path = paths[p], count = path.nodes.count
            if indices.count == count, !(single && !path.closed && distributing),
               let b = CurveBounds.bounds(of: path) {
                items.append(AlignmentItem(kind: .contour(p), bounds:
                    SelectionBox(minX: b.minX, minY: b.minY, maxX: b.maxX, maxY: b.maxY)))
                continue
            }
            for i in indices.sorted() {
                let point = path.nodes[i]
                if !point.type.isOnCurve {
                    // A selected handle adjacent to a selected on-curve point
                    // travels with that point, never as an independent object.
                    if distributing { continue }
                    let adjacent = [i - 1, i + 1].map { path.closed ? ($0 + count) % count : $0 }
                    if adjacent.contains(where: { indices.contains($0) && path.nodes[$0].type.isOnCurve }) { continue }
                }
                items.append(AlignmentItem(kind: .point(p, i, handles: point.type.isOnCurve),
                    bounds: SelectionBox(minX: point.x, minY: point.y, maxX: point.x, maxY: point.y)))
            }
        }
        for i in selected.sorted() where components.indices.contains(i) {
            if let b = componentBounds[i] { items.append(AlignmentItem(kind: .component(i), bounds: b)) }
        }
        for i in chosen.sorted() where anchors.indices.contains(i) {
            let a = anchors[i]
            items.append(AlignmentItem(kind: .anchor(i),
                bounds: SelectionBox(minX: a.x, minY: a.y, maxX: a.x, maxY: a.y)))
        }
        return items
    }

    public mutating func align(_ edge: AlignEdge, nodes: [(path: Int, node: Int)], components: Set<Int>,
                               anchors: Set<Int>, componentBounds: [Int: SelectionBox]) {
        let items = alignmentItems(nodes: nodes, components: components, anchors: anchors, componentBounds: componentBounds)
        guard items.count > 1, let box = SelectionBox.around(points: [], boxes: items.map(\.bounds)) else { return }
        let horizontal = edge == .left || edge == .centerX || edge == .right
        let target = box.coordinate(edge)
        for item in items {
            item.translate(&self, horizontal: horizontal, delta: target - item.bounds.coordinate(edge))
        }
    }

    public mutating func distribute(horizontal: Bool, nodes: [(path: Int, node: Int)], components: Set<Int>,
                                    anchors: Set<Int>, componentBounds: [Int: SelectionBox]) {
        let edge: AlignEdge = horizontal ? .centerX : .centerY
        let items = alignmentItems(nodes: nodes, components: components, anchors: anchors,
                                   componentBounds: componentBounds, distributing: true)
            .sorted { $0.bounds.coordinate(edge) < $1.bounds.coordinate(edge) }
        guard items.count >= 3, let first = items.first?.bounds.coordinate(edge),
              let last = items.last?.bounds.coordinate(edge) else { return }
        let step = (last - first) / Double(items.count - 1)
        for i in 1..<(items.count - 1) {
            let value = items[i].bounds.coordinate(edge)
            items[i].translate(&self, horizontal: horizontal, delta: first + step * Double(i) - value)
        }
    }

    /// Move the selection as a single group. A missing or locked component
    /// must never leave half the group behind. Adjacent handles move once.
    @discardableResult
    public mutating func alignToMetric(_ metric: MetricReference, master: FontMaster, edge: AlignEdge,
                                       nodes: [(path: Int, node: Int)], components selected: Set<Int>,
                                       anchors chosen: Set<Int>, componentBounds: [Int: SelectionBox]) -> Bool {
        guard edge == .bottom || edge == .centerY || edge == .top,
              selected.allSatisfy({ components.indices.contains($0) && componentBounds[$0] != nil
                  && components[$0].extra["locked"]?.text != "1" }),
              chosen.allSatisfy(anchors.indices.contains),
              nodes.allSatisfy({ paths.indices.contains($0.path) && paths[$0.path].nodes.indices.contains($0.node) })
        else { return false }
        let items = alignmentItems(nodes: nodes, components: selected, anchors: chosen, componentBounds: componentBounds)
        guard let box = SelectionBox.around(points: [], boxes: items.map(\.bounds)) else { return false }
        let dy = metric.y(in: master) - box.coordinate(edge)
        guard dy.isFinite else { return false }
        guard dy != 0 else { return true }
        // A metric translation must not rotate an unselected tangent. Include
        // attached handles explicitly, deduplicating shared quadratic controls.
        var moving: [Int: Set<Int>] = [:]
        for (p, i) in nodes {
            moving[p, default: []].insert(i)
            let path = paths[p]
            guard path.nodes[i].type.isOnCurve else { continue }
            let count = path.nodes.count
            for index in [i - 1, i + 1] {
                let j = path.closed ? (index + count) % count : index
                if path.nodes.indices.contains(j) && path.nodes[j].type == .offcurve {
                    moving[p, default: []].insert(j)
                }
            }
        }
        for (p, indices) in moving {
            for i in indices { paths[p].nodes[i].y += dy }
        }
        moveAnchors(chosen, dx: 0, dy: dy)
        moveComponents(selected, dx: 0, dy: dy)
        return true
    }
}
