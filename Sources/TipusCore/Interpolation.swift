import Foundation

public enum InterpolationError: Error, LocalizedError, Equatable {
    case incompatible(String, [String])
    case noSources(String)
    case invalidFactors(String)
    case model(String, VariationModelError)

    public var errorDescription: String? {
        switch self {
        case .incompatible(let glyph, let problems):
            return "\(glyph) não interpola: \(problems.joined(separator: "; "))"
        case .invalidFactors(let name):
            return "Fatores de interpolação inválidos na instância \(name)."
        case .noSources(let glyph):
            return "\(glyph) não tem layers de master."
        case .model(let glyph, let error):
            return "\(glyph): \(error.localizedDescription)"
        }
    }
}

extension FontDocument {

    /// The glyph at a design location (one value per axis), interpolated from its
    /// master, brace and bracket layers with the OpenType variation model.
    public func interpolatedLayer(of glyph: Glyph, at location: [Double]) throws -> Layer {
        try interpolatedLayer(of: glyph, at: location, verticalMasters: [:], targetVertical: nil)
    }

    private func interpolatedLayer(of glyph: Glyph, at location: [Double],
                                   verticalMasters: [String: VerticalMetrics], targetVertical: VerticalMetrics?,
                                   manual: [String: InstanceFactors.Pair]? = nil) throws -> Layer {
        var sources = self.sources(of: glyph, at: location)
        let xWeights: [Double], yWeights: [Double]
        if let manual {
            // Brace layers introduce automatic design locations, not master
            // IDs. A bracket layer still replaces its associated master.
            sources = sources.filter {
                braceLocation(of: $0.layer) == nil && manual[$0.layer.associatedMasterId ?? $0.layer.layerId] != nil
            }
            let pairs = sources.compactMap { manual[$0.layer.associatedMasterId ?? $0.layer.layerId] }
            guard pairs.count == manual.count else { throw InterpolationError.noSources(glyph.name) }
            xWeights = pairs.map(\.x)
            yWeights = pairs.map(\.y)
        } else {
            guard !sources.isEmpty else { throw InterpolationError.noSources(glyph.name) }
            do {
                xWeights = try VariationModel(locations: sources.map { normalize($0.location) })
                    .masterScalars(at: normalize(location))
                yWeights = xWeights
            } catch let error as VariationModelError {
                throw InterpolationError.model(glyph.name, error)
            }
        }
        return try Self.mixLayers(sources.map(\.layer), glyphName: glyph.name, xWeights: xWeights, yWeights: yWeights,
                                  verticalMasters: verticalMasters, targetVertical: targetVertical)
    }

    private static func mixLayers(_ layers: [Layer], glyphName: String,
                                  xWeights: [Double], yWeights: [Double],
                                  verticalMasters: [String: VerticalMetrics] = [:],
                                  targetVertical: VerticalMetrics? = nil) throws -> Layer {
        guard let first = layers.first else { throw InterpolationError.noSources(glyphName) }
        let problems = layers.dropFirst().flatMap { differences(first, $0) }
        guard problems.isEmpty else { throw InterpolationError.incompatible(glyphName, problems) }
        func mix(_ weights: [Double], _ value: (Layer) -> Double) -> Double {
            zip(layers, weights).reduce(0) { $0 + value($1.0) * $1.1 }
        }

        var result = first
        result.extra = [:]
        result.associatedMasterId = nil
        result.width = mix(xWeights, \.width)
        if let targetVertical {
            // Resolve each source's defaults before interpolation, including a
            // brace or bracket layer whose values refer to its associated master.
            let height = mix(yWeights) { layer in
                let master = verticalMasters[layer.associatedMasterId ?? layer.layerId]
                return layer.extra["vertWidth"]?.text.flatMap(Double.init) ?? master?.height ?? targetVertical.height
            }
            let origin = mix(yWeights) { layer in
                let master = verticalMasters[layer.associatedMasterId ?? layer.layerId]
                return (master?.origin ?? targetVertical.origin) - (layer.extra["vertOrigin"]?.text.flatMap(Double.init) ?? 0)
            }
            result.extra["vertWidth"] = .number(GlyphsFile.number(height))
            result.extra["vertOrigin"] = .number(GlyphsFile.number(targetVertical.origin - origin))
        }
        for p in result.paths.indices {
            result.paths[p].extra = [:]
            for n in result.paths[p].nodes.indices {
                result.paths[p].nodes[n].x = mix(xWeights) { $0.paths[p].nodes[n].x }
                result.paths[p].nodes[n].y = mix(yWeights) { $0.paths[p].nodes[n].y }
                result.paths[p].nodes[n].extra = nil
            }
        }
        for c in result.components.indices {
            result.components[c].extra = [:]
            result.components[c].transform = (0..<6).map { k in
                mix(k.isMultiple(of: 2) ? xWeights : yWeights) { $0.components[c].transform.count == 6 ? $0.components[c].transform[k] : [1, 0, 0, 1, 0, 0][k] }
            }
        }
        for a in result.anchors.indices {
            let name = result.anchors[a].name
            result.anchors[a].extra = [:]
            result.anchors[a].x = mix(xWeights) { $0.anchors.first { $0.name == name }?.x ?? 0 }
            result.anchors[a].y = mix(yWeights) { $0.anchors.first { $0.name == name }?.y ?? 0 }
        }
        return result
    }

    /// Color shapes keep their fill and their own geometry. Only contributing
    /// masters must agree on layer order, palette indices and path attributes.
    private func instanceColors(of glyph: Glyph, factors: InstanceFactors) throws -> [Layer] {
        let colors = glyph.layers.filter { layer in
            (layer.isPaintLayer || layer.colorPaletteIndex(formatVersion: sourceFormatVersion) != nil)
                && braceLocation(of: layer) == nil
        }
        guard !colors.isEmpty else { return [] }
        let active = masters.indices.filter { factors.x[$0] != 0 || factors.y[$0] != 0 }
        let rows = active.map { i in colors.filter { ($0.associatedMasterId ?? $0.layerId) == masters[i].id } }
        guard let row = rows.first, rows.allSatisfy({ $0.count == row.count }) else {
            throw ColorExportError.invalid(glyph.name)
        }
        return try row.indices.map { i in
            let layers = rows.map { $0[i] }
            let template = row[i]
            let index = template.colorPaletteIndex(formatVersion: sourceFormatVersion)
            guard layers.allSatisfy({ layer in
                layer.isPaintLayer == template.isPaintLayer
                    && (!layer.isPaintLayer || layer.validShapeOrder == template.validShapeOrder)
                    && layer.colorPaletteIndex(formatVersion: sourceFormatVersion) == index
                    && layer.paths.map { $0.extra["attr"] } == template.paths.map { $0.extra["attr"] }
            }) else { throw ColorExportError.invalid(glyph.name) }
            var result = try Self.mixLayers(layers, glyphName: glyph.name, xWeights: active.map { factors.x[$0] },
                                            yWeights: active.map { factors.y[$0] })
            result.layerId = "instance.color\(i)"
            result.associatedMasterId = "instance"
            var attr = template.extra["attr"]?.dict ?? [:]
            if let index { attr["colorPalette"] = index == 0xffff ? .string("*") : .number(String(index)) }
            result.extra["attr"] = .dict(attr)
            for p in result.paths.indices { result.paths[p].extra["attr"] = template.paths[p].extra["attr"] }
            return result
        }
    }

    /// Weight of each master at a design location (1 for a single master).
    public func masterWeights(at location: [Double]) throws -> [Double] {
        guard masters.count > 1 else { return masters.map { _ in 1 } }
        do {
            return try VariationModel(locations: masters.map { normalize($0.axesValues) })
                .masterScalars(at: normalize(location))
        } catch let error as VariationModelError {
            throw InterpolationError.model("font", error)
        }
    }

    /// Vertical metrics at a design location, interpolated between the masters.
    public func interpolatedMaster(at location: [Double]) throws -> FontMaster {
        try interpolatedMaster(at: location, weights: masterWeights(at: location))
    }

    private func interpolatedMaster(at location: [Double], weights: [Double]) throws -> FontMaster {
        guard var result = originMaster else { throw InterpolationError.noSources("font") }
        guard masters.count > 1 else { return result }
        func mix(_ value: (FontMaster) -> Double) -> Double {
            zip(masters, weights).reduce(0) { $0 + value($1.0) * $1.1 }
        }
        result.ascender = mix(\.ascender)
        result.capHeight = mix(\.capHeight)
        result.descender = mix(\.descender)
        result.xHeight = mix(\.xHeight)
        result.axesValues = location
        return result
    }

    /// A single-master document for an instance. Glyphs that cannot be
    /// interpolated keep the origin master's outline and are listed in `problems`.
    /// `only` limits it to some glyphs and the components they use (for previews).
    public func instanceFont(_ instance: Instance, only: Set<String>? = nil) throws
        -> (font: FontDocument, problems: [String]) {
        var wanted = only
        if var pending = only.map(Array.init) {
            while let name = pending.popLast() {
                for ref in glyph(named: name)?.layers.flatMap({ $0.components.map(\.ref) + Self.cornerNames($0) }) ?? []
                where wanted!.insert(ref).inserted {
                    pending.append(ref)
                }
            }
        }
        // Smart components become paths per master first, as glyphsLib does.
        let source = withSmartComponentsDecomposed(only: wanted)
        let factors = try InstanceFactors(font: self, instance: instance)
        var master = try interpolatedMaster(at: instance.axesValues, weights: factors.y)
        master.id = "instance"
        master.name = instance.name
        master.extra = instanceExportExtras(instance, factors: factors)
        let verticalMasters = usesVerticalMetrics
            ? Dictionary(masters.map { ($0.id, VerticalMetrics(font: self, master: $0)) }, uniquingKeysWith: { first, _ in first })
            : [:]
        if !verticalMasters.isEmpty {
            let weights = factors.x
            var parameters = master.extra["customParameters"]?.array ?? []
            for (name, metric) in [("Ascender", \VerticalMetrics.ascent), ("Descender", \.descent), ("LineGap", \.lineGap)] {
                let interpolated = zip(masters, weights).reduce(0.0) { $0 + verticalMasters[$1.0.id]![keyPath: metric] * $1.1 }
                let value = VerticalMetrics.headerValue(name, in: instance.extra) ?? interpolated
                parameters.removeAll { ["vheaVert" + name, "vheaVertTypo" + name].contains($0.dict?["name"]?.text ?? "") && $0.dict?["disabled"]?.text != "1" }
                parameters.append(.dict(["name": .string("vheaVertTypo" + name), "value": .number(GlyphsFile.number(value))]))
            }
            master.extra["customParameters"] = .array(parameters)
        }
        let targetVertical = verticalMasters.isEmpty ? nil : VerticalMetrics(font: self, master: master)
        let origin = originMaster?.id
        var problems: [String] = []
        var font = FontDocument(familyName: familyName, unitsPerEm: unitsPerEm,
                                versionMajor: versionMajor, versionMinor: versionMinor,
                                masters: [master], glyphs: [])
        font.axes = axes
        font.extra = extra
        font.features = features
        font.classes = classes
        font.featurePrefixes = featurePrefixes
        let kerning = interpolatedKerning(weights: factors.x, direction: .leftToRight)
        if !kerning.isEmpty { font.kerning = ["instance": kerning] }
        for (key, direction) in [("kerningRTL", EditLineDirection.rightToLeft), ("kerningVertical", .topToBottom)]
        where extra[key] != nil {
            let pairs = interpolatedKerning(weights: direction == .topToBottom ? factors.y : factors.x, direction: direction)
            font.extra[key] = pairs.isEmpty ? nil : PlistValue(["instance": pairs])
        }
        font.glyphs = glyphs.filter { wanted?.contains($0.name) ?? true }.map { glyph in
            var layer: Layer
            do {
                layer = try source.interpolatedLayer(of: source.glyph(named: glyph.name)!, at: instance.axesValues,
                                                     verticalMasters: verticalMasters, targetVertical: targetVertical,
                                                     manual: factors.manual)
            } catch {
                problems.append(error.localizedDescription)
                layer = glyph.layers.first { $0.layerId == origin } ?? Layer(layerId: "instance")
                if let targetVertical, let defaults = verticalMasters[layer.layerId] {
                    let offset = layer.extra["vertOrigin"]?.text.flatMap(Double.init) ?? 0
                    layer.extra["vertOrigin"] = .number(GlyphsFile.number(targetVertical.origin - defaults.origin + offset))
                    if layer.extra["vertWidth"] == nil { layer.extra["vertWidth"] = .number(GlyphsFile.number(defaults.height)) }
                }
            }
            // Like fontmake's instances, keep the origin master's corner components.
            if let hints = glyph.layers.first(where: { $0.layerId == origin })?.extra["hints"] {
                layer.extra["hints"] = hints
            }
            layer.layerId = "instance"
            layer.name = nil
            var g = glyph
            g.layers = [layer]
            do {
                g.layers += try source.instanceColors(of: source.glyph(named: glyph.name)!, factors: factors)
            } catch {
                problems.append(error.localizedDescription)
            }
            return g
        }
        font.applyInstanceParameters(instance)
        return (font, problems)
    }
}

extension FontDocument {
    /// Glyph names a layer's corner component hints point to.
    static func cornerNames(_ layer: Layer) -> [String] {
        (layer.extra["hints"]?.array ?? []).compactMap(\.dict)
            .filter { ($0["type"]?.text ?? "").uppercased() == "CORNER" }.compactMap { $0["name"]?.text }
    }

    /// What an instance's export reads from its master: the instance's own keys
    /// and custom parameters, then the origin master's custom parameters, plus
    /// the italic angle interpolated like the other metrics.
    func instanceExportExtras(_ instance: Instance, factors: InstanceFactors) -> PlistExtras {
        var extras = instance.extra
        let own = instance.extra["customParameters"]?.array ?? []
        let names = Set(own.compactMap { $0.dict?["name"]?.text })
        let inherited = (originMaster?.extra["customParameters"]?.array ?? [])
            .filter { !names.contains($0.dict?["name"]?.text ?? "") }
        if !own.isEmpty || !inherited.isEmpty { extras["customParameters"] = .array(own + inherited) }
        // Without its own weight class, an instance gets its user-space weight (as fontmake does).
        if extras["weightClass"] == nil, let w = axes.firstIndex(where: { $0.tag == "wght" }),
           instance.axesValues.indices.contains(w), hasAxisLocation {
            let user = userLocation(axis: w, design: instance.axesValues[w])
            extras["weightClass"] = .number(String(Int(min(max(user, 1), 1000))))
        }
        let angle = zip(masters, factors.y).reduce(0.0) {
            $0 + ExportParameters(font: self, master: $1.0).italicAngle * $1.1
        }
        if angle != 0 { extras["italicAngle"] = .number(GlyphsFile.number(angle)) }
        // PostScript zones and horizontal stems use Y, vertical stems use X.
        func interpolated(_ perMaster: [[Double]], horizontal: (Int) -> Bool = { _ in true }) -> [Double]? {
            guard let n = perMaster.first?.count, n > 0, perMaster.allSatisfy({ $0.count == n }) else { return nil }
            return (0..<n).map { i in
                let weights = horizontal(i) ? factors.y : factors.x
                return zip(perMaster, weights).reduce(0.0) { $0 + $1.0[i] * $1.1 }
            }
        }
        if let zones = interpolated(masters.map { alignmentZones(of: $0).flatMap { [$0.position, $0.size] } }) {
            extras["alignmentZones"] = .array(stride(from: 0, to: zones.count - 1, by: 2).map {
                .string("{\(GlyphsFile.number(zones[$0])), \(GlyphsFile.number(zones[$0 + 1]))}")
            })
        }
        if !stems.isEmpty {
            let definitions = stems
            if let values = interpolated(masters.indices.map(stemValues(ofMaster:)), horizontal: { definitions[$0].horizontal }) {
                extras["stemValues"] = .array(values.map { .number(GlyphsFile.number($0)) })
            }
        } else {
            let stemLists = masters.map(stemValues(of:))
            if let h = interpolated(stemLists.map(\.horizontal)) { extras["horizontalStems"] = .array(h.map { .number(GlyphsFile.number($0)) }) }
            if let v = interpolated(stemLists.map(\.vertical), horizontal: { _ in false }) { extras["verticalStems"] = .array(v.map { .number(GlyphsFile.number($0)) }) }
        }
        return extras
    }
}

extension FontDocument {
    /// True when masters map design to user coordinates ("Axis Location").
    public var hasAxisLocation: Bool {
        masters.contains { m in (m.extra["customParameters"]?.array ?? []).contains { $0.dict?["name"]?.text == "Axis Location" } }
    }

    /// Design → user coordinate on one axis from the masters' "Axis Location"
    /// parameters (piecewise linear, clamped); the design value when there are none.
    public func userLocation(axis index: Int, design: Double) -> Double {
        let name = axes[index].name
        var pairs: [(design: Double, user: Double)] = []
        for master in masters where master.axesValues.indices.contains(index) {
            for param in master.extra["customParameters"]?.array ?? [] where param.dict?["name"]?.text == "Axis Location" {
                for entry in param.dict?["value"]?.array ?? [] where entry.dict?["Axis"]?.text == name {
                    if let user = entry.dict?["Location"]?.text.flatMap(Double.init) {
                        pairs.append((master.axesValues[index], user))
                    }
                }
            }
        }
        pairs.sort { $0.design < $1.design }
        guard let first = pairs.first, let last = pairs.last else { return design }
        if design <= first.design { return first.user }
        if design >= last.design { return last.user }
        for (a, b) in zip(pairs, pairs.dropFirst()) where design <= b.design {
            return b.design == a.design ? a.user : a.user + (design - a.design) / (b.design - a.design) * (b.user - a.user)
        }
        return design
    }
}

extension FontDocument {
    /// Rebuild a single glyph layer. The destination is never allowed to
    /// contribute to its own interpolation. Backup and color layers stay out.
    public func reinterpolatedLayer(of glyph: Glyph, layerID: String, metricsOnly: Bool) throws -> Layer {
        let inputs = sources(of: glyph)
        guard let target = inputs.first(where: { $0.layer.layerId == layerID }),
              target.location.count == axes.count, !axes.isEmpty else {
            throw InterpolationError.noSources(glyph.name)
        }
        let hasDrawing = inputs.contains { !$0.layer.paths.isEmpty || !$0.layer.components.isEmpty }
        let candidates = inputs.filter {
            $0.layer.layerId != layerID && $0.location.count == axes.count
                && (!hasDrawing || !$0.layer.paths.isEmpty || !$0.layer.components.isEmpty)
        }
        guard Set(candidates.map(\.location) + [target.location]).count == candidates.count + 1 else {
            throw InterpolationError.model(glyph.name, .duplicateLocations)
        }
        guard candidates.count >= 2 else {
            throw InterpolationError.incompatible(glyph.name, ["São necessárias duas outras camadas de origem com desenho."])
        }
        let layers: [Layer], weights: [Double]
        // Prefer neighbors along the same axis, even in a multi-axis family.
        // With an end master, use the two closest sources for extrapolation.
        let aligned = axes.indices.compactMap { axis -> (Int, [(layer: Layer, location: [Double])])? in
            let matches = candidates.filter { source in
                axes.indices.allSatisfy { $0 == axis || source.location[$0] == target.location[$0] }
            }
            return matches.count >= 2 ? (axis, matches) : nil
        }
        if let (axis, row) = aligned.first {
            let sorted = row.sorted { $0.location[axis] < $1.location[axis] }
            let value = target.location[axis]
            let upper = sorted.firstIndex { $0.location[axis] > value } ?? sorted.count
            let i = max(0, min(upper - 1, sorted.count - 2))
            let a = sorted[i], b = sorted[i + 1]
            let delta = b.location[axis] - a.location[axis]
            let t = (value - a.location[axis]) / delta
            layers = [a.layer, b.layer]
            weights = [1 - t, t]
        } else {
            let origin = candidates.first { $0.layer.layerId == originMaster?.id } ?? candidates[0]
            let bounds = axisBounds
            func normalized(_ values: [Double]) -> [Double] {
                axes.indices.map { i in
                    normalizeValue(values[i], min: bounds[i].min, default: origin.location[i], max: bounds[i].max)
                }
            }
            let model = try VariationModel(locations: candidates.map { normalized($0.location) })
            layers = candidates.map(\.layer)
            weights = model.masterScalars(at: normalized(target.location))
        }

        var result = target.layer
        if metricsOnly {
            // Spacing does not require compatible outlines. Preserve the
            // destination's drawing and move it by its new left bearing.
            let metrics = layers.map { sidebearings(of: $0) }
            func blend(_ values: [Double]) -> Double {
                zip(weights, values).reduce(0) { $0 + $1.0 * $1.1 }
            }
            if let bounds = outlineBounds(of: result) {
                let left = blend(metrics.map(\.left)), right = blend(metrics.map(\.right))
                let dx = left - bounds.minX
                for p in result.paths.indices {
                    for n in result.paths[p].nodes.indices { result.paths[p].nodes[n].x += dx }
                }
                for i in result.components.indices where result.components[i].transform.count == 6 {
                    result.components[i].transform[4] += dx
                }
                for i in result.anchors.indices { result.anchors[i].x += dx }
                result.width = left + bounds.maxX - bounds.minX + right
            } else {
                result.width = blend(layers.map(\.width))
            }
        } else {
            let mixed = try Self.mixLayers(layers, glyphName: glyph.name, xWeights: weights, yWeights: weights)
            result.paths = mixed.paths
            result.components = mixed.components
            result.anchors = mixed.anchors
            result.shapeOrder = mixed.validShapeOrder
            result.width = mixed.width
            result.keepCornerHints(after: target.layer)
        }
        guard result.width.isFinite, result.width >= 0 else {
            throw InterpolationError.incompatible(glyph.name, ["A posição escolhida produz uma largura inválida."])
        }
        return result
    }
}
