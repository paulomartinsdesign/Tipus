// Ported to Swift from fontTools.varLib.featureVars (overlayFeatureVariations,
// overlayBox, cleanupBox), fontTools 4.60.2.
//
// Copyright (c) 2017 Just van Rossum
// Licensed under the MIT License (LICENSES/fontTools-MIT.txt).
//
// Modified: boxes are ordered arrays instead of dicts; substitutions are lists
// of (glyph, replacement) pairs.

import Foundation

/// An orthogonal region of the design space: axis → (minimum, maximum), in
/// insertion order. Axes left out span the whole axis.
public struct VariationBox: Hashable, Sendable {
    public var ranges: [Range]

    public struct Range: Hashable, Sendable {
        public var axis: String
        public var min: Double
        public var max: Double

        public init(axis: String, min: Double, max: Double) {
            self.axis = axis
            self.min = min
            self.max = max
        }
    }

    public init(_ ranges: [Range] = []) { self.ranges = ranges }

    subscript(_ axis: String) -> (Double, Double)? {
        ranges.first { $0.axis == axis }.map { ($0.min, $0.max) }
    }

    mutating func set(_ axis: String, _ value: (Double, Double)) {
        if let i = ranges.firstIndex(where: { $0.axis == axis }) {
            ranges[i].min = value.0
            ranges[i].max = value.1
        } else {
            ranges.append(Range(axis: axis, min: value.0, max: value.1))
        }
    }

    /// Order-independent identity (a Python hashdict).
    var key: [Range] { ranges.sorted { ($0.axis, $0.min, $0.max) < ($1.axis, $1.min, $1.max) } }

    func cleaned() -> VariationBox {
        VariationBox(ranges.filter { !($0.min == -1 && $0.max == 1) })
    }
}

public typealias Substitutions = [(String, String)]

/// `FeatureVariations.overlay` for tests.
public enum FeatureVariationsProbe {
    public static func overlay(_ input: [(region: [VariationBox], subs: Substitutions)]) -> [(box: VariationBox, subs: [Substitutions])] {
        FeatureVariations.overlay(input)
    }
}

enum FeatureVariations {

    /// Overlaps of distinct boxes become rules of their own, rules with the same
    /// box merge, and more specific rules come first.
    static func overlay(_ input: [(region: [VariationBox], subs: Substitutions)]) -> [(box: VariationBox, subs: [Substitutions])] {
        func subsKey(_ s: Substitutions) -> [String] { s.map { "\($0.0)\u{1}\($0.1)" }.sorted() }
        // Same substitutions: one rule with the regions joined.
        var bySubs: [(key: [String], region: [VariationBox], subs: Substitutions)] = []
        for (region, subs) in input {
            let k = subsKey(subs)
            if let i = bySubs.firstIndex(where: { $0.key == k }) { bySubs[i].region += region }
            else { bySubs.append((k, region, subs)) }
        }
        // Same region: substitutions merged, earlier entries winning.
        var byRegion: [(key: [[VariationBox.Range]], region: [VariationBox], subs: [String: String], order: [String])] = []
        for (_, region, subs) in bySubs.reversed() {
            let boxes = region.map { $0.cleaned() }.sorted { $0.key.lexicographicallyPrecedes($1.key) { ($0.axis, $0.min, $0.max) < ($1.axis, $1.min, $1.max) } }
            let k = boxes.map(\.key)
            if let i = byRegion.firstIndex(where: { $0.key == k }) {
                for (a, b) in subs {
                    if byRegion[i].subs[a] == nil { byRegion[i].order.append(a) }
                    byRegion[i].subs[a] = b
                }
            } else {
                byRegion.append((k, boxes, Dictionary(subs, uniquingKeysWith: { _, b in b }), subs.map(\.0)))
            }
        }
        let rules: [(region: [VariationBox], subs: Substitutions)] = byRegion.reversed().map { r in
            (r.region, r.order.map { ($0, r.subs[$0]!) })
        }

        // Overlay: each box's rank is the bit set of the rules covering it.
        var boxMap: [(box: VariationBox, rank: Int)] = [(VariationBox(), 0)]
        func add(_ map: inout [(box: VariationBox, rank: Int)], _ box: VariationBox, _ rank: Int) {
            if let i = map.firstIndex(where: { $0.box.key == box.key }) { map[i].rank |= rank } else { map.append((box, rank)) }
        }
        for (i, rule) in rules.enumerated() {
            var newMap: [(box: VariationBox, rank: Int)] = [(VariationBox(), 0)]
            let currRank = 1 << i
            for (box, rank) in boxMap {
                for currBox in rule.region {
                    let (intersection, remainder) = overlayBox(currBox, box)
                    if let intersection { add(&newMap, intersection, rank | currRank) }
                    if let remainder { add(&newMap, remainder, rank) }
                }
            }
            boxMap = newMap
        }
        // Stable sort by number of contributing rules, most first.
        let sorted = boxMap.enumerated().sorted { a, b in
            let (ca, cb) = (a.element.rank.nonzeroBitCount, b.element.rank.nonzeroBitCount)
            return ca != cb ? ca > cb : a.offset < b.offset
        }.map(\.element)
        return sorted.filter { $0.rank != 0 }.map { item in
            (item.box, rules.indices.filter { item.rank & (1 << $0) != 0 }.map { rules[$0].subs })
        }
    }

    /// `top` laid over `bot`: their intersection (nil when they don't meet) and
    /// a box containing the rest of `bot` (nil when nothing is left).
    static func overlayBox(_ top: VariationBox, _ bot: VariationBox) -> (VariationBox?, VariationBox?) {
        var intersection = top
        for r in bot.ranges { intersection.set(r.axis, (r.min, r.max)) }
        for r in top.ranges {
            guard let (min2, max2) = bot[r.axis] else { continue }
            let lo = Swift.max(r.min, min2), hi = Swift.min(r.max, max2)
            if !(lo < hi) { return (nil, bot) }
            intersection.set(r.axis, (lo, hi))
        }
        var remainder = bot
        var extruding = false, fullyInside = true
        if top.ranges.contains(where: { bot[$0.axis] == nil }) {
            extruding = true
            fullyInside = false
        }
        for r in bot.ranges {
            guard top[r.axis] != nil, let (min1, max1) = intersection[r.axis] else { continue }
            let (min2, max2) = (r.min, r.max)
            if min1 <= min2 && max2 <= max1 { continue }
            if extruding { return (intersection, bot) }
            extruding = true
            fullyInside = false
            if min1 <= min2 {
                remainder.set(r.axis, (Swift.max(max1, min2), max2))
            } else if max2 <= max1 {
                remainder.set(r.axis, (min2, Swift.min(min1, max2)))
            } else {
                return (intersection, bot)
            }
        }
        return fullyInside ? (intersection, nil) : (intersection, remainder)
    }
}
