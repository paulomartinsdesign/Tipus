import Foundation

// Instance custom parameters that change an instance's features and encoding
// at export, as the Glyphs Handbook describes them: Replace/Remove Feature,
// Class and Prefix, and Reencode Glyphs ("name=hex", glyphsLib's reading).

extension FontDocument {

    /// Values of every active custom parameter of `instance` named `name`.
    static func instanceParameters(_ instance: Instance, _ name: String) -> [PlistValue] {
        (instance.extra["customParameters"]?.array ?? []).compactMap(\.dict)
            .filter { $0["name"]?.text == name && $0["disabled"]?.text != "1" }
            .compactMap { $0["value"] }
    }

    /// Applies the instance's feature and encoding parameters to this (instance) font.
    mutating func applyInstanceParameters(_ instance: Instance) {
        func split(_ value: PlistValue) -> (String, String)? {
            guard let text = value.text, let semicolon = text.firstIndex(of: ";") else { return nil }
            return (text[..<semicolon].trimmingCharacters(in: .whitespaces),
                    String(text[text.index(after: semicolon)...]).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        func names(_ value: PlistValue) -> [String] {
            value.array?.compactMap(\.text) ?? value.text.map { $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } } ?? []
        }
        for (tag, code) in Self.instanceParameters(instance, "Replace Feature").compactMap(split) {
            for i in features.indices where features[i].tag == tag { features[i].code = code; features[i].automatic = false }
        }
        for (name, code) in Self.instanceParameters(instance, "Replace Class").compactMap(split) {
            for i in classes.indices where classes[i].name == name { classes[i].code = code; classes[i].automatic = false }
        }
        for (name, code) in Self.instanceParameters(instance, "Replace Prefix").compactMap(split) {
            for i in featurePrefixes.indices where featurePrefixes[i].name == name { featurePrefixes[i].code = code }
        }
        let removedFeatures = Set(Self.instanceParameters(instance, "Remove Features").flatMap(names))
        features.removeAll { removedFeatures.contains($0.tag) }
        let removedClasses = Set(Self.instanceParameters(instance, "Remove Classes").flatMap(names))
        classes.removeAll { removedClasses.contains($0.name) }
        let removedPrefixes = Set(Self.instanceParameters(instance, "Remove Prefixes").flatMap(names))
        featurePrefixes.removeAll { removedPrefixes.contains($0.name) }

        // Reencode Glyphs: "name=hex" gives the glyph that code (taking it from
        // any other glyph); "name=" leaves it without one.
        // Main code → glyph, taken once before any change (as glyphsLib does).
        var owner: [UInt32: Int] = [:]
        for g in glyphs.indices { if let code = glyphs[g].unicodes.first, owner[code] == nil { owner[code] = g } }
        for entry in Self.instanceParameters(instance, "Reencode Glyphs").flatMap(names) {
            let parts = entry.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 2, let g = glyphIndex(named: parts[0].trimmingCharacters(in: .whitespaces)) else { continue }
            let hex = parts[1].trimmingCharacters(in: .whitespaces)
            if hex.isEmpty { glyphs[g].unicodes = []; continue }
            guard let code = UInt32(hex, radix: 16) else { continue }
            // As glyphsLib (via ufoLib2) does: the glyph whose main code it was
            // loses its codes; the glyph gets it first, keeping its others.
            if let other = owner[code] { glyphs[other].unicodes = [] }
            glyphs[g].unicodes = [code] + glyphs[g].unicodes.filter { $0 != code }
        }
    }
}
