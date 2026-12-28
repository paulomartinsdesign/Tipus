import Foundation

// User ↔ design coordinates of the axes, from the font's "Axis Mappings" or the
// masters' "Axis Location" parameters, as glyphsLib writes them into a
// DesignSpace (`<map>` elements, axis range in user coordinates). Without these
// parameters the instances' weight and width classes give the map. The rules
// are glyphsLib's (builder/axes.py, Apache-2.0), reimplemented.

public struct AxisMap: Equatable, Sendable {
    /// (user, design) points, sorted by user value.
    public var points: [(user: Double, design: Double)]
    public var minimum: Double
    public var defaultValue: Double
    public var maximum: Double

    public static func == (a: AxisMap, b: AxisMap) -> Bool {
        a.points.map(\.user) == b.points.map(\.user) && a.points.map(\.design) == b.points.map(\.design)
            && a.minimum == b.minimum && a.defaultValue == b.defaultValue && a.maximum == b.maximum
    }
}

extension FontDocument {

    static func parameter(_ extra: PlistExtras, _ name: String) -> PlistValue? {
        (extra["customParameters"]?.array ?? []).first {
            $0.dict?["name"]?.text == name && $0.dict?["disabled"]?.text != "1"
        }?.dict?["value"]
    }

    /// A master's or instance's "Axis Location" value on one axis.
    static func axisLocation(_ extra: PlistExtras, axis: String) -> Double? {
        parameter(extra, "Axis Location")?.array?.first { $0.dict?["Axis"]?.text == axis }?
            .dict?["Location"]?.text.flatMap(Double.init)
    }

    /// fontTools' piecewiseLinearMap: linear between points, shifted beyond them.
    static func piecewise(_ v: Double, _ mapping: [(Double, Double)]) -> Double {
        let points = mapping.sorted { $0.0 < $1.0 }
        guard let first = points.first, let last = points.last else { return v }
        if let exact = points.first(where: { $0.0 == v }) { return exact.1 }
        if v < first.0 { return v + first.1 - first.0 }
        if v > last.0 { return v + last.1 - last.0 }
        for (a, b) in zip(points, points.dropFirst()) where v < b.0 {
            return a.1 + (b.1 - a.1) * (v - a.0) / (b.0 - a.0)
        }
        return v
    }

    /// The user → design map of axis `index`, or nil when user and design
    /// coordinates are the same.
    public func axisMap(_ index: Int) -> AxisMap? {
        guard axes.indices.contains(index), !masters.isEmpty else { return nil }
        let axis = axes[index]
        func design(_ values: [Double]) -> Double { values.indices.contains(index) ? values[index] : 0 }
        let regularDesign = design((originMaster ?? masters[0]).axesValues)
        var mapping: [Double: Double] = [:]
        let regularUser: Double
        if let custom = Self.parameter(extra, "Axis Mappings")?.dict {
            guard let table = custom[axis.tag]?.dict else { return nil }
            for (key, value) in table {
                if let user = Double(key), let d = value.text.flatMap(Double.init) { mapping[user] = d }
            }
            regularUser = Self.piecewise(regularDesign, mapping.map { ($0.value, $0.key) })
        } else if masters.allSatisfy({ Self.parameter($0.extra, "Axis Location") != nil }) {
            for master in masters {
                let d = design(master.axesValues)
                mapping[Self.axisLocation(master.extra, axis: axis.name) ?? d] = d
            }
            for instance in instances where instance.active && instance.extra["type"]?.text != "variable" {
                if let user = Self.axisLocation(instance.extra, axis: axis.name) { mapping[user] = design(instance.axesValues) }
            }
            // Only the stretch between the first and last masters.
            let locs = masters.map { design($0.axesValues) }
            let (first, last) = (locs.min()!, locs.max()!)
            let full = mapping
            mapping = mapping.filter { (first...last).contains($0.value) }
            if mapping.count != full.count {
                for d in [first, last] where !mapping.values.contains(d) {
                    mapping[Self.fixed(Self.piecewise(d, full.map { ($0.value, $0.key) }))] = d
                }
            }
            let origin = originMaster ?? masters[0]
            regularUser = Self.axisLocation(origin.extra, axis: axis.name) ?? regularDesign
        } else {
            // Without parameters: the instances' user locations (weight/width classes).
            var instanceMap: [Double: Double] = [:]
            for instance in instances where instance.active && instance.extra["type"]?.text != "variable" {
                instanceMap[instanceUserLocation(instance, axis: axis, design: design(instance.axesValues))] = design(instance.axesValues)
            }
            guard !instanceMap.isEmpty, !instanceMap.allSatisfy({ $0.key == $0.value }) else { return nil }
            let locs = masters.map { design($0.axesValues) }
            let (first, last) = (locs.min()!, locs.max()!)
            if !(instanceMap.values.min()! <= first && last <= instanceMap.values.max()!) {
                guard let extended = Self.extend(instanceMap, first: first, last: last, tag: axis.tag) else { return nil }
                instanceMap = extended
            }
            mapping = instanceMap.filter { (first...last).contains($0.value) }
            if mapping.count != instanceMap.count {
                for d in [first, last] where !mapping.values.contains(d) {
                    mapping[Self.fixed(Self.piecewise(d, instanceMap.map { ($0.value, $0.key) }))] = d
                }
            }
            if !mapping.values.contains(regularDesign) {
                mapping[Self.fixed(Self.piecewise(regularDesign, mapping.map { ($0.value, $0.key) }))] = regularDesign
            }
            regularUser = Self.piecewise(regularDesign, mapping.map { ($0.value, $0.key) })
        }
        guard !mapping.isEmpty, !mapping.allSatisfy({ $0.key == $0.value }) else { return nil }
        let points = mapping.sorted { $0.key < $1.key }.map { (user: $0.key, design: $0.value) }
        let minimum = points.first!.user, maximum = points.last!.user
        return AxisMap(points: points, minimum: minimum, defaultValue: min(maximum, max(minimum, regularUser)),
                       maximum: maximum)
    }

    /// Whether axis `index` goes into a DesignSpace, as glyphsLib decides
    /// (builder/axes.py): never when "Axis Mappings" exists without its tag;
    /// otherwise when it was asked for (axes other than the default Weight and
    /// Width, or an "Axis Mappings" parameter), spans a range, sits away from
    /// its default user location (400 wght, 100 wdth, else 0) or has a map.
    public func designspaceIncludesAxis(_ index: Int) -> Bool {
        guard axes.indices.contains(index) else { return false }
        let axis = axes[index]
        let custom = Self.parameter(extra, "Axis Mappings")?.dict
        if let custom, custom[axis.tag] == nil { return false }
        let defaultAxes = axes.count == 2 && axes[0].name == "Weight" && axes[0].tag == "wght"
            && axes[1].name == "Width" && axes[1].tag == "wdth" && !axes.contains(where: \.hidden)
        let wanted = sourceFormatVersion > 2 ? !defaultAxes || custom != nil
            : (Self.parameter(extra, "Axes") != nil && !defaultAxes) || custom != nil
        let map = axisMap(index)
        let bounds = axisBounds.indices.contains(index) ? axisBounds[index] : (min: 0.0, default: 0.0, max: 0.0)
        let (lo, hi) = map.map { ($0.minimum, $0.maximum) } ?? (bounds.min, bounds.max)
        let defaultUser: Double = axis.tag == "wght" ? 400 : axis.tag == "wdth" ? 100 : 0
        return wanted || lo < hi || lo != defaultUser || map != nil
    }

    /// Rounded to 16.16 like fvar coordinates.
    static func fixed(_ v: Double) -> Double { (v * 65536).rounded() / 65536 }

    /// An instance's user location on an axis: weight class for wght, width
    /// class (as a percentage) for wdth, else the design location; "Axis
    /// Location" wins over both.
    func instanceUserLocation(_ instance: Instance, axis: Axis, design: Double) -> Double {
        let widths: [Int: Double] = [1: 50, 2: 62.5, 3: 75, 4: 87.5, 5: 100, 6: 112.5, 7: 125, 8: 150, 9: 200]
        var user = design
        if axis.tag == "wght" {
            let key = instance.extra["weightClass"]?.text ?? "400"
            user = Double(Int(key) ?? ExportInfo.weightClass(for: key))
            if let param = Self.parameter(instance.extra, "weightClass")?.text.flatMap(Double.init) { user = param.rounded(.towardZero) }
        } else if axis.tag == "wdth" {
            let key = instance.extra["widthClass"]?.text ?? "5"
            user = widths[Int(key) ?? ExportInfo.widthClass(for: key)] ?? 100
            if let param = Self.parameter(instance.extra, "widthClass")?.text.flatMap(Int.init), let w = widths[param] { user = w }
        }
        return Self.axisLocation(instance.extra, axis: axis.name) ?? user
    }

    /// The instances' map continued out to the first and last masters along its
    /// end segments; nil when that is not a sensible guess.
    static func extend(_ mapping: [Double: Double], first: Double, last: Double, tag: String) -> [Double: Double]? {
        let points = mapping.map { (d: $0.value, u: $0.key) }.sorted { ($0.d, $0.u) < ($1.d, $1.u) }
        guard points.count >= 2, points.contains(where: { (first...last).contains($0.d) }) else { return nil }
        var extended = mapping
        for d in [first, last] {
            let (a, b): ((d: Double, u: Double), (d: Double, u: Double))
            if d < points[0].d { (a, b) = (points[0], points[1]) }
            else if d > points[points.count - 1].d { (a, b) = (points[points.count - 2], points[points.count - 1]) }
            else { continue }
            guard a.d < b.d, a.u != b.u else { return nil }
            let user = fixed(a.u + (d - a.d) * (b.u - a.u) / (b.d - a.d))
            if tag == "wght" && !(1...1000).contains(user) { return nil }
            if tag == "wdth" && user <= 0 { return nil }
            extended[user] = d
        }
        return extended
    }
}

extension FontDocument {
    /// The font's "Axis Mappings" parameter for one axis tag, user → design
    /// (nil when the parameter does not map that axis).
    public func axisMappings(tag: String) -> [(user: Double, design: Double)]? {
        guard let table = Self.parameter(extra, "Axis Mappings")?.dict?[tag]?.dict else { return nil }
        return table.compactMap { key, value in
            guard let user = Double(key), let design = value.text.flatMap(Double.init) else { return nil }
            return (user, design)
        }
        .sorted { $0.user < $1.user }
    }

    /// Sets the font's "Axis Mappings" (axis tag → user/design pairs). Tags
    /// with no pairs are left out; with none at all the parameter goes, and the
    /// map comes from "Axis Location" or the instances again.
    public mutating func setAxisMappings(_ mappings: [String: [(user: Double, design: Double)]]) {
        var params = extra["customParameters"]?.array ?? []
        params.removeAll { $0.dict?["name"]?.text == "Axis Mappings" }
        let table = mappings.filter { !$0.value.isEmpty }.mapValues { pairs -> PlistValue in
            .dict(Dictionary(pairs.map { (GlyphsFile.number($0.user), PlistValue.number(GlyphsFile.number($0.design))) },
                             uniquingKeysWith: { _, last in last }))
        }
        if !table.isEmpty { params.append(.dict(["name": .string("Axis Mappings"), "value": .dict(table)])) }
        extra["customParameters"] = params.isEmpty ? nil : .array(params)
    }

    /// "user=design" pairs from text such as "100=17, 400=80 700=150".
    public static func parseAxisPairs(_ text: String) -> [(user: Double, design: Double)]? {
        var pairs: [(user: Double, design: Double)] = []
        for item in text.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == " " || $0 == "\n" }) {
            let parts = item.split(separator: "=").map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".") }
            guard parts.count == 2, let user = Double(parts[0]), let design = Double(parts[1]) else { return nil }
            pairs.removeAll { $0.user == user }
            pairs.append((user, design))
        }
        return pairs.sorted { $0.user < $1.user }
    }
}
