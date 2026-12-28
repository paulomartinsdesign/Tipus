import Foundation

extension TrueTypeHint {
    /// Low option bits in Glyphs sources. Other combinations (such as
    /// triple stems) need additional instructions, not just a round state.
    public enum Rounding: Int, CaseIterable, Sendable {
        case grid = 0, up = 1, down = 2, off = 4
    }
}

extension Layer {
    public func trueTypeRounding(at index: Int) -> TrueTypeHint.Rounding? {
        guard let items = extra["hints"]?.array, items.indices.contains(index),
              let item = items[index].dict else { return nil }
        guard let raw = item["options"] else { return .grid }
        return raw.text.flatMap(Int.init).flatMap(TrueTypeHint.Rounding.init(rawValue:))
    }

    /// Only the selected destination (or a Snap point) controls rounding.
    /// Leave compound flags and fields from newer formats intact.
    @discardableResult
    public mutating func setTrueTypeRounding(_ mode: TrueTypeHint.Rounding, horizontal: Bool,
                                             targets: Set<NodeIndex>) -> Int {
        guard !targets.isEmpty, var all = extra["hints"]?.array else { return 0 }
        var changes = 0
        for (index, hint) in trueTypeHints where hint.horizontal == horizontal && targets.contains(hint.target ?? hint.origin) {
            guard let current = trueTypeRounding(at: index), current != mode,
                  var raw = all[index].dict else { continue }
            raw["options"] = mode == .grid ? nil : .number(String(mode.rawValue))
            all[index] = .dict(raw)
            changes += 1
        }
        if changes > 0 { extra["hints"] = .array(all) }
        return changes
    }

    var trueTypeRecords: [Int] {
        (extra["hints"]?.array ?? []).enumerated().compactMap { i, raw in
            guard let type = GlyphsFile.legacyHint(raw).dict?["type"]?.text, type.hasPrefix("TT") else { return nil }
            return i
        }
    }
}

extension FontDocument {
    /// Capture node references before outline filters, overlap removal and
    /// smart component decomposition change path order and point counts.
    func trueTypeSources(masterID: String) -> [String: Layer] {
        var result: [String: Layer] = [:]
        for glyph in glyphs where glyph.export && result[glyph.name] == nil {
            guard let layer = glyph.layers.first(where: { $0.layerId == masterID }),
                  !layer.trueTypeRecords.isEmpty else { continue }
            result[glyph.name] = layer
        }
        return result
    }
}

/// Simple-glyph programs per the OpenType TrueType instruction set. Every
/// push is consumed immediately, so peak stack depth is one. No CVT, storage,
/// twilight points, function definitions or phantom points are needed.
struct TrueTypeProgram {
    private var code = Data()

    private mutating func point(_ n: Int, _ opcode: UInt8) {
        if n < 256 {
            code.append(0xb0) // PUSHB[1]
            code.append(UInt8(n))
        } else {
            code.append(0xb8) // PUSHW[1]; the native writer caps points at 32767
            code.u16(UInt16(n))
        }
        code.append(opcode)
    }

    private mutating func setRound(_ mode: TrueTypeHint.Rounding) {
        switch mode {
        case .grid: code.append(0x18) // RTG
        case .up: code.append(0x7c)   // RUTG
        case .down: code.append(0x7d) // RDTG
        case .off: break
        }
    }

    private mutating func snap(_ n: Int, _ mode: TrueTypeHint.Rounding) {
        setRound(mode)
        point(n, mode == .off ? 0x2e : 0x2f) // MDAP
    }

    static func compile(layer: Layer, contours: [[QuadPoint]], name: String, notes: inout [String]) -> Data {
        let records = layer.trueTypeRecords
        guard !records.isEmpty else { return Data() }
        guard let items = layer.extra["hints"]?.array else { return Data() }
        let points = contours.flatMap { $0 }
        var locations = [CGPointLike: Int]()
        for (i, p) in points.enumerated() where p.onCurve {
            let key = CGPointLike(x: p.x, y: p.y)
            // A coincident point on another contour is not interchangeable.
            locations[key] = locations[key] == nil ? i : -1
        }
        // Overlap removal may turn several source points into a single
        // vertex. Even a unique output coordinate is then ambiguous.
        func rounded(_ node: Node) -> CGPointLike {
            CGPointLike(x: (node.x + 0.5).rounded(.down), y: (node.y + 0.5).rounded(.down))
        }
        var seen = Set<CGPointLike>()
        for path in layer.paths {
            for node in path.nodes where node.type.isOnCurve {
                let key = rounded(node)
                if !seen.insert(key).inserted { locations[key] = -1 }
            }
        }
        func resolve(_ ref: NodeIndex) -> Int? {
            let key = rounded(layer.paths[ref.path].nodes[ref.node])
            guard let i = locations[key], i >= 0 else { return nil }
            return i
        }

        var program = TrueTypeProgram()
        let hints = layer.trueTypeHints
        var compiled = 0
        var problems = Set<String>()
        if hints.count < records.count { problems.insert("tipo ou referência não suportados") }
        for horizontal in [true, false] {
            var touched = Set<Int>()
            let start = program.code.count
            program.code.append(horizontal ? 0x00 : 0x01) // SVTCA[y/x]
            func position(_ n: Int) -> Double { horizontal ? points[n].y : points[n].x }
            for (index, hint) in hints where hint.horizontal == horizontal {
                guard let raw = items[index].dict, let mode = layer.trueTypeRounding(at: index), raw["settings"] == nil,
                      raw["stem"] == nil, raw["zone"] == nil, raw["name"] == nil else {
                    problems.insert("zona, haste ou opção não suportada")
                    continue
                }
                let refs = hint.nodes.compactMap(resolve)
                guard refs.count == hint.kind.nodeCount, Set(refs).count == refs.count else {
                    problems.insert("nó ausente ou ambíguo no contorno final")
                    continue
                }
                let origin = refs[0], target = refs.count > 1 ? refs[1] : origin
                guard !touched.contains(target) else {
                    problems.insert("destino já instruído no eixo")
                    continue
                }
                switch hint.kind {
                case .snap:
                    program.snap(origin, mode)
                case .stem:
                    guard position(origin) != position(target) else {
                        problems.insert("haste sem espessura")
                        continue
                    }
                    if !touched.contains(origin) { program.snap(origin, .grid) }
                    program.point(origin, 0x10) // SRP0
                    program.setRound(mode)
                    // MDRP: preserve the design distance when unrounded.
                    // A rounded stem keeps a minimum width of one pixel.
                    program.point(target, mode == .off ? 0xc0 : 0xcc)
                case .shift:
                    guard touched.contains(origin) else {
                        problems.insert("Shift sem referência instruída")
                        continue
                    }
                    program.point(origin, 0x12) // SRP2
                    program.point(target, 0x32) // SHP[rp2]
                    if mode != .off { program.snap(target, mode) }
                case .interpolate:
                    let other = refs[2]
                    guard touched.contains(origin), touched.contains(other), position(origin) != position(other) else {
                        problems.insert("Interpolate sem duas referências válidas")
                        continue
                    }
                    program.point(origin, 0x11) // SRP1
                    program.point(other, 0x12) // SRP2
                    program.point(target, 0x39) // IP
                    if mode != .off { program.snap(target, mode) }
                }
                touched.insert(origin)
                touched.insert(target)
                compiled += 1
            }
            if touched.isEmpty { program.code.removeSubrange(start...) }
            else { program.code.append(horizontal ? 0x30 : 0x31) } // IUP
        }
        guard program.code.count <= Int(UInt16.max) else {
            notes.append("\(name) — programa TrueType maior que 65535 bytes. O glifo foi exportado sem instruções.")
            return Data()
        }
        if compiled < records.count {
            notes.append("\(name) — instruções TrueType manuais compiladas \(compiled)/\(records.count) (\(problems.sorted().joined(separator: ", "))).")
        }
        return compiled == 0 ? Data() : program.code
    }
}
