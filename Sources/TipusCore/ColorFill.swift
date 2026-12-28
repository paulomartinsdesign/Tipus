import Foundation

/// Relative coordinates are stored on the source, so editing the outline
/// later also moves the gradient. ColorPaint contains absolute output geometry.
public struct ColorFill: Equatable {
    public enum Kind: Int { case solid, linear, radial }
    public struct Stop: Equatable {
        public var offset: Double
        public var color: PaletteColor
        public init(_ offset: Double, _ color: PaletteColor) {
            self.offset = offset
            self.color = color
        }
    }

    public var kind = Kind.solid
    public var start = CGPointLike(x: 0, y: 0)
    public var end = CGPointLike(x: 1, y: 1)
    public var stops = [Stop(0, PaletteColor(red: 20, green: 20, blue: 20)),
                        Stop(1, PaletteColor(red: 40, green: 120, blue: 250))]

    public init() {}

    public init?(path: OutlinePath) {
        let attr = path.extra["attr"]?.dict ?? [:]
        guard let raw = attr["gradient"] else {
            guard let fill = attr["fillColor"], let color = PaletteColor(fill) else { return nil }
            stops[0].color = color
            return
        }
        guard let gradient = raw.dict else { return nil }
        guard let definition = Self(gradient: gradient) else { return nil }
        self = definition
    }

    init?(gradient: PlistExtras) {
        guard let first = ColorPaint.point(gradient["start"]),
              let rows = gradient["colors"]?.array, (2...65535).contains(rows.count) else { return nil }
        start = first
        if let last = ColorPaint.point(gradient["end"]) { end = last }
        switch gradient["type"]?.text {
        case "circle": kind = .radial
        case nil, "linear":
            guard ColorPaint.point(gradient["end"]) != nil else { return nil }
            kind = .linear
        default: return nil
        }
        stops = []
        for row in rows {
            guard let pair = row.array, pair.count == 2, let color = PaletteColor(pair[0]),
                  let offset = pair[1].text.flatMap(Double.init), (0...1).contains(offset),
                  offset >= (stops.last?.offset ?? 0) else { return nil }
            stops.append(Stop(offset, color))
        }
    }

    /// Return a new layer only after all selected paths have a valid paint.
    /// Contour attributes unrelated to the edited fill remain on their paths.
    public func applying(to source: Layer, paths: Set<Int>) throws -> Layer {
        let invalid = ColorExportError.invalid(source.name ?? "Color")
        guard source.isPaintLayer, !paths.isEmpty, paths.isSubset(of: source.paths.indices),
              let first = stops.first else { throw invalid }
        if kind != .solid {
            guard (2...65535).contains(stops.count), stops.allSatisfy({ (0...1).contains($0.offset) }),
                  zip(stops, stops.dropFirst()).allSatisfy({ $0.offset <= $1.offset }),
                  [start.x, start.y, end.x, end.y].allSatisfy(\.isFinite) else { throw invalid }
        }
        func rgba(_ c: PaletteColor) -> PlistValue {
            .array([c.red, c.green, c.blue, c.alpha].map { .number(String($0)) })
        }
        func point(_ p: CGPointLike) -> PlistValue {
            .array([p.x, p.y].map { .number(GlyphsFile.number($0)) })
        }
        var layer = source
        for i in paths {
            if let prior = Self(path: layer.paths[i]), prior == self { continue }
            var attr = layer.paths[i].extra["attr"]?.dict ?? [:]
            if kind == .solid {
                attr.removeValue(forKey: "gradient")
                attr["fillColor"] = rgba(first.color)
            } else {
                var gradient = attr["gradient"]?.dict ?? [:]
                gradient["type"] = kind == .radial ? .string("circle") : nil
                gradient["start"] = point(start)
                gradient["end"] = point(end)
                gradient["colors"] = .array(stops.map { .array([rgba($0.color), .number(GlyphsFile.number($0.offset))]) })
                attr.removeValue(forKey: "fillColor")
                attr["gradient"] = .dict(gradient)
            }
            layer.paths[i].extra["attr"] = .dict(attr)
        }
        var sample = layer
        sample.components = []
        sample.paths = paths.sorted().map { layer.paths[$0] }
        _ = try sample.paintGroups(glyphName: source.name ?? "Color")
        return layer
    }
}
