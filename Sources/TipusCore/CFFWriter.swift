import Foundation

/// Encodes a `CFF ` table (Compact Font Format 1.0, Adobe Technical Note
/// #5176) with Type 2 charstrings (Technical Note #5177): one font, no
/// subroutines, standard encoding, charset format 0.
enum CFFWriter {

    /// A stem hint as Type 2 declares it: `y dy` (or `x dx`). Edge (ghost)
    /// hints use dy = −20 (top/right edge at `y`) or −21 (bottom/left edge
    /// at `y + dy`).
    struct Stem: Hashable {
        var position: Int
        var width: Int

        /// The span the hint covers, low to high.
        var low: Int { min(position, position + width) }
        var high: Int { max(position, position + width) }
    }

    /// The Private DICT values written (zones and stems already rounded).
    struct PrivateValues {
        var blueValues: [Int] = []
        var otherBlues: [Int] = []
        var blueScale: Double = 0.039625
        var blueShift = 7
        var blueFuzz = 0
        var stemSnapH: [Int] = []
        var stemSnapV: [Int] = []
        var defaultWidthX = 0
        var nominalWidthX = 0
    }

    /// The Top DICT strings and numbers.
    struct TopValues {
        var fontName: String
        var version: String
        var notice: String
        var copyright: String
        var fullName: String
        var familyName: String
        var isFixedPitch = false
        var italicAngle = 0.0
        var underlinePosition = -100
        var underlineThickness = 50
        var unitsPerEm = 1000
        var bbox = (0, 0, 0, 0)
    }

    // MARK: - Table

    static func table(top: TopValues, glyphNames: [String], charStrings: [[UInt8]], privateValues: PrivateValues) -> Data {
        var strings: [String] = []
        func sid(_ s: String) -> Int {
            if let i = CFFStandardStrings.sid[s] { return i }
            if let i = strings.firstIndex(of: s) { return 391 + i }
            strings.append(s)
            return 391 + strings.count - 1
        }

        var privateDict = Dict()
        if !privateValues.blueValues.isEmpty || !privateValues.otherBlues.isEmpty {
            if !privateValues.blueValues.isEmpty { privateDict.deltas(privateValues.blueValues, op: 6) }
            if !privateValues.otherBlues.isEmpty { privateDict.deltas(privateValues.otherBlues, op: 7) }
            privateDict.real(privateValues.blueScale); privateDict.op(1209)
            privateDict.int(privateValues.blueShift); privateDict.op(1210)
            privateDict.int(privateValues.blueFuzz); privateDict.op(1211)
        }
        if !privateValues.stemSnapH.isEmpty && !privateValues.stemSnapV.isEmpty {
            privateDict.int(privateValues.stemSnapH[0]); privateDict.op(10)
            privateDict.int(privateValues.stemSnapV[0]); privateDict.op(11)
            privateDict.deltas(privateValues.stemSnapH.sorted(), op: 1212)
            privateDict.deltas(privateValues.stemSnapV.sorted(), op: 1213)
        }
        if privateValues.defaultWidthX != 0 { privateDict.int(privateValues.defaultWidthX); privateDict.op(20) }
        if privateValues.nominalWidthX != 0 { privateDict.int(privateValues.nominalWidthX); privateDict.op(21) }

        let charset: Data = {
            var d = Data([0])
            for name in glyphNames.dropFirst() { d.u16(UInt16(clamping: sid(name))) }
            return d
        }()

        func topDict(charsetOffset: Int, charStringsOffset: Int, privateOffset: Int) -> Data {
            var d = Dict()
            d.int(sid(top.version)); d.op(0)
            if !top.notice.isEmpty { d.int(sid(top.notice)); d.op(1) }
            if !top.copyright.isEmpty { d.int(sid(top.copyright)); d.op(1200) }
            d.int(sid(top.fullName)); d.op(2)
            d.int(sid(top.familyName)); d.op(3)
            if top.isFixedPitch { d.int(1); d.op(1201) }
            if top.italicAngle != 0 { d.real(top.italicAngle); d.op(1202) }
            d.int(top.underlinePosition); d.op(1203)
            d.int(top.underlineThickness); d.op(1204)
            if top.unitsPerEm != 1000 {
                let s = 1 / Double(top.unitsPerEm)
                for v in [s, 0, 0, s, 0, 0] { v == 0 ? d.int(0) : d.real(v) }
                d.op(1207)
            }
            for v in [top.bbox.0, top.bbox.1, top.bbox.2, top.bbox.3] { d.int(v) }
            d.op(5)
            d.int32(charsetOffset); d.op(15)
            d.int32(charStringsOffset); d.op(17)
            d.int32(privateDict.bytes.count); d.int32(privateOffset); d.op(18)
            return Data(d.bytes)
        }

        let nameIndex = index([Array(top.fontName.utf8)])
        // Offsets are written in a fixed 5-byte form, so the Top DICT keeps its
        // size; strings are collected on the first pass.
        let sizing = topDict(charsetOffset: 0, charStringsOffset: 0, privateOffset: 0)
        let topIndexSize = index([Array(sizing)]).count
        let stringIndex = index(strings.map { Array($0.utf8) })
        let globalSubrs = index([])
        let charStringIndex = index(charStrings)

        let charsetOffset = 4 + nameIndex.count + topIndexSize + stringIndex.count + globalSubrs.count
        let charStringsOffset = charsetOffset + charset.count
        let privateOffset = charStringsOffset + charStringIndex.count
        let topIndex = index([Array(topDict(charsetOffset: charsetOffset, charStringsOffset: charStringsOffset,
                                            privateOffset: privateOffset))])

        var data = Data([1, 0, 4, 4])
        data.append(nameIndex)
        data.append(topIndex)
        data.append(stringIndex)
        data.append(globalSubrs)
        data.append(charset)
        data.append(charStringIndex)
        data.append(contentsOf: privateDict.bytes)
        return data
    }

    /// A CFF INDEX: count, offset size, 1-based offsets, data.
    static func index(_ items: [[UInt8]]) -> Data {
        var d = Data()
        d.u16(UInt16(items.count))
        guard !items.isEmpty else { return d }
        let total = items.reduce(0) { $0 + $1.count } + 1
        let offSize = total <= 0xFF ? 1 : total <= 0xFFFF ? 2 : total <= 0xFFFFFF ? 3 : 4
        d.append(UInt8(offSize))
        var offset = 1
        func put(_ v: Int) { for shift in stride(from: (offSize - 1) * 8, through: 0, by: -8) { d.append(UInt8((v >> shift) & 0xFF)) } }
        put(offset)
        for item in items { offset += item.count; put(offset) }
        for item in items { d.append(contentsOf: item) }
        return d
    }

    /// DICT data: operands before their operator (12 x written as 1200 + x).
    struct Dict {
        var bytes: [UInt8] = []

        mutating func int(_ v: Int) {
            switch v {
            case -107...107: bytes.append(UInt8(v + 139))
            case 108...1131: let w = v - 108; bytes += [UInt8((w >> 8) + 247), UInt8(w & 0xFF)]
            case -1131 ... -108: let w = -v - 108; bytes += [UInt8((w >> 8) + 251), UInt8(w & 0xFF)]
            case -32768...32767: bytes += [28, UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)]
            default: int32(v)
            }
        }

        mutating func int32(_ v: Int) {
            let u = UInt32(bitPattern: Int32(clamping: v))
            bytes += [29, UInt8(u >> 24), UInt8((u >> 16) & 0xFF), UInt8((u >> 8) & 0xFF), UInt8(u & 0xFF)]
        }

        /// A real number in nibbles (digits, ".", "-"), rounded to 8 decimals as fontTools stores them.
        mutating func real(_ v: Double) {
            if v == v.rounded() && abs(v) < 1e9 { return int(Int(v)) }
            var text = String(format: "%.8f", v)
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasPrefix("0.") { text.removeFirst() } else if text.hasPrefix("-0.") { text = "-" + text.dropFirst(2) }
            var nibbles: [UInt8] = text.map { c in c == "." ? 0xA : c == "-" ? 0xE : UInt8(String(c))! }
            nibbles.append(0xF)
            if nibbles.count % 2 == 1 { nibbles.append(0xF) }
            bytes.append(30)
            for j in stride(from: 0, to: nibbles.count, by: 2) { bytes.append(nibbles[j] << 4 | nibbles[j + 1]) }
        }

        mutating func op(_ code: Int) {
            if code >= 1200 { bytes += [12, UInt8(code - 1200)] } else { bytes.append(UInt8(code)) }
        }

        /// A delta-encoded array (each value relative to the previous one).
        mutating func deltas(_ values: [Int], op code: Int) {
            var previous = 0
            for v in values { int(v - previous); previous = v }
            op(code)
        }
    }

    // MARK: - Type 2 charstrings

    /// A point of an outline in integer units (where a hint's nodes sit).
    struct PointKey: Hashable {
        var x: Int
        var y: Int
    }

    /// A charstring for one glyph. `contours` hold integer points with
    /// cubic off-curves in pairs (a closing pair runs back to the start).
    /// `hPoints`/`vPoints` give the outline points each stem belongs to: when
    /// stems overlap, hint replacement switches (hintmask) to the stems of
    /// the points being drawn, keeping each set free of overlaps.
    static func charString(contours: [[QuadPoint]], width: Int, privateValues: PrivateValues,
                           hStems: [Stem], vStems: [Stem],
                           hPoints: [Stem: Set<PointKey>] = [:], vPoints: [Stem: Set<PointKey>] = [:]) -> [UInt8] {
        var out = Type2()
        var pendingWidth: Int? = width == privateValues.defaultWidthX ? nil : width - privateValues.nominalWidthX
        func takeWidth() -> [Int] {
            defer { pendingWidth = nil }
            return pendingWidth.map { [$0] } ?? []
        }

        let h = hStems.sorted { ($0.low, $0.high) < ($1.low, $1.high) }
        let v = vStems.sorted { ($0.low, $0.high) < ($1.low, $1.high) }
        let needsMask = nonOverlapping(h).count < h.count || nonOverlapping(v).count < v.count

        // Drawing steps: a move, a line or a curve, each ending on an on-curve point.
        enum Step { case move([Int]), line([Int]), curve([Int]) }
        var steps: [(step: Step, end: PointKey)] = []
        var current = (x: 0, y: 0)
        for contour in contours {
            guard let first = contour.first else { continue }
            let start = (x: Int(first.x), y: Int(first.y))
            steps.append((.move([start.x - current.x, start.y - current.y]), PointKey(x: start.x, y: start.y)))
            current = start
            let points = contour + [first]
            var i = 1
            while i < points.count {
                let p = points[i]
                if p.onCurve {
                    // The closing line is implied.
                    if i == points.count - 1 { break }
                    let to = (x: Int(p.x), y: Int(p.y))
                    if to != current {
                        steps.append((.line([to.x - current.x, to.y - current.y]), PointKey(x: to.x, y: to.y)))
                        current = to
                    }
                    i += 1
                } else {
                    guard i + 2 < points.count else { break }
                    let a = (x: Int(points[i].x), y: Int(points[i].y)), b = (x: Int(points[i + 1].x), y: Int(points[i + 1].y))
                    let e = (x: Int(points[i + 2].x), y: Int(points[i + 2].y))
                    steps.append((.curve([a.x - current.x, a.y - current.y, b.x - a.x, b.y - a.y, e.x - b.x, e.y - b.y]),
                                  PointKey(x: e.x, y: e.y)))
                    current = e
                    i += 3
                }
            }
        }

        // Hint groups: stems in declaration order (horizontal, then vertical);
        // a new group starts at the step whose stems clash with the current ones.
        let declared: [(horizontal: Bool, stem: Stem)] = h.map { (true, $0) } + v.map { (false, $0) }
        func clash(_ a: Int, _ b: Int) -> Bool {
            declared[a].horizontal == declared[b].horizontal
                && !(declared[b].stem.low > declared[a].stem.high || declared[a].stem.low > declared[b].stem.high)
        }
        func addFree(_ candidates: [Int], to set: inout Set<Int>) {
            for i in candidates where !set.contains(i) && !set.contains(where: { clash($0, i) }) { set.insert(i) }
        }
        var groupStart: [Int: Set<Int>] = [:]   // step index → stems active from there
        if needsMask {
            var groups: [(start: Int, set: Set<Int>)] = []
            for (k, step) in steps.enumerated() {
                let needed = declared.indices.filter { i in
                    (declared[i].horizontal ? hPoints[declared[i].stem] : vPoints[declared[i].stem])?.contains(step.end) == true
                }
                var wanted = Set<Int>()
                addFree(needed, to: &wanted)
                if let last = groups.last, !wanted.contains(where: { w in last.set.contains { clash($0, w) } }) {
                    groups[groups.count - 1].set.formUnion(wanted)
                } else {
                    groups.append((k, wanted))
                }
            }
            if groups.isEmpty { groups = [(0, [])] }
            // Stems that no drawn point asks for still take part where they fit.
            for g in groups.indices { addFree(Array(declared.indices), to: &groups[g].set) }
            for (n, g) in groups.enumerated() where n == 0 || g.set != groups[n - 1].set { groupStart[g.start] = g.set }
            if groupStart[0] == nil, let first = groups.first { groupStart[0] = first.set }
        }

        func encoded(_ stems: [Stem]) -> [Int] {
            var previous = 0, args: [Int] = []
            for s in stems {
                args += [s.position - previous, s.width]
                previous = s.position + s.width
            }
            return args
        }
        // Stems go in groups that keep the argument stack under 48.
        func declare(_ stems: [Stem], op code: Int) {
            guard !stems.isEmpty else { return }
            var args = takeWidth() + encoded(stems)
            while args.count > 48 {
                let cut = 48 - (args.count % 2 == 1 ? 1 : 2) // keep pairs together
                out.args(Array(args[..<cut]))
                args.removeFirst(cut)
                out.op(code)
            }
            out.args(args)
            out.op(code)
        }
        declare(h, op: needsMask ? 18 : 1)
        declare(v, op: needsMask ? 23 : 3)
        func mask(_ set: Set<Int>) {
            var bits = declared.indices.map { set.contains($0) }
            while bits.count % 8 != 0 { bits.append(false) }
            out.op(19)
            for j in stride(from: 0, to: bits.count, by: 8) {
                out.bytes.append(bits[j..<j + 8].reduce(0) { $0 << 1 | ($1 ? 1 : 0) })
            }
        }

        var lines: [Int] = [], curves: [Int] = []
        func flush() {
            if !lines.isEmpty { out.args(lines); out.op(5); lines = [] }
            if !curves.isEmpty { out.args(curves); out.op(8); curves = [] }
        }
        for (k, item) in steps.enumerated() {
            if let set = groupStart[k] { flush(); mask(set) }
            switch item.step {
            case .move(let args):
                flush()
                out.args(takeWidth() + args)
                out.op(21)
            case .line(let args):
                if !curves.isEmpty { flush() }
                lines += args
                if lines.count >= 48 { flush() }
            case .curve(let args):
                if !lines.isEmpty { flush() }
                curves += args
                if curves.count >= 48 { flush() }
            }
        }
        flush()
        if needsMask && steps.isEmpty { mask(groupStart[0] ?? []) }
        out.args(takeWidth())
        out.op(14)
        return out.bytes
    }

    /// The stems kept when overlapping ones must be masked: each one that
    /// starts above the last kept one.
    static func nonOverlapping(_ sorted: [Stem]) -> Set<Stem> {
        var kept = Set<Stem>(), top = Int.min
        for s in sorted where s.low > top {
            kept.insert(s)
            top = s.high
        }
        return kept
    }

    struct Type2 {
        var bytes: [UInt8] = []

        mutating func args(_ values: [Int]) { for v in values { num(v) } }

        mutating func num(_ v: Int) {
            switch v {
            case -107...107: bytes.append(UInt8(v + 139))
            case 108...1131: let w = v - 108; bytes += [UInt8((w >> 8) + 247), UInt8(w & 0xFF)]
            case -1131 ... -108: let w = -v - 108; bytes += [UInt8((w >> 8) + 251), UInt8(w & 0xFF)]
            default:
                let c = Int16(clamping: v)
                bytes += [28, UInt8(UInt16(bitPattern: c) >> 8), UInt8(UInt16(bitPattern: c) & 0xFF)]
            }
        }

        mutating func op(_ code: Int) {
            if code >= 1200 { bytes += [12, UInt8(code - 1200)] } else { bytes.append(UInt8(code)) }
        }
    }

    // MARK: - Outlines

    /// Exact bounds of integer cubic contours (curve extrema included).
    static func bounds(_ contours: [[QuadPoint]]) -> (minX: Int, minY: Int, maxX: Int, maxY: Int)? {
        var minX = Double.infinity, minY = Double.infinity, maxX = -Double.infinity, maxY = -Double.infinity
        func add(_ x: Double, _ y: Double) {
            minX = min(minX, x); minY = min(minY, y); maxX = max(maxX, x); maxY = max(maxY, y)
        }
        for contour in contours where !contour.isEmpty {
            let points = contour + [contour[0]]
            var i = 0
            while i < points.count {
                let p = points[i]
                if p.onCurve || i + 2 >= points.count {
                    if p.onCurve { add(p.x, p.y) }
                    i += 1
                    continue
                }
                let p0 = points[i - 1], c1 = p, c2 = points[i + 1], p3 = points[i + 2]
                for t in extremaParameters(p0.x, c1.x, c2.x, p3.x) + extremaParameters(p0.y, c1.y, c2.y, p3.y) {
                    let mt = 1 - t
                    let x = mt * mt * mt * p0.x + 3 * mt * mt * t * c1.x + 3 * mt * t * t * c2.x + t * t * t * p3.x
                    let y = mt * mt * mt * p0.y + 3 * mt * mt * t * c1.y + 3 * mt * t * t * c2.y + t * t * t * p3.y
                    add(x, y)
                }
                i += 2
            }
        }
        guard minX.isFinite else { return nil }
        return (Int(minX.rounded(.down)), Int(minY.rounded(.down)), Int(maxX.rounded(.up)), Int(maxY.rounded(.up)))
    }

    /// Parameters in (0, 1) where a cubic coordinate has a local extremum.
    private static func extremaParameters(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> [Double] {
        // Derivative / 3: (b - a)(1-t)^2 + 2(c - b)(1-t)t + (d - c)t^2.
        let p = b - a, q = c - b, r = d - c
        let qa = p - 2 * q + r, qb = 2 * (q - p), qc = p
        var roots: [Double] = []
        if abs(qa) < 1e-12 {
            if abs(qb) > 1e-12 { roots = [-qc / qb] }
        } else {
            let disc = qb * qb - 4 * qa * qc
            if disc >= 0 {
                let s = disc.squareRoot()
                roots = [(-qb + s) / (2 * qa), (-qb - s) / (2 * qa)]
            }
        }
        return roots.filter { $0 > 0 && $0 < 1 }
    }
}

/// Converts an outline path to a PostScript contour: on-curve points and
/// cubic off-curve pairs. Quadratic segments are raised to cubics.
enum CubicConverter {

    static func contour(from path: OutlinePath) -> [QuadPoint] {
        guard let start = path.nodes.firstIndex(where: { $0.type.isOnCurve }) else { return [] }
        let ordered = Array(path.nodes[start...]) + Array(path.nodes[..<start])
        var points = [QuadPoint(ordered[0].point, onCurve: true)]
        var current = ordered[0].point
        var pending: [CGPointLike] = []

        func segment(to end: Node) -> [QuadPoint] {
            defer { pending.removeAll() }
            let e = end.point
            if pending.isEmpty { return [QuadPoint(e, onCurve: true)] }
            if end.type == .curve && pending.count == 2 {
                return [QuadPoint(pending[0], onCurve: false), QuadPoint(pending[1], onCurve: false), QuadPoint(e, onCurve: true)]
            }
            if end.type == .curve && pending.count > 2 {
                // Not drawn by Glyphs: keep the outer handles.
                return [QuadPoint(pending[0], onCurve: false), QuadPoint(pending.last!, onCurve: false),
                        QuadPoint(e, onCurve: true)]
            }
            // A quadratic spline: on-curve points implied between off-curves.
            var result: [QuadPoint] = []
            var from = current
            for (k, control) in pending.enumerated() {
                let to = k == pending.count - 1 ? e
                    : CGPointLike(x: (control.x + pending[k + 1].x) / 2, y: (control.y + pending[k + 1].y) / 2)
                result += [
                    QuadPoint(x: from.x + 2 * (control.x - from.x) / 3, y: from.y + 2 * (control.y - from.y) / 3, onCurve: false),
                    QuadPoint(x: to.x + 2 * (control.x - to.x) / 3, y: to.y + 2 * (control.y - to.y) / 3, onCurve: false),
                    QuadPoint(to, onCurve: true),
                ]
                from = to
            }
            return result
        }

        for node in ordered.dropFirst() {
            if node.type.isOnCurve {
                points += segment(to: node)
                current = node.point
            } else {
                pending.append(node.point)
            }
        }
        if path.closed && !pending.isEmpty {
            points += segment(to: ordered[0]).dropLast()
        }
        return points
    }

    /// Rounds to integer units and drops repeated on-curve points.
    static func rounded(_ contour: [QuadPoint]) -> [QuadPoint]? {
        var points: [QuadPoint] = []
        for p in contour {
            let r = QuadPoint(x: Double(otRound(p.x)), y: Double(otRound(p.y)), onCurve: p.onCurve)
            if r.onCurve, let last = points.last, last.onCurve, last.x == r.x, last.y == r.y { continue }
            points.append(r)
        }
        if points.count > 1, let first = points.first, let last = points.last, last.onCurve,
           first.x == last.x, first.y == last.y {
            points.removeLast()
        }
        return points.count >= 2 ? points : nil
    }
}
