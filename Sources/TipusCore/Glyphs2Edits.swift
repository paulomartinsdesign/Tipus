import Foundation

/// The v2 reader normalizes several legacy fields for the editor. Translate
/// edits in those fields back to their *source* keys, never serialize v3 over v2.
enum Glyphs2Edits {
    typealias Fields = [String: OpenStepPatch]
    typealias Failure = Glyphs2CopyError

    static func number(_ n: Double) throws -> PlistValue {
        guard n.isFinite else { throw Failure.unsupported("um valor numérico inválido") }
        return .number(n == n.rounded() && abs(n) < 1e15 ? String(Int64(n)) : String(n))
    }

    static func point(_ values: [Double]) throws -> PlistValue {
        let entries = try values.map { try number($0).text! }
        return .string("{" + entries.joined(separator: ", ") + "}")
    }

    static func flag(_ enabled: Bool) -> OpenStepPatch {
        .value(.number(enabled ? "1" : "0"))
    }

    static func changeRecords<T: Hashable>(_ key: String, _ old: [T], _ new: [T], in fields: inout Fields,
                                            id: KeyPath<T, String>? = nil, create: ((T) throws -> Fields)? = nil,
                                            _ update: (T, T) throws -> Fields) throws {
        guard old != new else { return }
        var items: [Int: OpenStepPatch] = [:]
        var sources = new.indices.map { Optional($0) }
        if let id, old.map({ $0[keyPath: id] }) != new.map({ $0[keyPath: id] }) {
            var byKey: [String: Int] = [:]
            for i in old.indices { byKey[old[i][keyPath: id]] = i }
            guard byKey.count == old.count, Set(new.map { $0[keyPath: id] }).count == new.count else {
                throw Failure.unsupported("identificadores duplicados em \(key)")
            }
            sources = new.map { byKey[$0[keyPath: id]] }
            if old.count == new.count {
                // A rename in place retains the original record. Never borrow
                // an unrelated record that was moved to another position.
                let used = Set(sources.compactMap { $0 })
                for i in new.indices where sources[i] == nil && !used.contains(i) { sources[i] = i }
            }
        } else if old.count != new.count {
            var matches: [T: [Int]] = [:]
            for i in old.indices.reversed() { matches[old[i], default: []].append(i) }
            sources = new.map { matches[$0]?.popLast() }
        }
        for i in new.indices {
            if let j = sources[i] {
                if old[j] != new[i] { items[i] = .fields(try update(old[j], new[i])) }
            } else {
                guard let create else { throw Failure.unsupported("a inclusão de itens em \(key)") }
                items[i] = .fields(try create(new[i]))
            }
        }
        if old.count != new.count || sources.indices.contains(where: { sources[$0] != $0 }) {
            fields[key] = .sequence(count: old.count, sources: sources, changes: items)
        } else if !items.isEmpty { fields[key] = .items(items) }
    }

    static func extras(_ old: PlistExtras, _ new: PlistExtras, keys: Set<String>,
                       aliases: [String: String] = [:]) -> Fields {
        var result: Fields = [:]
        for key in keys.union(aliases.keys) where old[key] != new[key] {
            result[aliases[key] ?? key] = .difference(old[key], new[key])
        }
        return result
    }

    static func document(_ old: FontDocument, _ target: inout FontDocument) throws -> Fields {
        guard old.axes == target.axes else { throw Failure.unsupported("as definições dos eixos") }
        var changes = extras(old.extra, target.extra, keys: Set(GlyphsFile.legacySettingKeys).union([
            "DisplayStrings", "userData", "date", "designer", "designerURL", "manufacturer", "manufacturerURL",
            "copyright", "note", "customParameters", "kerningRTL"
        ]), aliases: ["kerningVertical": "vertKerning"])
        if old.familyName != target.familyName { changes["familyName"] = .value(.string(target.familyName)) }
        if old.unitsPerEm != target.unitsPerEm { changes["unitsPerEm"] = .value(.number(String(target.unitsPerEm))) }
        for (key, from, to) in [("versionMajor", old.versionMajor, target.versionMajor),
                                ("versionMinor", old.versionMinor, target.versionMinor)] where from != to {
            let value = PlistValue.number(String(to))
            changes[key] = .value(value)
            target.extra[key] = value
        }
        if old.kerning != target.kerning {
            guard target.kerning.values.allSatisfy({ $0.values.allSatisfy { $0.values.allSatisfy(\.isFinite) } }) else {
                throw Failure.unsupported("um valor de kerning inválido")
            }
            changes["kerning"] = .difference(PlistValue(old.kerning), PlistValue(target.kerning))
        }
        for i in target.masters.indices where target.masters[i].extra["guides"] != nil {
            try normalizeGuides(&target.masters[i].extra)
        }
        for i in target.glyphs.indices {
            for l in target.glyphs[i].layers.indices where target.glyphs[i].layers[l].extra["guides"] != nil {
                try normalizeGuides(&target.glyphs[i].layers[l].extra)
            }
        }
        try changeRecords("glyphs", old.glyphs, target.glyphs, in: &changes, id: \.name, create: newGlyph, glyph)
        try design(old, &target, changes: &changes)
        try changeRecords("features", old.features, target.features, in: &changes) { a, b in
            feature((a.tag, a.code, a.automatic, a.disabled, a.extra), (b.tag, b.code, b.automatic, b.disabled, b.extra))
        }
        try changeRecords("classes", old.classes, target.classes, in: &changes) { a, b in
            feature((a.name, a.code, a.automatic, a.disabled, a.extra), (b.name, b.code, b.automatic, b.disabled, b.extra))
        }
        try changeRecords("featurePrefixes", old.featurePrefixes, target.featurePrefixes, in: &changes) { a, b in
            feature((a.name, a.code, a.automatic, a.disabled, a.extra), (b.name, b.code, b.automatic, b.disabled, b.extra))
        }
        return changes
    }

    private typealias FeatureData = (name: String, code: String, automatic: Bool, disabled: Bool, extra: PlistExtras)
    private static func feature(_ a: FeatureData, _ b: FeatureData) -> Fields {
        var d = extras(a.extra, b.extra, keys: ["notes", "userData"])
        if a.name != b.name { d["name"] = .value(.string(b.name)) }
        if a.code != b.code { d["code"] = .value(.string(b.code)) }
        if a.automatic != b.automatic { d["automatic"] = flag(b.automatic) }
        if a.disabled != b.disabled { d["disabled"] = flag(b.disabled) }
        return d
    }

    static func master(_ a: FontMaster, _ b: FontMaster, preserveName: Bool) throws -> Fields {
        guard a.id == b.id else { throw Failure.unsupported("a ordem ou identidade dos masters") }
        var d = extras(a.extra, b.extra, keys: ["userData", "guideLines"])
        for (key, old, new) in [("ascender", a.ascender, b.ascender), ("descender", a.descender, b.descender),
                                 ("capHeight", a.capHeight, b.capHeight), ("xHeight", a.xHeight, b.xHeight)]
        where old != new { d[key] = .value(try number(new)) }
        if a.name != b.name || preserveName || a.customParameters != b.customParameters {
            d["customParameters"] = .edit { raw in
                // The v2 reader takes Master Name out of the editable parameter
                // list. Leave disabled names and plugin fields in place.
                var list = raw?.array ?? []
                let isName: (PlistValue) -> Bool = { $0.dict?["name"]?.text == "Master Name" }
                if a.customParameters != b.customParameters {
                    var replacements = (b.extra["customParameters"]?.array ?? []).makeIterator()
                    list = list.compactMap { isName($0) ? $0 : replacements.next() }
                    while let item = replacements.next() { list.append(item) }
                }
                if a.name != b.name || preserveName {
                    if let i = list.firstIndex(where: { isName($0) && $0.dict?["disabled"]?.text != "1" }),
                       var record = list[i].dict {
                        record["value"] = .string(b.name)
                        list[i] = .dict(record)
                    } else { list.append(.dict(["name": .string("Master Name"), "value": .string(b.name)])) }
                }
                return .array(list)
            }
        }
        return d
    }

    static func instance(_ a: Instance, _ b: Instance) -> Fields {
        var d = extras(a.extra, b.extra, keys: ["userData", "customParameters", "isBold", "isItalic", "linkStyle",
                                              "weightClass", "widthClass", "manualInterpolation"])
        if a.name != b.name { d["name"] = .value(.string(b.name)) }
        if a.active != b.active { d["exports"] = flag(b.active); d["active"] = .value(nil) }
        if a.extra["instanceInterpolations"] != b.extra["instanceInterpolations"] {
            func pairs(_ fields: PlistExtras) -> PlistValue? {
                guard let entries = fields["instanceInterpolations"]?.dict else { return nil }
                return .dict(entries.mapValues { value in
                    if let pair = value.array, pair.count == 2, let x = pair[0].text, let y = pair[1].text {
                        return .string("{\(x), \(y)}")
                    }
                    return value
                })
            }
            d["instanceInterpolations"] = .difference(pairs(a.extra), pairs(b.extra))
        }
        return d
    }

    static func mismatch(_ a: FontDocument, _ b: FontDocument) -> String {
        for (g, other) in zip(a.glyphs, b.glyphs) where g != other {
            for (l, layer) in zip(g.layers, other.layers) where l != layer {
                return "as alterações de \(g.name) na camada \(l.name ?? l.layerId)"
            }
            return "os dados de \(g.name)"
        }
        for (m, other) in zip(a.masters, b.masters) where m != other { return "os dados do master \(m.name)" }
        for (s, other) in zip(a.instances, b.instances) where s != other { return "a instância \(s.name)" }
        if a.kerning != b.kerning { return "o kerning" }
        if a.features != b.features || a.classes != b.classes || a.featurePrefixes != b.featurePrefixes {
            return "as regras OpenType"
        }
        let changed = Set(a.extra.keys).union(b.extra.keys).filter { a.extra[$0] != b.extra[$0] }
        if let key = changed.sorted().first { return "o campo \(key)" }
        return "todas as alterações"
    }
}
