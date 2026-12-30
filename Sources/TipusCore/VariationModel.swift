// Ported from fontTools.varLib.models (fontTools 4.67.0, MIT License,
// Copyright (c) 2017 Just van Rossum). See THIRD_PARTY.md.
// Modified: locations are keyed by axis index, extrapolation is not ported.

import Foundation

public enum VariationModelError: Error, LocalizedError, Equatable {
    case duplicateLocations
    case noBaseMaster

    public var errorDescription: String? {
        switch self {
        case .duplicateLocations: return "Duas mestras ocupam a mesma posição nos eixos."
        case .noBaseMaster: return "Nenhuma mestra ocupa a posição padrão dos eixos."
        }
    }
}

/// Maps a design value to -1...1 around `default` (no extrapolation).
public func normalizeValue(_ v: Double, min lower: Double, default: Double, max upper: Double) -> Double {
    let v = Swift.max(Swift.min(v, upper), lower)
    if v == `default` || lower == upper { return 0 }
    if (v < `default` && lower != `default`) || (v > `default` && upper == `default`) {
        return (v - `default`) / (`default` - lower)
    }
    return (v - `default`) / (upper - `default`)
}

/// Piecewise-linear interpolation model over normalized master locations,
/// the one OpenType variations and ufo2ft's instantiator use.
public struct VariationModel {
    typealias Location = [Int: Double]
    typealias Support = [Int: (lower: Double, peak: Double, upper: Double)]

    let origLocations: [Location]
    let locations: [Location]
    let mapping: [Int]
    let supports: [Support]
    let deltaWeights: [[Int: Double]]

    /// `locations`: one normalized location per master (one value per axis).
    public init(locations: [[Double]]) throws {
        let locs: [Location] = locations.map { loc in
            var d: Location = [:]
            for (axis, v) in loc.enumerated() where v != 0 { d[axis] = v }
            return d
        }
        guard Set(locs.map { $0.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" } }).count == locs.count else {
            throw VariationModelError.duplicateLocations
        }
        guard locs.contains(where: \.isEmpty) else { throw VariationModelError.noBaseMaster }
        origLocations = locs

        // Masters lying on a single axis, per axis.
        var axisPoints: [Int: Set<Double>] = [:]
        for loc in locs where loc.count == 1 {
            let (axis, value) = loc.first!
            axisPoints[axis, default: [0]].insert(value)
        }
        func key(_ loc: Location) -> [Double] {
            let axes = loc.keys.sorted()
            let onPoint = axes.filter { axisPoints[$0]?.contains(loc[$0]!) ?? false }.count
            let sign = axes.map { axis -> Double in loc[axis]! < 0 ? -1 : 1 }
            // Same order as fontTools: rank, on-point axes, axes, signs, magnitudes.
            return [Double(loc.count), Double(-onPoint)] + axes.map(Double.init) + sign + axes.map { abs(loc[$0]!) }
        }
        let sorted = locs.sorted { key($0).lexicographicallyPrecedes(key($1)) }
        self.locations = sorted
        mapping = locs.map { l in sorted.firstIndex(of: l)! }

        // Supports: the region each master influences.
        var regions: [Support] = sorted.map { loc in
            var region: Support = [:]
            for (axis, v) in loc { region[axis] = v > 0 ? (0, v, 1) : (-1, v, 0) }
            return region
        }
        for i in regions.indices {
            var region = regions[i]
            let axes = Set(region.keys)
            for prev in regions[..<i] where Set(prev.keys) == axes {
                let relevant = region.allSatisfy { axis, r in
                    prev[axis]!.peak == r.peak || (r.lower < prev[axis]!.peak && prev[axis]!.peak < r.upper)
                }
                guard relevant else { continue }
                var bestAxes: Support = [:]
                var bestRatio = -1.0
                for axis in prev.keys {
                    let val = prev[axis]!.peak
                    let (lower, locV, upper) = region[axis]!
                    var newLower = lower, newUpper = upper
                    let ratio: Double
                    if val < locV {
                        newLower = val
                        ratio = (val - locV) / (lower - locV)
                    } else if locV < val {
                        newUpper = val
                        ratio = (val - locV) / (upper - locV)
                    } else {
                        continue
                    }
                    if ratio > bestRatio { bestAxes = [:]; bestRatio = ratio }
                    if ratio == bestRatio { bestAxes[axis] = (newLower, locV, newUpper) }
                }
                for (axis, triple) in bestAxes { region[axis] = triple }
            }
            regions[i] = region
        }
        supports = regions
        deltaWeights = sorted.indices.map { i in
            var weights: [Int: Double] = [:]
            for j in 0..<i {
                let s = VariationModel.supportScalar(sorted[i], regions[j])
                if s != 0 { weights[j] = s }
            }
            return weights
        }
    }

    static func supportScalar(_ location: Location, _ support: Support) -> Double {
        var scalar = 1.0
        for (axis, s) in support {
            if s.peak == 0 || s.lower > s.peak || s.peak > s.upper { continue }
            if s.lower < 0 && s.upper > 0 { continue }
            let v = location[axis] ?? 0
            if v == s.peak { continue }
            if v <= s.lower || s.upper <= v { return 0 }
            scalar *= v < s.peak ? (v - s.lower) / (s.peak - s.lower) : (v - s.upper) / (s.peak - s.upper)
        }
        return scalar
    }

    /// Weight of each master (in the order given to `init`) at a normalized location.
    public func masterScalars(at location: [Double]) -> [Double] {
        var loc: Location = [:]
        for (axis, v) in location.enumerated() where v != 0 { loc[axis] = v }
        var out = supports.map { VariationModel.supportScalar(loc, $0) }
        for i in deltaWeights.indices.reversed() {
            for (j, weight) in deltaWeights[i] { out[j] -= out[i] * weight }
        }
        return mapping.map { out[$0] }
    }
}
