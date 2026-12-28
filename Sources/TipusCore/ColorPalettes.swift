// Modified for Tipus: select and name palette layers directly in the Swift model.
// Adapted from glyphsLib 6.16.2, builder/color_layers.py and GSLayer._color_palette_index
// (Copyright 2021 Google Inc., Apache-2.0); see THIRD_PARTY.md.
import Foundation

/// A CPAL color, 8 bits per channel.
public struct PaletteColor: Hashable, Sendable {
    public var red, green, blue, alpha: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8 = 255) {
        (self.red, self.green, self.blue, self.alpha) = (red, green, blue, alpha)
    }

    /// "r,g,b,a" (0–255) or "gray,alpha", as the "Color Palettes" parameter stores colors.
    init?(_ value: PlistValue) {
        let raw: [Double?]
        if let text = value.text {
            raw = text.split(separator: ",", omittingEmptySubsequences: false).map { Double($0.trimmingCharacters(in: .whitespaces)) }
        } else {
            raw = (value.array ?? []).map { $0.text.flatMap(Double.init) }
        }
        let parts = raw.compactMap { $0 }
        guard parts.count == raw.count, parts.allSatisfy(\.isFinite) else { return nil }
        func byte(_ v: Double) -> UInt8 { UInt8(max(0, min(255, v.rounded()))) }
        switch parts.count {
        case 2: self.init(red: byte(parts[0]), green: byte(parts[0]), blue: byte(parts[0]), alpha: byte(parts[1]))
        case 3: self.init(red: byte(parts[0]), green: byte(parts[1]), blue: byte(parts[2]))
        case 4: self.init(red: byte(parts[0]), green: byte(parts[1]), blue: byte(parts[2]), alpha: byte(parts[3]))
        default: return nil
        }
    }
}

/// A glyph of the COLR table: one layer glyph and the palette entry it is painted with.
public struct ColorLayerGlyph: Hashable, Sendable {
    /// The glyph's own name for a master layer, else "<glyph>.color<i>".
    public var name: String
    public var layer: Layer
    /// Palette entry; 0xFFFF paints with the text color.
    public var paletteIndex: Int
}

extension Layer {
    /// Palette index of a color palette layer: Glyphs 3 `attr.colorPalette`
    /// ("*" is the text color, 0xFFFF), Glyphs 2 layers named "Color N" / "Color *".
    public func colorPaletteIndex(formatVersion: Int = 3) -> Int? {
        let raw: String?
        if formatVersion > 2 {
            raw = extra["attr"]?.dict?["colorPalette"]?.text
        } else {
            let trimmed = (name ?? "").trimmingCharacters(in: .whitespaces)
            raw = trimmed.hasPrefix("Color ") ? String(trimmed.dropFirst(6)) : nil
        }
        guard let raw else { return nil }
        return raw == "*" ? 0xFFFF : Int(raw)
    }
}

extension FontDocument {
    /// The "Color Palettes" font parameter: palettes of colors.
    public var colorPalettes: [[PaletteColor]] {
        (Self.parameter(extra, "Color Palettes")?.array ?? []).map { palette in
            (palette.array ?? []).compactMap(PaletteColor.init)
        }.filter { !$0.isEmpty }
    }

    /// Sets the "Color Palettes" parameter ("r,g,b,a" strings, as glyphsLib
    /// writes them); an empty list removes it.
    public mutating func setColorPalettes(_ palettes: [[PaletteColor]]) {
        var params = extra["customParameters"]?.array ?? []
        let index = params.firstIndex { $0.dict?["name"]?.text == "Color Palettes" }
        let value = PlistValue.array(palettes.map { palette in
            .array(palette.map { .string("\($0.red),\($0.green),\($0.blue),\($0.alpha)") })
        })
        let entry = PlistValue.dict(["name": .string("Color Palettes"), "value": value])
        switch (index, palettes.isEmpty) {
        case (let i?, true): params.remove(at: i)
        case (let i?, false): params[i] = entry
        case (nil, false): params.append(entry)
        case (nil, true): break
        }
        extra["customParameters"] = params.isEmpty ? nil : .array(params)
    }

    private func paletteLayers(of glyph: Glyph, masterID: String) -> [Layer] {
        glyph.layers.filter {
            $0.associatedMasterId == masterID && $0.colorPaletteIndex(formatVersion: sourceFormatVersion) != nil
                && braceLocation(of: $0) == nil
        }
    }

    /// Color layers of a glyph in a master, as glyphsLib builds them: the
    /// non-empty palette layers in document order, numbered consecutively.
    public func colorLayerGlyphs(of glyph: Glyph, masterID: String) -> [ColorLayerGlyph] {
        paletteLayers(of: glyph, masterID: masterID)
            .filter { !$0.paths.isEmpty || !$0.components.isEmpty }
            .enumerated().map { i, layer in
                ColorLayerGlyph(name: layer.layerId == masterID ? glyph.name : "\(glyph.name).color\(i)",
                                layer: layer, paletteIndex: layer.colorPaletteIndex(formatVersion: sourceFormatVersion) ?? 0)
            }
    }

    /// The layer a component inside a palette layer draws: the component
    /// glyph's first palette layer with the same index (an empty one hides
    /// later ones), else its master layer.
    func paletteComponentLayer(_ glyph: Glyph, masterID: String, paletteIndex: Int) -> Layer? {
        let match = paletteLayers(of: glyph, masterID: masterID)
            .first { $0.colorPaletteIndex(formatVersion: sourceFormatVersion) == paletteIndex }
        if let match, !match.paths.isEmpty || !match.components.isEmpty { return match }
        return glyph.layer(for: masterID)
    }
}
