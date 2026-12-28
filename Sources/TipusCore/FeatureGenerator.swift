import Foundation

/// OpenType feature code generated from glyph names, following the naming
/// conventions the Glyphs Handbook describes for automatic features: suffixes
/// (.sc, .case, .ss01, .osf…), ligature names (f_f_i) and .loclXXX variants.
extension FontDocument {

    /// Suffix → feature tag for one-to-one substitutions.
    static let suffixFeatures: [(suffix: String, tag: String)] = [
        ("case", "case"), ("sups", "sups"), ("superior", "sups"), ("subs", "subs"),
        ("sinf", "sinf"), ("inf", "sinf"), ("numr", "numr"), ("dnom", "dnom"), ("ordn", "ordn"),
        ("lf", "lnum"), ("osf", "onum"), ("tf", "tnum"), ("pf", "pnum"), ("salt", "salt"),
        ("zero", "zero"), ("titl", "titl"), ("c2sc", "c2sc"), ("hist", "hist"),
    ]

    /// Order in which generated features are listed (and compiled).
    static let featureOrder = ["aalt", "ccmp", "locl", "subs", "sinf", "sups", "numr", "dnom", "frac",
                               "ordn", "case", "liga", "dlig", "hlig", "zero", "hist", "titl",
                               "smcp", "c2sc", "salt"]
        + (1...20).map { String(format: "ss%02d", $0) } + (1...99).map { String(format: "cv%02d", $0) }
        + ["lnum", "pnum", "tnum", "onum"]

    /// Features the glyph names call for, with their code. A manual (non
    /// automatic) feature with the same tag is left to the designer.
    public func automaticFeatures() -> (prefixes: [FeaturePrefix], features: [Feature]) {
        let names = Set(glyphs.filter(\.export).map(\.name))
        var subs: [String: [(String, String)]] = [:]   // tag → (from, to)
        var ligatures: [String: [([String], String)]] = [:]
        var locl: [String: [(String, String)]] = [:]   // OpenType language → (from, to)

        for name in names.sorted() {
            let dot = name.firstIndex(of: ".")
            let base = dot.map { String(name[..<$0]) } ?? name
            let suffix = dot.map { String(name[name.index(after: $0)...]) } ?? ""
            // Ligatures: f_f_i (liga) or f_f_i.dlig (dlig), when every part exists.
            if base.contains("_"), !base.hasPrefix("_"), suffix.isEmpty || suffix == "dlig" || suffix == "hlig" {
                let parts = base.split(separator: "_").map(String.init)
                if parts.allSatisfy(names.contains) {
                    ligatures[suffix.isEmpty ? "liga" : suffix, default: []].append((parts, name))
                }
                continue
            }
            guard !suffix.isEmpty else { continue }
            if suffix.hasPrefix("locl"), suffix.count > 4, names.contains(base) {
                locl[String(suffix.dropFirst(4)), default: []].append((base, name))
                continue
            }
            if suffix == "sc" {
                let info = GlyphData.info(forName: base)
                if info.subCategory == "Lowercase", names.contains(base) {
                    subs["smcp", default: []].append((base, name))
                } else if info.subCategory == "Uppercase", names.contains(base) {
                    subs["c2sc", default: []].append((base, name)) // a capital's own small cap
                }
                continue
            }
            if suffix.range(of: #"^(ss[0-2][0-9]|cv[0-9][0-9])$"#, options: .regularExpression) != nil,
               names.contains(base) {
                subs[suffix, default: []].append((base, name))
                continue
            }
            if let tag = Self.suffixFeatures.first(where: { $0.suffix == suffix })?.tag, names.contains(base) {
                subs[tag, default: []].append((base, name))
            }
        }
        // Lowercase small caps also serve c2sc when the capital has no .sc of its own.
        if let lower = subs["smcp"] {
            for (from, to) in lower {
                guard let code = GlyphData.unicode(forName: from),
                      let upper = Unicode.Scalar(code).map({ String($0).uppercased() }),
                      upper.unicodeScalars.count == 1, let upperCode = upper.unicodeScalars.first?.value,
                      upperCode != code else { continue }
                let capital = GlyphData.name(for: upperCode)
                if names.contains(capital), !(subs["c2sc"] ?? []).contains(where: { $0.0 == capital }) {
                    subs["c2sc", default: []].append((capital, to))
                }
            }
        }

        var code: [String: String] = [:]
        for (tag, pairs) in subs {
            code[tag] = pairs.sorted { $0.0 < $1.0 }.map { "sub \($0.0) by \($0.1);" }.joined(separator: "\n")
        }
        for (tag, ligs) in ligatures {
            // Longer ligatures first, so f f i wins over f f.
            code[tag] = ligs.sorted { ($0.0.count, $0.1) > ($1.0.count, $1.1) }
                .map { "sub \($0.0.joined(separator: " ")) by \($0.1);" }.joined(separator: "\n")
        }
        var prefixes: [FeaturePrefix] = []
        if !locl.isEmpty {
            var systems = ["languagesystem DFLT dflt;"]
            var lines: [String] = []
            for (language, pairs) in locl.sorted(by: { $0.key < $1.key }) {
                let script = Self.openTypeScript(for: pairs[0].0)
                if !systems.contains("languagesystem \(script) dflt;") { systems.append("languagesystem \(script) dflt;") }
                systems.append("languagesystem \(script) \(language);")
                lines.append("script \(script);\nlanguage \(language);")
                lines += pairs.map { "sub \($0.0) by \($0.1);" }
            }
            code["locl"] = lines.joined(separator: "\n")
            var prefix = FeaturePrefix(name: "Languagesystems", code: systems.joined(separator: "\n"))
            prefix.automatic = true
            prefixes.append(prefix)
        }
        if let frac = fractionCode(names: names) { code["frac"] = frac }
        if let ccmp = ccmpCode(names: names) { code["ccmp"] = ccmp }
        if let ordn = ordnCode(names: names) {
            code["ordn"] = [code["ordn"], ordn].compactMap { $0 }.joined(separator: "\n")
        }
        // aalt lists the substitution features: the font's own in their order, then new ones.
        let notAlternates: Set<String> = ["liga", "dlig", "hlig", "locl", "frac", "aalt", "ccmp", "ordn", "kern", "mark", "mkmk"]
        let candidates = Set(Self.featureOrder).subtracting(notAlternates)
        var alternates = features.filter { !$0.disabled && candidates.contains($0.tag) }.map(\.tag)
        alternates += Self.featureOrder.filter { code[$0] != nil && candidates.contains($0) && !alternates.contains($0) }
        if !alternates.isEmpty { code["aalt"] = alternates.map { "feature \($0);" }.joined(separator: "\n") }

        let manual = Set(features.filter { !$0.automatic }.map(\.tag))
        let tags = Self.featureOrder.filter { code[$0] != nil && !manual.contains($0) }
        let generated = tags.map { tag -> Feature in
            var feature = Feature(tag: tag, code: code[tag]!)
            feature.automatic = true
            return feature
        }
        return (prefixes, generated)
    }

    /// frac from figure .numr/.dnom variants and the fraction slash (a common
    /// three-lookup recipe: slash → fraction, figures before it up, after it down).
    private func fractionCode(names: Set<String>) -> String? {
        let figures = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine"]
            .filter { names.contains($0) && names.contains($0 + ".numr") && names.contains($0 + ".dnom") }
        guard !figures.isEmpty, names.contains("fraction") else { return nil }
        let plain = "[" + figures.joined(separator: " ") + "]"
        let numr = "[" + figures.map { $0 + ".numr" }.joined(separator: " ") + "]"
        let dnom = "[" + figures.map { $0 + ".dnom" }.joined(separator: " ") + "]"
        var lines: [String] = []
        if names.contains("slash") { lines.append("lookup FRAC {\n\tsub slash by fraction;\n} FRAC;") }
        lines.append("lookup UP {\n\tsub \(plain) by \(numr);\n} UP;")
        lines.append("lookup DOWN {\n\tsub fraction \(numr)' by \(dnom);\n\tsub \(dnom) \(numr)' by \(dnom);\n} DOWN;")
        return lines.joined(separator: "\n")
    }

    /// ccmp: i and j turn dotless before a top mark (Handbook, automatic
    /// feature generation). Top marks are the exporting marks with a `_top`
    /// anchor in the first master; other marks between them are skipped.
    private func ccmpCode(names: Set<String>) -> String? {
        let dotless = [("i", ["idotless", "dotlessi"]), ("j", ["jdotless", "dotlessj"])].compactMap { base, forms in
            names.contains(base) ? forms.first(where: names.contains).map { (base, $0) } : nil
        }
        guard !dotless.isEmpty, let master = primaryMaster?.id else { return nil }
        let marks = names.sorted().filter { name in
            GlyphData.info(forName: name).category == "Mark"
                && glyph(named: name)?.layer(for: master)?.anchors.contains { $0.name == "_top" } == true
        }
        guard !marks.isEmpty else { return nil }
        return (["@CombiningTopAccents = [\(marks.joined(separator: " "))];",
                 "lookupflag UseMarkFilteringSet @CombiningTopAccents;"]
            + dotless.map { "sub \($0.0)' @CombiningTopAccents by \($0.1);" }).joined(separator: "\n")
    }

    /// ordn: with the figures, ordfeminine, ordmasculine and numero all there
    /// (Handbook), a or o after a figure become the ordinal indicators and
    /// "No." becomes numero. The substitutions are Tipus's own recipe.
    private func ordnCode(names: Set<String>) -> String? {
        let figures = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine"]
        guard figures.allSatisfy(names.contains),
              ["ordfeminine", "ordmasculine", "numero"].allSatisfy(names.contains) else { return nil }
        let digits = "[" + figures.joined(separator: " ") + "]"
        var lines: [String] = []
        for (letters, ordinal) in [(["A", "a"], "ordfeminine"), (["O", "o"], "ordmasculine")] {
            let present = letters.filter(names.contains)
            if !present.isEmpty { lines.append("sub \(digits) [\(present.joined(separator: " "))]' by \(ordinal);") }
        }
        if ["N", "o", "period"].allSatisfy(names.contains) { lines.append("sub N o period by numero;") }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    static func openTypeScript(for glyphName: String) -> String {
        switch GlyphData.info(forName: glyphName).script {
        case "Cyrillic": return "cyrl"
        case "Greek": return "grek"
        case "Arabic": return "arab"
        case "Hebrew": return "hebr"
        case "Devanagari": return "dev2"
        default: return "latn"
        }
    }

    /// Regenerates automatic features and prefixes: existing automatic ones get
    /// the new code in place or are removed when no longer called for; new ones
    /// are added (aalt first, the others at the end in the usual order). Manual
    /// features keep their code and position.
    public mutating func updateAutomaticFeatures() {
        updateAutomaticFeatures(addingNew: true)
    }

    /// The font as it is exported: features, prefixes and classes marked
    /// automatic get fresh code (and go when no longer called for), so the
    /// output follows the glyphs even when "Update" was not pressed; features
    /// the font does not have yet are not added.
    public func refreshingAutomaticFeatures() -> FontDocument {
        guard features.contains(where: \.automatic) || featurePrefixes.contains(where: \.automatic)
                || classes.contains(where: \.automatic) else { return self }
        var copy = self
        copy.updateAutomaticFeatures(addingNew: false)
        return copy
    }

    mutating func updateAutomaticFeatures(addingNew: Bool) {
        let generated = automaticFeatures()
        let byTag = Dictionary(uniqueKeysWithValues: generated.features.map { ($0.tag, $0) })
        var result: [Feature] = features.compactMap { feature in
            guard feature.automatic else { return feature }
            guard let new = byTag[feature.tag] else { return nil }
            var updated = feature
            updated.code = (feature.inlineNameBlock.map { $0 + "\n" } ?? "") + new.code
            return updated
        }
        for feature in generated.features where addingNew && !result.contains(where: { $0.tag == feature.tag }) {
            if feature.tag == "aalt" { result.insert(feature, at: 0) } else { result.append(feature) }
        }
        features = result
        let generatedNames = Set(generated.prefixes.map(\.name))
        var prefixes = featurePrefixes.filter { !$0.automatic || generatedNames.contains($0.name) }
        for prefix in generated.prefixes {
            if let i = prefixes.firstIndex(where: { $0.automatic && $0.name == prefix.name }) {
                prefixes[i].code = prefix.code
            } else if addingNew {
                prefixes.insert(prefix, at: 0)
            }
        }
        featurePrefixes = prefixes
        // An automatic "All" class holds every exporting glyph (Glyphs Handbook).
        for i in classes.indices where classes[i].automatic && classes[i].name == "All" {
            classes[i].code = glyphs.filter(\.export).map(\.name).joined(separator: " ")
        }
    }

    /// Adds the automatic "All" class (every exporting glyph), which Glyphs
    /// can generate but does not add by itself.
    public mutating func addAllClass() {
        guard !classes.contains(where: { $0.name == "All" }) else { return }
        var all = GlyphClass(name: "All", code: "")
        all.automatic = true
        classes.insert(all, at: 0)
        updateAutomaticFeatures()
    }
}
