// Color layer geometry adapted from glyphsLib (Copyright 2021 Google Inc., Apache-2.0).
// Modified for Tipus: native outlines and CoreGraphics strokes. See THIRD_PARTY.md.
import CoreGraphics
import Foundation

/// Glyphs Color layer fills, shared by the canvas and the native COLR v1 exporter.
/// Grouping, palette order and gradient geometry follow glyphsLib (see THIRD_PARTY.md).
public struct GradientStop: Equatable, Sendable {
    public let offset: Double
    public let color: PaletteColor
}

public enum ColorPaint: Equatable, Sendable {
    case solid(PaletteColor?)
    case linear(start: CGPointLike, end: CGPointLike, stops: [GradientStop])
    case radial(center: CGPointLike, radius: Double, stops: [GradientStop])
}

enum ColorExportError: LocalizedError {
    case invalid(String)
    case cycle(String)
    case reference(String, String)
    case capacity

    var errorDescription: String? {
        switch self {
        case .invalid(let glyph): return "Preenchimento inválido ou não suportado na camada Color de \(glyph)."
        case .cycle(let glyph): return "Referência circular na camada Color de \(glyph)."
        case .reference(let glyph, let ref): return "A camada Color de \(glyph) não pode usar o componente \(ref). Confira a referência e a exportação da base."
        case .capacity: return "A fonte excede os limites de camadas, cores ou coordenadas do formato COLR."
        }
    }
}

extension Layer {
    public var isPaintLayer: Bool { extra["attr"]?.dict?["color"]?.text == "1" }

    /// Consecutive paths carrying the same paint form one outline (including holes).
    public func paintGroups(glyphName: String) throws -> [(layer: Layer, paint: ColorPaint)] {
        guard isPaintLayer else { return [] }
        let error = ColorExportError.invalid(glyphName)
        guard components.isEmpty else { throw error }
        var groups: [(layer: Layer, paint: ColorPaint)] = []
        var i = 0
        while i < paths.count {
            let attr = paths[i].extra["attr"]?.dict ?? [:]
            var end = i + 1
            while end < paths.count && (paths[end].extra["attr"]?.dict ?? [:]) == attr { end += 1 }
            var shape = Layer(layerId: layerId, width: width)
            shape.associatedMasterId = associatedMasterId
            shape.paths = Array(paths[i..<end])
            i = end
            let paint: ColorPaint
            if let raw = attr["gradient"] {
                guard let gradient = raw.dict,
                      let fill = ColorPaint(gradient: gradient, paths: shape.paths) else { throw error }
                paint = fill
            } else if let raw = attr["fillColor"] {
                guard let color = PaletteColor(raw) else { throw error }
                paint = .solid(color)
            } else if attr.isEmpty || attr["strokeColor"] != nil || attr["strokeWidth"] != nil {
                guard let width = Double(attr["strokeWidth"]?.text ?? "1"), width > 0, width <= 65535,
                      Double(attr["strokePos"]?.text ?? "0") == 0 else { throw error }
                let color = attr["strokeColor"].flatMap(PaletteColor.init)
                guard color != nil || attr["strokeColor"] == nil else { throw error }
                let line = shape.cgPath(of: Array(shape.paths.indices), includingOpen: true)
                let outline = line.copy(strokingWithWidth: width, lineCap: .butt, lineJoin: .miter, miterLimit: 4)
                shape.paths = Self.outlines(from: outline)
                guard !shape.paths.isEmpty else { throw error }
                paint = .solid(color)
            } else {
                throw error
            }
            groups.append((shape, paint))
        }
        return groups
    }
}

extension Glyph {
    public func paintGroups(masterID: String) throws -> [(layer: Layer, paint: ColorPaint)] {
        try layers.filter { ($0.associatedMasterId ?? $0.layerId) == masterID && $0.isPaintLayer }
            .flatMap { try $0.paintGroups(glyphName: name) }
    }
}

extension ColorPaint {
    static func point(_ value: PlistValue?) -> CGPointLike? {
        guard let pair = value?.array, pair.count == 2,
              let x = pair[0].text.flatMap(Double.init), let y = pair[1].text.flatMap(Double.init),
              x.isFinite, y.isFinite else { return nil }
        return CGPointLike(x: x, y: y)
    }

    init?(gradient: PlistExtras, paths: [OutlinePath]) {
        guard let fill = ColorFill(gradient: gradient) else { return nil }
        let stops = fill.stops.map { GradientStop(offset: $0.offset, color: $0.color) }
        let boxes = paths.compactMap(CurveBounds.bounds)
        guard let left = boxes.map(\.minX).min(), let right = boxes.map(\.maxX).max(),
              let bottom = boxes.map(\.minY).min(), let top = boxes.map(\.maxY).max() else { return nil }
        func absolute(_ p: CGPointLike) -> CGPointLike {
            CGPointLike(x: left + p.x * (right - left), y: bottom + p.y * (top - bottom))
        }
        let first = absolute(fill.start)
        guard first.x.isFinite, first.y.isFinite else { return nil }
        switch fill.kind {
        case .linear:
            let last = absolute(fill.end)
            guard last.x.isFinite, last.y.isFinite, last != first else { return nil }
            self = .linear(start: first, end: last, stops: stops)
        case .radial:
            let dx = max(abs(left - first.x), abs(right - first.x))
            let dy = max(abs(top - first.y), abs(bottom - first.y))
            let radius = hypot(dx, dy)
            guard radius.isFinite, radius > 0 else { return nil }
            self = .radial(center: first, radius: radius, stops: stops)
        default: return nil
        }
    }
}
