import Foundation

extension Feature {
    /// Stylistic sets are the OpenType features that admit a featureNames block.
    private var isStylisticSet: Bool {
        guard tag.utf8.count == 4, tag.hasPrefix("ss"), let n = Int(tag.suffix(2)) else { return false }
        return (1...20).contains(n) && tag == String(format: "ss%02d", n)
    }

    // Skip comments and quoted literals when locating an actual FEA block.
    private static let blockPattern = try! NSRegularExpression(pattern:
        ##"#[^\r\n]*|"[^"]*"|\b(featureNames\s*\{((?:[^"#{}]|"[^"]*"|#[^\r\n]*)*)\}\s*;)"##)
    private static let statementPattern = try! NSRegularExpression(pattern:
        ##"\s+|#[^\r\n]*|;|\bname\s+(?:(\w+)\s+(?:(\w+)\s+(\w+)\s+)?)?"([^"]*)"\s*;"##)

    private static func nameBlock(in text: String) -> (block: String, body: String)? {
        guard text.contains("featureNames") else { return nil }
        let source = text as NSString
        for match in blockPattern.matches(in: text, range: NSRange(location: 0, length: source.length))
        where match.range(at: 1).location != NSNotFound {
            return (source.substring(with: match.range(at: 1)), source.substring(with: match.range(at: 2)))
        }
        return nil
    }

    var inlineNameBlock: String? { Self.nameBlock(in: code)?.block }

    /// Keep the original editorial notes. Convert legacy name directives once
    /// on import, so subsequent edits to the v3 labels take precedence.
    mutating func readLegacyNames() {
        guard isStylisticSet, extra["labels"] == nil, let notes = extra["notes"]?.string else { return }
        guard inlineNameBlock == nil else { return }
        if let found = Self.nameBlock(in: notes) {
            if let labels = Self.labels(from: found.body) {
                extra["labels"] = .array(labels)
            } else {
                // A Macintosh name or an unmapped language can still be compiled
                // verbatim in the feature code; a v3 label cannot represent it.
                code = found.block + "\n" + code
            }
        } else if let first = notes.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).first,
                  first.hasPrefix("Name: "), first.count > 6 {
            extra["labels"] = .array([Self.label("dflt", String(first.dropFirst(6)))])
        }
    }

    public var canEditFeatureNames: Bool { isStylisticSet && inlineNameBlock == nil }

    public var nameTranslations: [(language: String, value: String)] {
        get {
            (extra["labels"]?.array ?? []).compactMap { item in
                guard let value = item.dict?["value"]?.string else { return nil }
                return (item.dict?["language"]?.text ?? "dflt", value)
            }
        }
        set {
            guard !nameTranslations.elementsEqual(newValue, by: { $0 == $1 }) else { return }
            let old = extra["labels"]?.array ?? []
            let updated: [PlistValue] = newValue.filter { !$0.value.isEmpty }.map { entry in
                var d = old.first { $0.dict?["language"]?.text == entry.language }?.dict ?? [:]
                d["language"] = .string(entry.language)
                d["value"] = .string(entry.value)
                return .dict(d)
            }
            extra["labels"] = updated.isEmpty ? nil : .array(updated)
        }
    }

    private static func label(_ language: String, _ value: String) -> PlistValue {
        .dict(["language": .string(language), "value": .string(value)])
    }

    private static func labels(from body: String) -> [PlistValue]? {
        let source = body as NSString
        var offset = 0
        var labels: [PlistValue] = []
        for match in statementPattern.matches(in: body, range: NSRange(location: 0, length: source.length)) {
            guard match.range.location == offset else { return nil }
            offset = NSMaxRange(match.range)
            guard match.range(at: 4).location != NSNotFound else { continue }
            func number(_ group: Int, default fallback: UInt16) -> UInt16? {
                guard match.range(at: group).location != NSNotFound else { return fallback }
                let token = source.substring(with: match.range(at: group))
                if token.lowercased().hasPrefix("0x") { return UInt16(token.dropFirst(2), radix: 16) }
                return UInt16(token, radix: token.hasPrefix("0") ? 8 : 10)
            }
            guard number(1, default: 3) == 3, number(2, default: 1) == 1,
                  let id = number(3, default: 0x409), let name = decodedName(source.substring(with: match.range(at: 4)))
            else { return nil }
            let tag = match.range(at: 3).location == NSNotFound ? "dflt" : ExportParameters.languageIDs.first { $0.value == id }?.key
            guard let tag else { return nil }
            labels.append(label(tag, name))
        }
        return offset == source.length && !labels.isEmpty ? labels : nil
    }

    private static func decodedName(_ raw: String) -> String? {
        let units = Array(raw.utf16)
        var decoded: [UInt16] = []
        var i = 0
        while i < units.count {
            if units[i] == 92 {
                guard i + 4 < units.count,
                      let value = UInt16(String(decoding: units[i+1...i+4], as: UTF16.self), radix: 16) else { return nil }
                decoded.append(value)
                i += 5
            } else {
                decoded.append(units[i])
                i += 1
            }
        }
        let value = String(decoding: decoded, as: UTF16.self)
        return value.utf16.elementsEqual(decoded) ? value : nil
    }

    /// Emit generated lines ahead of the user's code for accurate compiler diagnostics.
    var featureNameLines: [String] {
        guard isStylisticSet, let labels = extra["labels"]?.array, inlineNameBlock == nil else { return [] }
        var lines: [String] = []
        for label in labels {
            guard let d = label.dict, let value = d["value"]?.string, !value.isEmpty else { continue }
            let lang = d["language"]?.text ?? "dflt"
            let prefix: String
            if lang == "dflt" { prefix = "name" }
            else if let id = ExportParameters.languageIDs[lang] { prefix = String(format: "name 3 1 0x%04X", id) }
            else { continue }
            let escaped = value.unicodeScalars.map { scalar in
                if scalar == "\\" || scalar == "\"" || scalar.value < 32 {
                    return String(format: "\\%04X", scalar.value)
                }
                return String(scalar)
            }.joined()
            lines.append("  \(prefix) \"\(escaped)\";")
        }
        return lines.isEmpty ? [] : ["featureNames {"] + lines + ["};"]
    }
}
