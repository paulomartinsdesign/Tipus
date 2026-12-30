import Foundation

extension Glyph {
    /// Use the same script classification for importing pairs and exporting them.
    var rtlPositioningTag: String? {
        let script = unicode.flatMap { GlyphData.properties(of: $0)?.script }
            ?? GlyphData.info(forName: name).script
        switch script {
        case "Arabic": return "arab"
        case "Hebrew": return "hebr"
        case "Syriac": return "syrc"
        case "Thaana": return "thaa"
        case "Nko": return "nko "
        case "Adlam": return "adlm"
        case "Samaritan": return "samr"
        case "Mandaic": return "mand"
        default: return nil
        }
    }
}

/// Where a part of the assembled feature file came from, to point errors at it.
public struct FeatureSection: Hashable, Sendable {
    public enum Kind: String, Sendable { case prefix, glyphClass, feature, generated }
    public var kind: Kind
    public var name: String
    /// First line of the section's own code in the assembled file (1-based).
    public var firstLine: Int
    public var lineCount: Int
}

extension FontDocument {

    /// The font's feature code as one AFDKO feature file: prefixes, classes
    /// (`@name = [...]`) and features (`feature tag { ... } tag;`), skipping
    /// disabled ones, plus `extra` code (generated kern/mark) at the end.
    public func featureFile(extra: String = "") -> (text: String, sections: [FeatureSection]) {
        var lines: [String] = []
        var sections: [FeatureSection] = []
        func add(_ kind: FeatureSection.Kind, _ name: String, header: String?, preamble: [String] = [], code: String, footer: String?) {
            if let header { lines.append(header) }
            lines += preamble
            let body = code.isEmpty ? [] : code.components(separatedBy: "\n")
            sections.append(FeatureSection(kind: kind, name: name, firstLine: lines.count + 1, lineCount: body.count))
            lines += body
            if let footer { lines.append(footer) }
            lines.append("")
        }
        // Some shapers do not fall back to DFLT for Hebrew marks. Supply
        // script systems only when the author has not declared any.
        if !extra.isEmpty && !featurePrefixes.contains(where: {
            !$0.disabled && $0.code.range(of: #"(?m)^\s*languagesystem\s+"#, options: .regularExpression) != nil
        }) {
            let scripts = rtlPositioningScripts
            if !scripts.isEmpty {
                lines.append("languagesystem DFLT dflt;")
                lines += scripts.map { "languagesystem \($0) dflt;" }
            }
        }
        for prefix in featurePrefixes where !prefix.disabled {
            add(.prefix, prefix.name, header: "# Prefix: \(prefix.name)", code: prefix.code, footer: nil)
        }
        for glyphClass in classes where !glyphClass.disabled {
            let members = glyphClass.code.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            add(.glyphClass, glyphClass.name, header: nil, code: "@\(glyphClass.name) = [\(members)];", footer: nil)
        }
        for feature in features where !feature.disabled {
            add(.feature, feature.tag, header: "feature \(feature.tag) {", preamble: feature.featureNameLines, code: feature.code, footer: "} \(feature.tag);")
        }
        if !extra.isEmpty { add(.generated, "kern/mark", header: nil, code: extra, footer: nil) }
        return (lines.joined(separator: "\n"), sections)
    }

    private var rtlPositioningScripts: [String] {
        var tags = Set<String>()
        for glyph in glyphs where glyph.export {
            if let tag = glyph.rtlPositioningTag { tags.insert(tag) }
        }
        return tags.sorted()
    }

    /// Kern, vkrn, curs, mark and mkmk features from kerning and anchors of one layer id
    /// (a master, or "instance" in an instance document), for exporters that
    /// do not write them on their own. Only exported glyphs take part.
    public func positioningFeatureCode(layerID: String) -> String {
        let exported = Set(glyphs.filter(\.export).map(\.name))
        var out: [String] = []

        // Kerning: group classes, then glyph pairs, glyph–group exceptions, group pairs.
        var groupLines: [String] = []
        var groupMembers: [String: [String]] = [:]
        for glyph in glyphs where exported.contains(glyph.name) {
            if let g = glyph.rightKerningGroup { groupMembers[Self.leftGroupPrefix + g, default: []].append(glyph.name) }
            if let g = glyph.leftKerningGroup { groupMembers[Self.rightGroupPrefix + g, default: []].append(glyph.name) }
        }
        for (name, members) in groupMembers.sorted(by: { $0.key < $1.key }) {
            groupLines.append("\(name) = [\(members.joined(separator: " "))];") // keys start with "@"
        }
        var markKeys = Set(glyphs.compactMap { glyph in
            glyph.export && glyph.combiningMarkClass != nil ? glyph.name : nil
        })
        let markGlyphs = markKeys
        for (key, members) in groupMembers where !markKeys.isDisjoint(with: members) {
            markKeys.insert(key)
        }
        func kernRules(_ direction: EditLineDirection) -> [String] {
            let pairs = kerningPairs(master: layerID, direction: direction).filter { pair in
                (pair.isLeftGroup ? groupMembers[pair.left] != nil : exported.contains(pair.left))
                    && (pair.isRightGroup ? groupMembers[pair.right] != nil : exported.contains(pair.right))
            }
            guard !pairs.isEmpty else { return [] }
            let ordered = pairs.filter { !$0.isLeftGroup && !$0.isRightGroup }
                + pairs.filter { $0.isLeftGroup != $0.isRightGroup }
                + pairs.filter { $0.isLeftGroup && $0.isRightGroup }
            // Only ordinary pairs skip GDEF marks. Preserve explicit pairs
            // involving a mark, including those in a kerning class.
            var normal: [String] = [], withMark: [String] = []
            for p in ordered {
                let exception = p.isLeftGroup != p.isRightGroup ? "enum " : ""
                let value = otRound(min(32767, max(-32768, p.value)))
                let rule: String
                if direction == .rightToLeft {
                    // Logical order starts at the physical right. Move both
                    // the origin and advance of that glyph by the adjustment.
                    rule = "\t\(exception)pos \(p.right) \(p.left) <\(value) 0 \(value) 0>;"
                } else {
                    rule = "\t\(exception)pos \(p.left) \(p.right) \(value);"
                }
                if markKeys.contains(p.left) || markKeys.contains(p.right) { withMark.append(rule) }
                else { normal.append(rule) }
            }
            if !normal.isEmpty && !markKeys.isEmpty { normal.insert("\tlookupflag IgnoreMarks;", at: 0) }
            if !withMark.isEmpty && !normal.isEmpty { withMark.insert("\tlookupflag 0;", at: 0) }
            return normal + withMark
        }
        var kern = kernRules(.leftToRight)
        let rtl = kernRules(.rightToLeft)
        if !rtl.isEmpty {
            for tag in rtlPositioningScripts {
                kern += ["\tscript \(tag);", "\tlanguage dflt exclude_dflt;"] + rtl
            }
        }
        if !kern.isEmpty { out += groupLines + ["feature kern {"] + kern + ["} kern;"] }

        if generatesVerticalKerning {
            let table = fileKerningTable(master: layerID, direction: .topToBottom)
            let code = verticalKerningCode(tables: [table])
            if !code.isEmpty { out += ["feature vkrn {", code, "} vkrn;"] }
        }

        // Mark attachment from (propagated) anchors.
        var marks: [String: [(glyph: String, x: Int, y: Int)]] = [:]   // anchor name → marks with "_name"
        var anchorsByGlyph: [String: [Anchor]] = [:]
        for glyph in glyphs where exported.contains(glyph.name) {
            guard let layer = glyph.layers.first(where: { $0.layerId == layerID }) else { continue }
            let anchors = propagatedAnchors(of: glyph, layer: layer)
            anchorsByGlyph[glyph.name] = anchors
            // Only nonspacing (or spacing combining) marks attach, as in glyphsLib's
            // GDEF: spacing accents such as "dieresis" keep "_top" but do not attach.
            for a in anchors where markGlyphs.contains(glyph.name) && a.name.hasPrefix("_") && a.name.count > 1 {
                marks[String(a.name.dropFirst()), default: []].append((glyph.name, otRound(a.x), otRound(a.y)))
            }
        }
        // A custom cursive feature or an explicitly disabled one wins.
        if !features.contains(where: { $0.tag == "curs" }),
           !featurePrefixes.contains(where: {
               !$0.disabled && $0.code.range(of: #"(?m)^\s*feature\s+curs\s*\{"#, options: .regularExpression) != nil
           }) {
            func anchor(_ value: Anchor?) -> String {
                guard let value else { return "<anchor NULL>" }
                return "<anchor \(otRound(value.x)) \(otRound(value.y))>"
            }
            var cursive: [String] = []
            for (name, anchors) in anchorsByGlyph.sorted(by: { $0.key < $1.key }) {
                let entry = anchors.first { $0.name == "entry" }
                let exit = anchors.first { $0.name == "exit" }
                if entry != nil || exit != nil {
                    cursive.append("\tpos cursive \(name) \(anchor(entry)) \(anchor(exit));")
                }
            }
            if !cursive.isEmpty {
                out += ["feature curs {", "\tlookupflag RightToLeft IgnoreMarks;"] + cursive + ["} curs;"]
            }
        }
        guard !marks.isEmpty else { return out.joined(separator: "\n") }
        for (name, list) in marks.sorted(by: { $0.key < $1.key }) {
            for m in list { out.append("markClass \(m.glyph) <anchor \(m.x) \(m.y)> @MC_\(name);") }
        }
        var markLines: [String] = [], mkmkLines: [String] = []
        for (glyph, anchors) in anchorsByGlyph.sorted(by: { $0.key < $1.key }) {
            let attach = anchors.filter { !$0.name.hasPrefix("_") && marks[$0.name] != nil }
            let ligatureAnchors = anchors.filter { a in
                guard let u = a.name.lastIndex(of: "_"), !a.name.hasPrefix("_") else { return false }
                return Int(a.name[a.name.index(after: u)...]) != nil && marks[String(a.name[..<u])] != nil
            }
            if markGlyphs.contains(glyph) {
                for a in attach {
                    mkmkLines.append("\tpos mark \(glyph) <anchor \(otRound(a.x)) \(otRound(a.y))> mark @MC_\(a.name);")
                }
            } else if !ligatureAnchors.isEmpty {
                // Ligature: one component per index, "<anchor NULL>" where an index lacks a class.
                let count = ligatureAnchors.compactMap { a in Int(a.name[a.name.index(after: a.name.lastIndex(of: "_")!)...]) }.max()!
                let classes = Set(ligatureAnchors.map { String($0.name[..<$0.name.lastIndex(of: "_")!]) }).sorted()
                let components = (1...count).map { index -> String in
                    classes.map { c in
                        if let a = ligatureAnchors.first(where: { $0.name == "\(c)_\(index)" }) {
                            return "<anchor \(otRound(a.x)) \(otRound(a.y))> mark @MC_\(c)"
                        }
                        return "<anchor NULL>"
                    }.joined(separator: " ")
                }
                markLines.append("\tpos ligature \(glyph) " + components.joined(separator: " ligComponent ") + ";")
            } else {
                for a in attach {
                    markLines.append("\tpos base \(glyph) <anchor \(otRound(a.x)) \(otRound(a.y))> mark @MC_\(a.name);")
                }
            }
        }
        if !markLines.isEmpty { out += ["feature mark {"] + markLines + ["} mark;"] }
        if !mkmkLines.isEmpty { out += ["feature mkmk {"] + mkmkLines + ["} mkmk;"] }
        return out.joined(separator: "\n")
    }
}
