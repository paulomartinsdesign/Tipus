import AppKit
import TipusCore

extension MainWindowController {
    func canConvertPaths(toCubic: Bool) -> Bool {
        guard let layer = session.currentLayer, (layer.extra["hints"]?.array ?? []).isEmpty else { return false }
        let source: NodeType = toCubic ? .qcurve : .curve
        return targetPaths.contains { layer.paths[$0].nodes.contains { $0.type == source } }
    }

    @objc func convertToCubic(_ sender: Any?) { convertPaths(toCubic: true) }
    @objc func convertToQuadratic(_ sender: Any?) { convertPaths(toCubic: false) }

    private func convertPaths(toCubic: Bool) {
        guard canConvertPaths(toCubic: toCubic), let layer = session.currentLayer else { return }
        var paths = layer.paths
        for i in targetPaths {
            guard let next = MenuCurveConversion.convert(paths[i], toCubic: toCubic) else {
                return showError("Não foi possível converter este contorno preservando os dados dos nós.")
            }
            paths[i] = next
        }
        guard paths != layer.paths else { return }
        session.selection.removeAll()
        session.mutateCurrentLayer { $0.paths = paths }
    }
}

enum MenuCurveConversion {
    // A node describes its incoming segment. Process the closing segment
    // last, then put the updated first point back at the start of the path.
    static func convert(_ path: OutlinePath, toCubic: Bool) -> OutlinePath? {
        let source: NodeType = toCubic ? .qcurve : .curve
        guard path.nodes.contains(where: { $0.type == source }) else { return path }
        guard let start = path.nodes.firstIndex(where: { $0.type.isOnCurve }), path.closed || start == 0 else { return nil }
        var nodes = Array(path.nodes[start...] + path.nodes[..<start])
        if path.closed { nodes.append(nodes[0]) }
        var result = [nodes[0]]
        var controls = [Node]()
        for var end in nodes.dropFirst() {
            if !end.type.isOnCurve { controls.append(end); continue }
            defer { controls.removeAll(keepingCapacity: true) }
            guard end.type == source else {
                result += controls
                result.append(end)
                continue
            }
            guard let begin = result.last, !controls.isEmpty, controls.allSatisfy({ $0.extra == nil }) else { return nil }
            if toCubic {
                // The midpoint between adjacent TrueType handles is an implied on-curve.
                for (i, q) in controls.enumerated() {
                    guard let a = result.last else { return nil }
                    let last = i + 1 == controls.count
                    var b = last ? end : Node(x: (q.x + controls[i + 1].x) / 2,
                                              y: (q.y + controls[i + 1].y) / 2, type: .curve, smooth: true)
                    b.type = .curve
                    result.append(Node(x: (a.x + 2 * q.x) / 3, y: (a.y + 2 * q.y) / 3, type: .offcurve))
                    result.append(Node(x: (b.x + 2 * q.x) / 3, y: (b.y + 2 * q.y) / 3, type: .offcurve))
                    result.append(b)
                }
            } else {
                guard controls.count == 2,
                      let spline = try? Cu2Qu.curveToQuadratic([begin.point, controls[0].point, controls[1].point, end.point],
                                                               maxError: 0.5), spline.count >= 3 else { return nil }
                result += spline.dropFirst().dropLast().map { Node(x: $0.x, y: $0.y, type: .offcurve) }
                end.type = .qcurve
                result.append(end)
            }
        }
        guard controls.isEmpty else { return nil }
        if path.closed {
            let closing = result.removeLast()
            guard !result.isEmpty else { return nil }
            result[0] = closing
        }
        var converted = path
        converted.nodes = result
        return converted
    }
}
