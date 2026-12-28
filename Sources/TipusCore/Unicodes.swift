import Foundation

extension Glyph {
    /// Every code point of the glyph, the first one being `unicode`. Glyphs
    /// files with several keep them in the glyph's `unicode` array.
    public var unicodes: [UInt32] {
        get {
            guard let first = unicode else { return [] }
            let all = extra["unicode"]?.array?.compactMap { $0.text.flatMap { UInt32($0) } } ?? []
            return all.first == first && all.count > 1 ? all : [first]
        }
        set {
            var seen = Set<UInt32>()
            let codes = newValue.filter { seen.insert($0).inserted }
            unicode = codes.first
            extra["unicode"] = codes.count > 1 ? .array(codes.map { .number(String($0)) }) : nil
        }
    }
}
