import Foundation

/// A deliberately simple, original demonstration font. It is generated from
/// geometric primitives so the editor has a populated grid to work with.
public enum SampleFont {

    public static func make() -> FontDocument {
        let master = FontMaster(id: "master-1", name: "Regular",
                                ascender: 800, capHeight: 700,
                                descender: -200, xHeight: 500)
        var master400 = master
        master400.axesValues = [400]
        var font = FontDocument(familyName: "New Font", unitsPerEm: 1000,
                                masters: [master400])
        font.axes = [Axis(name: "Weight", tag: "wght")]
        font.instances = [Instance(name: "Regular", axesValues: [400])]

        let uppercase = makeUppercase(masterID: master.id)
        let lowercase = makeLowercase(from: uppercase, masterID: master.id)
        let digits = makeDigits(masterID: master.id)
        font.glyphs = [space(master.id)] + uppercase + lowercase + digits
        return font
    }

    public static func emptyDocument() -> FontDocument {
        var master = FontMaster(id: "master-1", name: "Regular")
        master.axesValues = [400]
        var font = FontDocument(familyName: "Untitled", masters: [master])
        font.axes = [Axis(name: "Weight", tag: "wght")]
        font.glyphs = [space(master.id)]
        return font
    }

    // MARK: - Basic glyphs

    private static func space(_ masterID: String) -> Glyph {
        var layer = Layer(layerId: masterID, width: 250)
        layer.anchors = [
            Anchor(name: "top", x: 125, y: 700),
            Anchor(name: "bottom", x: 125, y: 0),
        ]
        return Glyph(name: "space", unicode: 0x20, layers: [layer])
    }

    private static func glyph(_ name: String, _ unicode: UInt32,
                              masterID: String, width: Double = 600,
                              paths: [OutlinePath]) -> Glyph {
        var layer = Layer(layerId: masterID, width: width)
        layer.paths = paths
        layer.anchors = [
            Anchor(name: "top", x: width / 2, y: 700),
            Anchor(name: "bottom", x: width / 2, y: 0),
        ]
        return Glyph(name: name, unicode: unicode, layers: [layer])
    }

    private static func poly(_ points: [(Double, Double)]) -> OutlinePath {
        OutlinePath(closed: true, nodes: points.map {
            Node(x: $0.0, y: $0.1, type: .line)
        })
    }

    private static func rect(_ x0: Double, _ y0: Double,
                             _ x1: Double, _ y1: Double) -> OutlinePath {
        poly([(x0, y0), (x1, y0), (x1, y1), (x0, y1)])
    }

    // MARK: - Uppercase

    private static func makeUppercase(masterID: String) -> [Glyph] {
        var result: [Glyph] = []
        result.append(letterA(masterID))
        result.append(letterB(masterID))

        // C
        result.append(glyph("C", 0x43, masterID: masterID, paths: [poly([
            (520, 560), (470, 650), (380, 700), (280, 700), (170, 650),
            (90, 540), (60, 400), (60, 300), (90, 160), (170, 50),
            (280, 0), (380, 0), (470, 50), (520, 140),
            (450, 180), (400, 110), (330, 80), (280, 80), (210, 110),
            (160, 190), (140, 300), (140, 400), (160, 510), (210, 590),
            (280, 620), (330, 620), (400, 590), (450, 520),
        ])]))

        // D
        let dOuter = OutlinePath(closed: true, nodes: [
            Node(x: 80, y: 0, type: .line),
            Node(x: 80, y: 700, type: .line),
            Node(x: 280, y: 700, type: .line),
            Node(x: 400, y: 700, type: .offcurve),
            Node(x: 520, y: 560, type: .offcurve),
            Node(x: 520, y: 350, type: .curve, smooth: true),
            Node(x: 520, y: 140, type: .offcurve),
            Node(x: 400, y: 0, type: .offcurve),
            Node(x: 280, y: 0, type: .curve),
        ])
        let dInner = OutlinePath(closed: true, nodes: [
            Node(x: 160, y: 90, type: .line),
            Node(x: 280, y: 90, type: .line),
            Node(x: 350, y: 90, type: .offcurve),
            Node(x: 430, y: 220, type: .offcurve),
            Node(x: 430, y: 350, type: .curve, smooth: true),
            Node(x: 430, y: 480, type: .offcurve),
            Node(x: 350, y: 610, type: .offcurve),
            Node(x: 280, y: 610, type: .curve),
            Node(x: 160, y: 610, type: .line),
        ])
        result.append(glyph("D", 0x44, masterID: masterID, paths: [dOuter, dInner]))

        // E
        result.append(glyph("E", 0x45, masterID: masterID, paths: [poly([
            (80, 0), (80, 700), (520, 700), (520, 600),
            (180, 600), (180, 400), (470, 400), (470, 300),
            (180, 300), (180, 100), (520, 100), (520, 0),
        ])]))

        // F
        result.append(glyph("F", 0x46, masterID: masterID, paths: [poly([
            (80, 0), (80, 700), (520, 700), (520, 600),
            (180, 600), (180, 400), (460, 400), (460, 300),
            (180, 300), (180, 0),
        ])]))

        // G: a C plus a crossbar / right stem.
        let cShape = poly([
            (520, 560), (470, 650), (380, 700), (280, 700), (170, 650),
            (90, 540), (60, 400), (60, 300), (90, 160), (170, 50),
            (280, 0), (380, 0), (470, 50), (520, 140),
            (450, 180), (400, 110), (330, 80), (280, 80), (210, 110),
            (160, 190), (140, 300), (140, 400), (160, 510), (210, 590),
            (280, 620), (330, 620), (400, 590), (450, 520),
        ])
        let gBar = poly([(330, 380), (550, 380), (550, 0),
                         (470, 0), (470, 300), (330, 300)])
        result.append(glyph("G", 0x47, masterID: masterID, paths: [cShape, gBar]))

        // H
        result.append(glyph("H", 0x48, masterID: masterID, paths: [poly([
            (80, 0), (80, 700), (180, 700), (180, 400),
            (420, 400), (420, 700), (520, 700), (520, 0),
            (420, 0), (420, 300), (180, 300), (180, 0),
        ])]))

        // I
        result.append(glyph("I", 0x49, masterID: masterID, paths: [
            rect(80, 600, 520, 700),
            rect(250, 100, 350, 600),
            rect(80, 0, 520, 100),
        ]))

        // J
        result.append(glyph("J", 0x4A, masterID: masterID, paths: [poly([
            (350, 700), (450, 700), (450, 180), (420, 120),
            (360, 60), (280, 20), (200, 20), (120, 60),
            (70, 140), (60, 220), (160, 220), (170, 170),
            (200, 130), (250, 110), (300, 110), (340, 140),
            (350, 190),
        ])]))

        // K
        result.append(glyph("K", 0x4B, masterID: masterID, paths: [
            rect(80, 0, 180, 700),
            poly([(180, 360), (180, 500), (400, 700), (520, 700)]),
            poly([(280, 340), (380, 340), (540, 0), (420, 0)]),
        ]))

        // L
        result.append(glyph("L", 0x4C, masterID: masterID, paths: [poly([
            (80, 0), (80, 700), (180, 700), (180, 100),
            (520, 100), (520, 0),
        ])]))

        // M
        result.append(glyph("M", 0x4D, masterID: masterID, paths: [poly([
            (80, 0), (80, 700), (210, 700), (300, 480),
            (390, 700), (520, 700), (520, 0), (420, 0),
            (420, 480), (300, 240), (180, 480), (180, 0),
        ])]))

        // N
        result.append(glyph("N", 0x4E, masterID: masterID, paths: [poly([
            (80, 0), (80, 700), (200, 700), (420, 200),
            (420, 700), (520, 700), (520, 0), (400, 0),
            (180, 500), (180, 0),
        ])]))

        result.append(letterO(masterID))

        // P
        let pBowlOuter = OutlinePath(closed: true, nodes: [
            Node(x: 180, y: 700, type: .line),
            Node(x: 300, y: 700, type: .line),
            Node(x: 430, y: 700, type: .offcurve),
            Node(x: 480, y: 620, type: .offcurve),
            Node(x: 480, y: 500, type: .curve, smooth: true),
            Node(x: 480, y: 380, type: .offcurve),
            Node(x: 430, y: 300, type: .offcurve),
            Node(x: 300, y: 300, type: .curve),
            Node(x: 180, y: 300, type: .line),
        ])
        let pBowlInner = OutlinePath(closed: true, nodes: [
            Node(x: 180, y: 400, type: .line),
            Node(x: 300, y: 400, type: .line),
            Node(x: 370, y: 400, type: .offcurve),
            Node(x: 400, y: 450, type: .offcurve),
            Node(x: 400, y: 500, type: .curve, smooth: true),
            Node(x: 400, y: 550, type: .offcurve),
            Node(x: 370, y: 600, type: .offcurve),
            Node(x: 300, y: 600, type: .curve),
            Node(x: 180, y: 600, type: .line),
        ])
        result.append(glyph("P", 0x50, masterID: masterID,
                            paths: [rect(80, 0, 180, 700), pBowlOuter, pBowlInner]))

        // Q: O with a tail.
        let qTail = poly([(380, 160), (470, 80), (540, 0),
                          (450, 0), (390, 60), (330, 120)])
        var qPaths = letterO(masterID).layers[0].paths
        qPaths.append(qTail)
        result.append(glyph("Q", 0x51, masterID: masterID, paths: qPaths))

        // R: P with a leg.
        let rLeg = poly([(300, 300), (380, 300), (540, 0), (420, 0), (320, 260)])
        result.append(glyph("R", 0x52, masterID: masterID,
                            paths: [rect(80, 0, 180, 700), pBowlOuter, pBowlInner, rLeg]))

        // S: a blocky, seven-segment-style S.
        result.append(glyph("S", 0x53, masterID: masterID, paths: [
            rect(100, 600, 500, 700),
            rect(100, 400, 200, 600),
            rect(100, 300, 500, 400),
            rect(400, 100, 500, 300),
            rect(100, 0, 500, 100),
        ]))

        // T
        result.append(glyph("T", 0x54, masterID: masterID, paths: [
            rect(80, 600, 520, 700),
            rect(250, 0, 350, 600),
        ]))

        // U
        let uPath = OutlinePath(closed: true, nodes: [
            Node(x: 80, y: 700, type: .line),
            Node(x: 80, y: 250, type: .line),
            Node(x: 80, y: 120, type: .offcurve),
            Node(x: 170, y: 0, type: .offcurve),
            Node(x: 300, y: 0, type: .curve, smooth: true),
            Node(x: 430, y: 0, type: .offcurve),
            Node(x: 520, y: 120, type: .offcurve),
            Node(x: 520, y: 250, type: .curve),
            Node(x: 520, y: 700, type: .line),
            Node(x: 420, y: 700, type: .line),
            Node(x: 420, y: 250, type: .line),
            Node(x: 420, y: 170, type: .offcurve),
            Node(x: 370, y: 100, type: .offcurve),
            Node(x: 300, y: 100, type: .curve, smooth: true),
            Node(x: 230, y: 100, type: .offcurve),
            Node(x: 180, y: 170, type: .offcurve),
            Node(x: 180, y: 250, type: .curve),
            Node(x: 180, y: 700, type: .line),
        ])
        result.append(glyph("U", 0x55, masterID: masterID, paths: [uPath]))

        // V
        result.append(glyph("V", 0x56, masterID: masterID, paths: [poly([
            (80, 700), (180, 700), (300, 180), (420, 700),
            (520, 700), (360, 0), (240, 0),
        ])]))

        // W
        result.append(glyph("W", 0x57, masterID: masterID, width: 700, paths: [poly([
            (60, 700), (170, 700), (260, 200), (350, 480),
            (440, 200), (530, 700), (640, 700), (520, 0),
            (410, 0), (350, 320), (290, 0), (180, 0),
        ])]))

        // X
        result.append(glyph("X", 0x58, masterID: masterID, paths: [
            poly([(80, 700), (180, 700), (520, 0), (420, 0)]),
            poly([(80, 0), (180, 0), (520, 700), (420, 700)]),
        ]))

        // Y
        result.append(glyph("Y", 0x59, masterID: masterID, paths: [poly([
            (80, 700), (180, 700), (300, 400), (420, 700),
            (520, 700), (380, 340), (380, 0), (280, 0),
            (280, 340),
        ])]))

        // Z
        result.append(glyph("Z", 0x5A, masterID: masterID, paths: [poly([
            (80, 700), (520, 700), (520, 600), (200, 600),
            (520, 100), (520, 0), (80, 0), (80, 100),
            (400, 100), (80, 600),
        ])]))

        return result
    }

    // MARK: - Lowercase

    private static func makeLowercase(from uppercase: [Glyph], masterID: String) -> [Glyph] {
        let pairs: [(String, String, UInt32)] = [
            ("a", "A", 0x61), ("b", "B", 0x62), ("c", "C", 0x63),
            ("d", "D", 0x64), ("e", "E", 0x65), ("f", "F", 0x66),
            ("g", "G", 0x67), ("h", "H", 0x68), ("i", "I", 0x69),
            ("j", "J", 0x6A), ("k", "K", 0x6B), ("l", "L", 0x6C),
            ("m", "M", 0x6D), ("n", "N", 0x6E), ("o", "O", 0x6F),
            ("p", "P", 0x70), ("q", "Q", 0x71), ("r", "R", 0x72),
            ("s", "S", 0x73), ("t", "T", 0x74), ("u", "U", 0x75),
            ("v", "V", 0x76), ("w", "W", 0x77), ("x", "X", 0x78),
            ("y", "Y", 0x79), ("z", "Z", 0x7A),
        ]
        let scale = 0.72
        var result: [Glyph] = []
        for (lower, upper, scalar) in pairs {
            guard let base = uppercase.first(where: { $0.name == upper }),
                  let baseLayer = base.layer(for: masterID) else { continue }
            var layer = baseLayer
            layer.width = (baseLayer.width * scale).rounded()
            layer.paths = baseLayer.paths.map { path in
                var p = path
                for index in p.nodes.indices {
                    p.nodes[index].x *= scale
                    p.nodes[index].y *= scale
                }
                return p
            }
            layer.anchors = baseLayer.anchors.map {
                Anchor(name: $0.name, x: $0.x * scale, y: $0.y * scale)
            }
            if lower == "i" {
                // Turn the scaled I into a stem, a foot and a separate dot.
                layer.paths = layer.paths.filter { path in
                    !(path.nodes.contains { $0.y > 500 })
                }
                layer.paths.append(rect(250 * scale, 480, 350 * scale, 540))
            } else if lower == "j" {
                layer.paths.append(rect(280 * scale, 540, 340 * scale, 600))
            }
            var glyph = Glyph(name: lower, unicode: scalar, layers: [layer])
            glyph.layers[0].layerId = masterID
            result.append(glyph)
        }
        return result
    }

    // MARK: - Digits

    private static func makeDigits(masterID: String) -> [Glyph] {
        var result: [Glyph] = []
        result.append(glyph("zero", 0x30, masterID: masterID,
                            paths: letterO(masterID).layers[0].paths))
        result.append(glyph("one", 0x31, masterID: masterID, paths: [
            rect(80, 600, 520, 700),
            rect(250, 100, 350, 600),
            rect(80, 0, 520, 100),
        ]))

        let segments: [OutlinePath] = [
            rect(100, 600, 500, 700),
            rect(100, 400, 200, 600),
            rect(400, 400, 500, 600),
            rect(100, 300, 500, 400),
            rect(100, 100, 200, 300),
            rect(400, 100, 500, 300),
            rect(100, 0, 500, 100),
        ]
        let sets: [(String, UInt32, [Int])] = [
            ("two", 0x32, [0, 2, 3, 4, 6]),
            ("three", 0x33, [0, 2, 3, 5, 6]),
            ("four", 0x34, [1, 2, 3, 5]),
            ("five", 0x35, [0, 1, 3, 5, 6]),
            ("six", 0x36, [0, 1, 3, 4, 5, 6]),
            ("seven", 0x37, [0, 2, 5]),
            ("eight", 0x38, [0, 1, 2, 3, 4, 5, 6]),
            ("nine", 0x39, [0, 1, 2, 3, 5, 6]),
        ]
        for (name, scalar, set) in sets {
            result.append(glyph(name, scalar, masterID: masterID,
                                paths: set.map { segments[$0] }))
        }
        return result
    }

    // MARK: - Curved originals

    private static func letterA(_ masterID: String) -> Glyph {
        var layer = Layer(layerId: masterID, width: 600)
        layer.paths = [
            OutlinePath(closed: true, nodes: [
                Node(x: 50, y: 0, type: .line),
                Node(x: 260, y: 700, type: .line),
                Node(x: 340, y: 700, type: .line),
                Node(x: 550, y: 0, type: .line),
                Node(x: 470, y: 0, type: .line),
                Node(x: 430, y: 150, type: .line),
                Node(x: 170, y: 150, type: .line),
                Node(x: 130, y: 0, type: .line),
            ]),
            OutlinePath(closed: true, nodes: [
                Node(x: 300, y: 600, type: .line),
                Node(x: 215, y: 250, type: .line),
                Node(x: 385, y: 250, type: .line),
            ]),
        ]
        layer.anchors = [
            Anchor(name: "top", x: 300, y: 700),
            Anchor(name: "bottom", x: 300, y: 0),
        ]
        return Glyph(name: "A", unicode: 0x41, layers: [layer])
    }

    private static func letterB(_ masterID: String) -> Glyph {
        var layer = Layer(layerId: masterID, width: 600)

        let outerNodes: [Node] = [
            Node(x: 80, y: 0, type: .line),
            Node(x: 80, y: 700, type: .line),
            Node(x: 280, y: 700, type: .line),
            Node(x: 390, y: 700, type: .offcurve),
            Node(x: 450, y: 660, type: .offcurve),
            Node(x: 450, y: 560, type: .curve, smooth: true),
            Node(x: 450, y: 490, type: .offcurve),
            Node(x: 420, y: 450, type: .offcurve),
            Node(x: 360, y: 440, type: .curve),
            Node(x: 430, y: 430, type: .offcurve),
            Node(x: 480, y: 380, type: .offcurve),
            Node(x: 480, y: 300, type: .curve),
            Node(x: 480, y: 200, type: .offcurve),
            Node(x: 400, y: 0, type: .offcurve),
            Node(x: 280, y: 0, type: .curve),
        ]

        let upperHole: [Node] = [
            Node(x: 160, y: 590, type: .line),
            Node(x: 270, y: 590, type: .line),
            Node(x: 270, y: 480, type: .line),
            Node(x: 160, y: 480, type: .line),
        ]
        let lowerHole: [Node] = [
            Node(x: 160, y: 360, type: .line),
            Node(x: 290, y: 360, type: .line),
            Node(x: 290, y: 120, type: .line),
            Node(x: 160, y: 120, type: .line),
        ]

        layer.paths = [
            OutlinePath(closed: true, nodes: outerNodes),
            OutlinePath(closed: true, nodes: upperHole),
            OutlinePath(closed: true, nodes: lowerHole),
        ]
        layer.anchors = [
            Anchor(name: "top", x: 300, y: 700),
            Anchor(name: "bottom", x: 300, y: 0),
        ]
        return Glyph(name: "B", unicode: 0x42, layers: [layer])
    }

    private static func letterO(_ masterID: String) -> Glyph {
        var layer = Layer(layerId: masterID, width: 600)
        let outer: [Node] = [
            Node(x: 300, y: 0, type: .line),
            Node(x: 437, y: 0, type: .offcurve),
            Node(x: 550, y: 157, type: .offcurve),
            Node(x: 550, y: 350, type: .curve, smooth: true),
            Node(x: 550, y: 543, type: .offcurve),
            Node(x: 437, y: 700, type: .offcurve),
            Node(x: 300, y: 700, type: .curve, smooth: true),
            Node(x: 163, y: 700, type: .offcurve),
            Node(x: 50, y: 543, type: .offcurve),
            Node(x: 50, y: 350, type: .curve, smooth: true),
            Node(x: 50, y: 157, type: .offcurve),
            Node(x: 163, y: 0, type: .offcurve),
            Node(x: 300, y: 0, type: .curve, smooth: true),
        ]
        let inner: [Node] = [
            Node(x: 300, y: 90, type: .line),
            Node(x: 170, y: 90, type: .offcurve),
            Node(x: 130, y: 200, type: .offcurve),
            Node(x: 130, y: 350, type: .curve, smooth: true),
            Node(x: 130, y: 500, type: .offcurve),
            Node(x: 170, y: 610, type: .offcurve),
            Node(x: 300, y: 610, type: .curve, smooth: true),
            Node(x: 430, y: 610, type: .offcurve),
            Node(x: 470, y: 500, type: .offcurve),
            Node(x: 470, y: 350, type: .curve, smooth: true),
            Node(x: 470, y: 200, type: .offcurve),
            Node(x: 430, y: 90, type: .offcurve),
            Node(x: 300, y: 90, type: .curve, smooth: true),
        ]
        layer.paths = [
            OutlinePath(closed: true, nodes: outer),
            OutlinePath(closed: true, nodes: inner),
        ]
        layer.anchors = [
            Anchor(name: "top", x: 300, y: 700),
            Anchor(name: "bottom", x: 300, y: 0),
            Anchor(name: "center", x: 300, y: 350),
        ]
        return Glyph(name: "O", unicode: 0x4F, layers: [layer])
    }
}
