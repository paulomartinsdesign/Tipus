import TipusCore

func runOrthogonalHandleChecks() {
    section("Alças ortogonais com Option–Shift")
    let points = [Node(x: 50, y: 0, type: .line), Node(x: 450, y: 500, type: .line),
                  Node(x: 550, y: 0, type: .line)]
    var layer = Layer(layerId: "M1")
    layer.paths = [OutlinePath(closed: true, nodes: points)]
    _ = layer.addStemHint(horizontal: false, from: (0, 0), to: (0, 2))

    func pointsEqual(_ nodes: ArraySlice<Node>, _ expected: [(Double, Double)]) -> Bool {
        nodes.count == expected.count && zip(nodes, expected).allSatisfy {
            $0.type == .offcurve && ($0.x, $0.y) == $1
        }
    }

    check(layer.convertLineToCurve(path: 0, endingAt: 1, orthogonal: true, gridStep: 1)
          && pointsEqual(layer.paths[0].nodes[1...2], [(50, 333), (183, 500)]),
          "a diagonal ascendente ganha alças vertical e horizontal como no Glyphs 3")
    check(layer.convertLineToCurve(path: 0, endingAt: 4, orthogonal: true, gridStep: 1)
          && pointsEqual(layer.paths[0].nodes[4...5], [(517, 500), (550, 333)]),
          "a diagonal descendente ganha alças horizontal e vertical")
    check(layer.convertLineToCurve(path: 0, endingAt: 0, orthogonal: true, gridStep: 1)
          && pointsEqual(layer.paths[0].nodes[0...1], [(383, 0), (217, 0)]),
          "o fechamento horizontal conserva a reta com duas alças colineares")
    let originalPositions = layer.paths[0].nodes.filter { $0.type.isOnCurve }
    check(zip(originalPositions, points).allSatisfy { ($0.x, $0.y) == ($1.x, $1.y) }
          && originalPositions.count == points.count, "todos os nós originais ficam nas mesmas coordenadas")
    check(layer.postScriptHints.first?.hint.origin.node == 2 && layer.postScriptHints.first?.hint.target?.node == 8,
          "o hint segue os nós originais depois de inserir as alças")

    var tiny = OutlinePath(closed: false, nodes: [Node(x: 0, y: 0, type: .line), Node(x: 0.5, y: 0.75, type: .line)])
    check(tiny.convertLineToCurve(endingAt: 1, orthogonal: true, gridStep: 10)
          && tiny.nodes[1].y > 0 && tiny.nodes[2].x < 0.5, "uma grade grossa não colapsa as alças")
}
