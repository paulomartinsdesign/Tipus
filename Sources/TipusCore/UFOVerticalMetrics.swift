import Foundation

extension UFOFormat {
    static let verticalPairsKey = "org.tipus.editor.kerningVertical"

    /// UFO stores absolute origins. Glyphs stores an offset below the master’s
    /// typographic ascender, which may differ from the design ascender.
    static func verticalOriginBase(_ info: [String: Any]) -> Double {
        double(info["openTypeOS2TypoAscender"]) ?? double(info["ascender"]) ?? 800
    }

    static let verticalParameters = [
        ("openTypeOS2TypoAscender", "typoAscender"),
        ("openTypeOS2TypoDescender", "typoDescender"),
        ("openTypeVheaVertTypoAscender", "vheaVertTypoAscender"),
        ("openTypeVheaVertTypoDescender", "vheaVertTypoDescender"),
        ("openTypeVheaVertTypoLineGap", "vheaVertTypoLineGap"),
    ]

    static func writeVerticalInfo(_ info: inout [String: Any], font: FontDocument,
                                  master: FontMaster, vertical: VerticalMetrics?) {
        for (key, name) in verticalParameters {
            let value: Double?
            switch name {
            case "typoAscender", "typoDescender":
                value = FontDocument.parameter(master.extra, name)?.text.flatMap(Double.init)
            default:
                let suffix = String(name.dropFirst("vheaVertTypo".count))
                if let vertical {
                    switch suffix {
                    case "Ascender": value = vertical.ascent
                    case "Descender": value = vertical.descent
                    default: value = vertical.lineGap
                    }
                } else {
                    value = VerticalMetrics.headerValue(suffix, in: master.extra)
                        ?? VerticalMetrics.headerValue(suffix, in: font.extra)
                }
            }
            if let value, value.isFinite, abs(value) <= Double(Int32.max) {
                info[key] = otRound(value)
            }
        }
    }

    /// Remember which resolved GLIF values came from the master. An explicit
    /// override equal to the default must stay fixed if the master changes.
    static let inheritedMetricsKey = "org.tipus.editor.inheritedVerticalMetrics"

    static func writeVerticalMetrics(_ layer: Layer, defaults: VerticalMetrics?, lib: inout [String: Any]) -> Double? {
        let height = layer.extra["vertWidth"]?.text.flatMap(Double.init)
        let offset = layer.extra["vertOrigin"]?.text.flatMap(Double.init)
        guard let defaults else { return height }
        lib["public.verticalOrigin"] = defaults.origin - (offset ?? 0)
        var inherited: [String: Double] = [:]
        if height == nil { inherited["height"] = defaults.height }
        if offset == nil { inherited["origin"] = defaults.origin }
        if !inherited.isEmpty { lib[inheritedMetricsKey] = inherited }
        return height ?? defaults.height
    }

    static func readVerticalMetrics(_ layer: inout Layer, base: Double, lib: inout [String: Any]) {
        let prior = lib.removeValue(forKey: UFOStash.legacy(inheritedMetricsKey))
        let inherited = (lib.removeValue(forKey: inheritedMetricsKey) ?? prior) as? [String: Any]
        // A change made in a different editor takes priority over the marker.
        if let height = double(inherited?["height"]), height == layer.extra["vertWidth"]?.text.flatMap(Double.init) {
            layer.extra["vertWidth"] = nil
        }
        if let origin = double(lib["public.verticalOrigin"]) {
            lib.removeValue(forKey: "public.verticalOrigin")
            if origin != double(inherited?["origin"]) {
                layer.extra["vertOrigin"] = .number(GlyphsFile.number(base - origin))
            }
        }
    }
}
