import Foundation
import TipusCore

/// Opening corners in the editor and erasing them on export (P6).
func runOpenCornerChecks() {
    section("Cantos abertos (P6)")
    func expect(_ name: String, _ ok: Bool) { check(ok, name) }
    func onCurves(_ p: OutlinePath) -> [CGPointLike] { p.nodes.filter(\.type.isOnCurve).map(\.point) }
    func same(_ a: [CGPointLike], _ b: [CGPointLike], _ tolerance: Double = 0.01) -> Bool {
        a.count == b.count && a.allSatisfy { p in b.contains { abs($0.x - p.x) <= tolerance && abs($0.y - p.y) <= tolerance } }
    }

    let square = OutlinePath.rectangle(x0: 0, y0: 0, x1: 100, y1: 100)
    let opened = square.openingCorner(at: 1, overlap: 10)
    expect("canto aberto num quadrado: segmentos passam 10 do canto",
          opened.map { same(onCurves($0), [.init(x: 0, y: 0), .init(x: 110, y: 0), .init(x: 100, y: -10),
                                           .init(x: 100, y: 100), .init(x: 0, y: 100)]) } == true)
    expect("apagar o canto aberto devolve o quadrado",
          opened.map { same(onCurves($0.erasingOpenCorners()), onCurves(square)) } == true)
    expect("path sem canto aberto fica igual", square.erasingOpenCorners() == square)

    // A leaf: two curves meeting at sharp corners.
    let leaf = OutlinePath(closed: true, nodes: [
        Node(x: 0, y: 0, type: .curve), Node(x: 50, y: -60, type: .offcurve), Node(x: 150, y: -60, type: .offcurve),
        Node(x: 200, y: 0, type: .curve), Node(x: 150, y: 60, type: .offcurve), Node(x: 50, y: 60, type: .offcurve)])
    let openedLeaf = leaf.openingCorner(at: 3, overlap: 15)
    expect("canto aberto entre curvas tem duas curvas prolongadas e uma reta",
           openedLeaf.map { $0.nodes.filter { $0.type == .curve }.count == 2 && $0.nodes.filter { $0.type == .line }.count == 1 } == true)
    expect("apagar entre curvas volta aos nós da folha",
           openedLeaf.map { same(onCurves($0.erasingOpenCorners()), onCurves(leaf), 0.01) } == true)
    let ellipse = OutlinePath.ellipse(x0: 0, y0: 0, x1: 300, y1: 200)
    expect("elipse sem canto aberto fica igual", ellipse.erasingOpenCorners() == ellipse)
    expect("canto de path aberto não abre",
          OutlinePath(closed: false, nodes: square.nodes).openingCorner(at: 1) == nil)

    // A concave corner opened ends inside the outline: not an open corner to erase.
    let ell = OutlinePath(closed: true, nodes: [(0, 0), (200, 0), (200, 100), (100, 100), (100, 200), (0, 200)]
        .map { Node(x: Double($0.0), y: Double($0.1), type: .line) })
    let inner = ell.openingCorner(at: 3, overlap: 10)
    expect("canto côncavo aberto não é apagado", inner.map { $0.erasingOpenCorners() == $0 } == true)

    // The native exporter erases them like glyphsLib.
    var font = SampleFont.make()
    if let gi = font.glyphs.firstIndex(where: { $0.name == "H" }) ?? font.glyphs.indices.first,
       let li = font.glyphs[gi].layers.firstIndex(where: { $0.isMasterLayer }),
       let path = font.glyphs[gi].layers[li].paths.firstIndex(where: { $0.closed && $0.nodes.count >= 4 }) {
        let master = font.glyphs[gi].layers[li].layerId
        let before = font.quadraticContours(for: font.glyphs[gi], masterID: master)
        let p = font.glyphs[gi].layers[li].paths[path]
        if let corner = p.nodes.indices.first(where: { p.openingCorner(at: $0, overlap: 8).map { $0.erasingOpenCorners() != $0 } == true }) {
            font.glyphs[gi].layers[li].paths[path] = p.openingCorner(at: corner, overlap: 8)!
            let after = font.quadraticContours(for: font.glyphs[gi], masterID: master)
            expect("export nativo apaga o canto aberto", after.map(\.count) == before.map(\.count))
        } else {
            expect("export nativo apaga o canto aberto (sem canto convexo na amostra)", false)
        }
    }
}
