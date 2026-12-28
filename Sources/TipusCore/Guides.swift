import Foundation

/// A guide line of a layer (local) or master (global): through (x, y) at
/// `angle` degrees (0 = horizontal). Glyphs 3 keeps it as `pos`/`angle`/
/// `locked`/`name` in `guides`; Glyphs 2 as `position = "{x, y}"` in `guideLines`.
public struct Guide: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var angle: Double
    public var locked: Bool
    public var name: String?

    public init(x: Double, y: Double, angle: Double = 0, locked: Bool = false, name: String? = nil) {
        self.x = x; self.y = y; self.angle = angle; self.locked = locked; self.name = name
    }

    init(_ d: [String: PlistValue]) {
        let pos = FontDocument.numbers(d["pos"] ?? d["position"])
        x = pos.count == 2 ? pos[0] : 0
        y = pos.count == 2 ? pos[1] : 0
        angle = d["angle"]?.text.flatMap(Double.init) ?? 0
        locked = d["locked"]?.text == "1"
        name = d["name"]?.text
    }

    /// Distance from a point to the guide's line.
    public func distance(toX px: Double, y py: Double) -> Double {
        let r = angle * .pi / 180
        return abs((px - x) * sin(r) - (py - y) * cos(r))
    }

    /// The guide through two points (horizontal through one when they meet).
    public static func through(_ a: (x: Double, y: Double), _ b: (x: Double, y: Double)) -> Guide {
        guard a != b else { return Guide(x: a.x, y: a.y) }
        var angle = atan2(b.y - a.y, b.x - a.x) * 180 / .pi
        if angle < 0 { angle += 180 }
        if angle >= 180 { angle -= 180 }
        return Guide(x: ((a.x + b.x) / 2 * 100).rounded() / 100, y: ((a.y + b.y) / 2 * 100).rounded() / 100,
                     angle: (angle * 1000).rounded() / 1000)
    }
}

extension Layer {
    /// The key this layer keeps its guides under.
    private var guidesKey: String { extra["guides"] == nil && extra["guideLines"] != nil ? "guideLines" : "guides" }

    /// The layer's own (local) guides.
    public var guides: [Guide] {
        (extra[guidesKey]?.array ?? []).compactMap(\.dict).map(Guide.init)
    }

    private mutating func editGuides(_ body: (inout [PlistValue]) -> Void) {
        let key = guidesKey
        var list = extra[key]?.array ?? []
        body(&list)
        extra[key] = list.isEmpty ? nil : .array(list)
    }

    /// Adds a guide and returns its index.
    @discardableResult
    public mutating func addGuide(_ guide: Guide) -> Int {
        let v2 = guidesKey == "guideLines"
        var d: [String: PlistValue] = [:]
        if v2 {
            d["position"] = .string("{\(GlyphsFile.number(guide.x)), \(GlyphsFile.number(guide.y))}")
        } else if guide.x != 0 || guide.y != 0 {
            d["pos"] = .array([.number(GlyphsFile.number(guide.x)), .number(GlyphsFile.number(guide.y))])
        }
        if guide.angle != 0 { d["angle"] = .number(GlyphsFile.number(guide.angle)) }
        if guide.locked { d["locked"] = .number("1") }
        if let name = guide.name { d["name"] = .string(name) }
        var index = 0
        editGuides { list in
            list.append(.dict(d))
            index = list.count - 1
        }
        return index
    }

    /// Moves guides (locked ones stay).
    public mutating func moveGuides(_ indices: Set<Int>, dx: Double, dy: Double) {
        transformGuides(indices, by: [1, 0, 0, 1, dx, dy])
    }

    /// The guide's origin is a point, while its angle transforms as a direction.
    mutating func transformGuides(_ indices: Set<Int>, by matrix: [Double]) {
        guard !indices.isEmpty, matrix.count == 6 else { return }
        let v2 = guidesKey == "guideLines"
        editGuides { list in
            for i in indices where list.indices.contains(i) {
                guard var d = list[i].dict else { continue }
                let g = Guide(d)
                guard !g.locked else { continue }
                let x = matrix[0] * g.x + matrix[2] * g.y + matrix[4]
                let y = matrix[1] * g.x + matrix[3] * g.y + matrix[5]
                if x != g.x || y != g.y {
                    let sx = GlyphsFile.number(x), sy = GlyphsFile.number(y)
                    if v2 { d["position"] = .string("{\(sx), \(sy)}") }
                    else { d["pos"] = .array([.number(sx), .number(sy)]) }
                }
                let radians = g.angle * .pi / 180
                let u = cos(radians), v = sin(radians)
                let tx = matrix[0] * u + matrix[2] * v, ty = matrix[1] * u + matrix[3] * v
                let length = hypot(tx, ty)
                if length > 1e-12 && (abs(u * ty - v * tx) > length * 1e-12 || u * tx + v * ty < 0) {
                    let angle = atan2(ty, tx) * 180 / .pi
                    d["angle"] = .number(GlyphsFile.number(angle))
                }
                list[i] = .dict(d)
            }
        }
    }

    /// Locks or unlocks guides (a locked guide cannot be selected or moved).
    public mutating func setGuidesLocked(_ indices: Set<Int>, locked: Bool) {
        editGuides { list in
            for i in indices where list.indices.contains(i) {
                guard var d = list[i].dict else { continue }
                d["locked"] = locked ? .number("1") : nil
                list[i] = .dict(d)
            }
        }
    }

    public mutating func removeGuides(_ indices: Set<Int>) {
        editGuides { list in
            list = list.enumerated().filter { !indices.contains($0.offset) }.map(\.element)
        }
    }
}

extension FontMaster {
    /// The master's global guides (shown in every glyph).
    public var guides: [Guide] {
        (extra["guides"]?.array ?? extra["guideLines"]?.array ?? []).compactMap(\.dict).map(Guide.init)
    }
}

extension FontDocument {
    /// Moves local guide `index` of a layer to its master's global guides.
    public mutating func makeGuideGlobal(glyph g: Int, layer l: Int, guide index: Int) {
        guard glyphs.indices.contains(g), glyphs[g].layers.indices.contains(l) else { return }
        let layer = glyphs[g].layers[l]
        guard layer.guides.indices.contains(index),
              let m = masters.firstIndex(where: { $0.id == (layer.associatedMasterId ?? layer.layerId) }) else { return }
        let guide = layer.guides[index]
        glyphs[g].layers[l].removeGuides([index])
        // Masters keep guides like layers do; a scratch layer writes the entry in the same form.
        var scratch = Layer(layerId: "")
        let key = masters[m].extra["guides"] == nil && masters[m].extra["guideLines"] != nil ? "guideLines" : "guides"
        scratch.extra[key] = masters[m].extra[key] ?? (key == "guides" ? nil : .array([]))
        scratch.addGuide(guide)
        masters[m].extra[key] = scratch.extra[key]
    }

    /// Moves global guide `index` of a master into a layer (its local guides).
    public mutating func makeGuideLocal(master m: Int, guide index: Int, glyph g: Int, layer l: Int) {
        guard masters.indices.contains(m), glyphs.indices.contains(g), glyphs[g].layers.indices.contains(l),
              masters[m].guides.indices.contains(index) else { return }
        let guide = masters[m].guides[index]
        removeGlobalGuide(master: m, guide: index)
        glyphs[g].layers[l].addGuide(guide)
    }

    public mutating func removeGlobalGuide(master m: Int, guide index: Int) {
        guard masters.indices.contains(m) else { return }
        let key = masters[m].extra["guides"] == nil && masters[m].extra["guideLines"] != nil ? "guideLines" : "guides"
        guard var list = masters[m].extra[key]?.array, list.indices.contains(index) else { return }
        list.remove(at: index)
        masters[m].extra[key] = list.isEmpty ? nil : .array(list)
    }
}
