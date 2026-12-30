import Foundation

/// Preserve the original TrueType points (including adjacent off-curves) and
/// references. Only point attachments or unrepresentable matrices need flattening.
struct TrueTypeImport {
    private let glyf: FontBytes
    private let offsets: [Int]
    private let shifts: [Int]

    init?(tables: [String: FontBytes], count: Int, metrics: Int) throws {
        guard let glyf = tables["glyf"] else { return nil }
        guard let head = tables["head"], let loca = tables["loca"], let hmtx = tables["hmtx"] else {
            throw FontImportError.invalid
        }
        self.glyf = glyf
        let format = try head.signed(50)
        guard format == 0 || format == 1 else { throw FontImportError.invalid }
        var offsets: [Int] = [], shifts: [Int] = []
        for i in 0...count {
            let offset = try format == 0 ? 2 * loca.word(i * 2) : loca.long(i * 4)
            guard offset >= offsets.last ?? 0, offset <= glyf.count else { throw FontImportError.invalid }
            offsets.append(offset)
        }
        // head.flags bit 1 fixes the horizontal origin at zero. Some older
        // composites carry stale hmtx bearings despite this flag. Applying
        // those bearings again moves the entire glyph relative to its base.
        let fixedOrigin = try head.word(16) & 2 != 0
        for i in 0..<count {
            let size = offsets[i + 1] - offsets[i]
            guard size == 0 || size >= 10 else { throw FontImportError.invalid }
            let lsb = try hmtx.signed(i < metrics ? i * 4 + 2 : 2 * (metrics + i))
            shifts.append(size == 0 || fixedOrigin ? 0 : try lsb - glyf.signed(offsets[i] + 2))
        }
        self.offsets = offsets
        self.shifts = shifts
    }

    func read(_ gid: Int, names: [String], into layer: inout Layer, remaining: inout Int) throws -> Bool {
        let t = try glyf.slice(offsets[gid], offsets[gid + 1] - offsets[gid])
        if t.count == 0 { return true }
        let count = try t.signed(0)
        if count < 0 {
            guard let components = try components(t, gid: gid, names: names) else { return false }
            remaining -= components.count
            guard remaining >= 0 else { throw FontImportError.tooLarge }
            layer.components = components
            return true
        }
        if count == 0 { return true }
        let endPoints = try (0..<count).map { try t.word(10 + 2 * $0) }
        let points = endPoints[count - 1] + 1
        remaining -= points
        guard remaining >= 0 else { throw FontImportError.tooLarge }
        var pos = try 12 + count * 2 + t.word(10 + count * 2)
        var flags: [Int] = []
        flags.reserveCapacity(points)
        while flags.count < points {
            let flag = try t.byte(pos)
            pos += 1
            var times = 1
            if flag & 8 != 0 {
                times += try t.byte(pos)
                pos += 1
            }
            guard flags.count + times <= points else { throw FontImportError.invalid }
            flags.append(contentsOf: repeatElement(flag, count: times))
        }
        func coordinates(short: Int, same: Int) throws -> [Int] {
            var coord = 0
            return try flags.map { flags in
                if flags & short != 0 {
                    let magnitude = try t.byte(pos)
                    pos += 1
                    coord += flags & same != 0 ? magnitude : -magnitude
                } else if flags & same == 0 {
                    coord += try t.signed(pos)
                    pos += 2
                }
                guard (-32768...32767).contains(coord) else { throw FontImportError.invalid }
                return coord
            }
        }
        let xs = try coordinates(short: 2, same: 16), ys = try coordinates(short: 4, same: 32)
        var start = 0
        for end in endPoints {
            guard end >= start, end < points else { throw FontImportError.invalid }
            var nodes = (start...end).map { i -> Node in
                let previous = i == start ? end : i - 1
                let type: NodeType = flags[i] & 1 == 0 ? .offcurve : (flags[previous] & 1 == 0 ? .qcurve : .line)
                return Node(x: Double(xs[i] + shifts[gid]), y: Double(ys[i]), type: type)
            }
            // A contour with only controls starts halfway between the last
            // and first control. Make that one implied point editable so the
            // canvas, bounds calculator and CFF writer all have a start.
            if !nodes.contains(where: { $0.type.isOnCurve }), let a = nodes.last, let b = nodes.first {
                remaining -= 1
                guard remaining >= 0 else { throw FontImportError.tooLarge }
                nodes.insert(Node(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2, type: .qcurve), at: 0)
            }
            layer.paths.append(CompiledFont.contour(nodes))
            start = end + 1
        }
        return true
    }

    private func components(_ t: FontBytes, gid: Int, names: [String]) throws -> [Component]? {
        var pos = 10, result: [Component] = []
        func scale() throws -> Double {
            defer { pos += 2 }
            return try Double(t.signed(pos)) / 16384
        }
        while true {
            let flags = try t.word(pos), child = try t.word(pos + 2)
            guard names.indices.contains(child), child != gid else { throw FontImportError.invalid }
            guard flags & 2 != 0 else { return nil } // ARGS_ARE_XY_VALUES
            pos += 4
            func offset() throws -> Double {
                if flags & 1 != 0 {
                    defer { pos += 2 }
                    return Double(try t.signed(pos))
                }
                defer { pos += 1 }
                return Double(Int8(truncatingIfNeeded: try t.byte(pos)))
            }
            var x = try offset(), y = try offset()
            var a = 1.0, b = 0.0, c = 0.0, d = 1.0
            switch flags & 0xc8 {
            case 0x08: a = try scale(); d = a
            case 0x40: a = try scale(); d = try scale()
            case 0x80: a = try scale(); b = try scale(); c = try scale(); d = try scale()
            case 0: break
            default: throw FontImportError.invalid
            }
            if flags & 0x0800 != 0 { (x, y) = (a * x + c * y, b * x + d * y) }
            x += Double(shifts[gid]) - a * Double(shifts[child])
            y -= b * Double(shifts[child])
            let matrix = [a, b, c, d, x, y]
            guard Glyphs3Transform(matrix: matrix) != nil else { return nil }
            var component = Component(ref: names[child], transform: matrix)
            component.automaticAlignment = false
            result.append(component)
            guard result.count <= 4096 else { throw FontImportError.tooLarge }
            if flags & 0x20 == 0 { return result }
        }
    }

    /// Bound both the depth and expanded size of the graph before the editor
    /// renders any thumbnails. Memoization avoids repeated nested expansion.
    func validateComponents(_ glyphs: [Glyph]) throws {
        let indices = Dictionary(uniqueKeysWithValues: glyphs.enumerated().map { ($1.name, $0) })
        var visiting = Set<Int>()
        var known: [Int: (depth: Int, size: Int)] = [:]
        func inspect(_ i: Int, depth: Int) throws -> (depth: Int, size: Int) {
            if let known = known[i] { return known }
            guard depth <= 8, visiting.insert(i).inserted else { throw FontImportError.invalid }
            defer { visiting.remove(i) }
            let layer = glyphs[i].layers[0]
            var height = 0, size = 1 + layer.paths.reduce(0) { $0 + $1.nodes.count }
            for component in layer.components {
                guard let index = indices[component.ref] else { throw FontImportError.invalid }
                let child = try inspect(index, depth: depth + 1)
                height = max(height, 1 + child.depth)
                size += child.size
                guard height <= 8, size <= 100_000 else { throw FontImportError.tooLarge }
            }
            known[i] = (height, size)
            return (height, size)
        }
        for i in glyphs.indices where !glyphs[i].layers[0].components.isEmpty { _ = try inspect(i, depth: 0) }
    }
}
