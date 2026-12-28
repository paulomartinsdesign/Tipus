import Foundation

/// Explicit instance factors are keyed by master ID. A scalar applies to
/// both dimensions, a pair can interpolate horizontal and vertical geometry
/// independently. Only a manual instance opts in to using these values.
struct InstanceFactors {
    struct Pair {
        var x: Double
        var y: Double
    }
    let x: [Double]
    let y: [Double]
    let manual: [String: Pair]?

    init(font: FontDocument, instance: Instance) throws {
        guard instance.usesManualInterpolation, let table = instance.extra["instanceInterpolations"]?.dict else {
            x = try font.masterWeights(at: instance.axesValues)
            y = x
            manual = nil
            return
        }
        var values: [String: Pair] = [:]
        for master in font.masters {
            guard let entry = table[master.id] else { continue }
            let raw = GlyphsFile.legacyPair(entry)
            let pair: Pair
            if let v = raw.text.flatMap(Double.init), v.isFinite {
                pair = Pair(x: v, y: v)
            } else if let xy = raw.array, xy.count == 2,
                      let a = xy[0].text.flatMap(Double.init), let b = xy[1].text.flatMap(Double.init),
                      a.isFinite && b.isFinite {
                pair = Pair(x: a, y: b)
            } else {
                throw InterpolationError.invalidFactors(instance.name)
            }
            if pair.x != 0 || pair.y != 0 { values[master.id] = pair }
        }
        guard !values.isEmpty else { throw InterpolationError.invalidFactors(instance.name) }
        x = font.masters.map { values[$0.id]?.x ?? 0 }
        y = font.masters.map { values[$0.id]?.y ?? 0 }
        manual = values
    }
}

extension Instance {
    var usesManualInterpolation: Bool {
        extra["manualInterpolation"]?.text == "1" && extra["instanceInterpolations"]?.dict?.isEmpty == false
    }
}
