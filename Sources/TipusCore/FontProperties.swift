import Foundation

/// Descriptive font properties as Glyphs 3 keeps them (`properties`: localized
/// ones with `values` per language, the others with a single `value`), with
/// the Glyphs 2 root keys as a fallback when reading.
public enum FontProperty: String, CaseIterable, Sendable {
    case designers, designerURL, manufacturers, manufacturerURL, copyrights, licenses, licenseURL,
         trademarks, descriptions, vendorID

    /// Localized properties hold one value per language.
    public var isLocalized: Bool { rawValue.hasSuffix("s") }

    /// The Glyphs 2 root key.
    var glyphs2Key: String {
        switch self {
        case .designers: return "designer"
        case .manufacturers: return "manufacturer"
        case .copyrights: return "copyright"
        case .licenses: return "license"
        case .trademarks: return "trademark"
        case .descriptions: return "description"
        default: return rawValue
        }
    }

    public var title: String {
        switch self {
        case .designers: return "Designer"
        case .designerURL: return "URL do designer"
        case .manufacturers: return "Fabricante"
        case .manufacturerURL: return "URL do fabricante"
        case .copyrights: return "Copyright"
        case .licenses: return "Licença"
        case .licenseURL: return "URL da licença"
        case .trademarks: return "Marca registrada"
        case .descriptions: return "Descrição"
        case .vendorID: return "ID do fabricante"
        }
    }
}

extension FontDocument {
    /// The default text of a property: "dflt" (else English, else the first)
    /// for localized ones; the Glyphs 2 key when there is no property.
    public func property(_ property: FontProperty) -> String? {
        for entry in extra["properties"]?.array ?? [] where entry.dict?["key"]?.text == property.rawValue {
            if let value = entry.dict?["value"]?.text { return value }
            let values = (entry.dict?["values"]?.array ?? []).compactMap(\.dict)
            let pick = ["dflt", "default", "ENG"].lazy.compactMap { l in values.first { $0["language"]?.text == l } }.first
                ?? values.first
            if let text = pick?["value"]?.text { return text }
        }
        return extra[property.glyphs2Key]?.text
    }

    /// Sets the default text of a property (nil or empty removes it). Other
    /// languages of a localized property are kept.
    public mutating func setProperty(_ property: FontProperty, _ text: String?) {
        var entries = extra["properties"]?.array ?? []
        let index = entries.firstIndex { $0.dict?["key"]?.text == property.rawValue }
        let text = text.flatMap { $0.isEmpty ? nil : $0 }
        // A Glyphs 2 root key would win over nothing else; the property replaces it.
        extra[property.glyphs2Key] = nil
        guard let text else {
            if let index {
                if property.isLocalized, var d = entries[index].dict, var values = d["values"]?.array {
                    values.removeAll { ["dflt", "default"].contains($0.dict?["language"]?.text ?? "") }
                    if values.isEmpty { entries.remove(at: index) } else { d["values"] = .array(values); entries[index] = .dict(d) }
                } else {
                    entries.remove(at: index)
                }
            }
            extra["properties"] = entries.isEmpty ? nil : .array(entries)
            return
        }
        var d = index.flatMap { entries[$0].dict } ?? ["key": .string(property.rawValue)]
        if property.isLocalized {
            var values = d["values"]?.array ?? []
            let dflt = PlistValue.dict(["language": .string("dflt"), "value": .string(text)])
            if let i = values.firstIndex(where: { ["dflt", "default"].contains($0.dict?["language"]?.text ?? "") }) {
                values[i] = dflt
            } else {
                values.insert(dflt, at: 0)
            }
            d["values"] = .array(values)
            d["value"] = nil
        } else {
            d["value"] = .string(text)
        }
        if let index { entries[index] = .dict(d) } else { entries.append(.dict(d)) }
        extra["properties"] = .array(entries)
    }

    /// The translations of a localized property: each language other than the
    /// default ("dflt"), in file order.
    public func propertyTranslations(_ property: FontProperty) -> [(language: String, value: String)] {
        property.isLocalized ? propertyTranslations(key: property.rawValue) : []
    }

    /// The translations of the localized property `key` ("familyNames" too).
    public func propertyTranslations(key: String) -> [(language: String, value: String)] {
        LocalizedProperty.translations(key, in: extra)
    }

    /// Replaces the translations of a localized property (empty texts and
    /// repeated languages are left out); the default text stays.
    public mutating func setPropertyTranslations(_ property: FontProperty, _ translations: [(language: String, value: String)]) {
        guard property.isLocalized else { return }
        // A Glyphs 2 root value becomes the default text of the property.
        let hasEntry = (extra["properties"]?.array ?? []).contains { $0.dict?["key"]?.text == property.rawValue }
        let old = hasEntry ? nil : extra[property.glyphs2Key]?.text
        if old != nil { extra[property.glyphs2Key] = nil }
        setPropertyTranslations(key: property.rawValue, translations, defaultText: old)
    }

    /// Replaces the translations of the localized property `key`; with
    /// `defaultText`, its "dflt" value is set to it too (the family name for
    /// "familyNames", so the property never stands without its default).
    public mutating func setPropertyTranslations(key: String, _ translations: [(language: String, value: String)],
                                                 defaultText: String? = nil) {
        LocalizedProperty.replace(key, in: &extra, with: translations, defaultText: defaultText)
    }

    /// OpenType language tags a translation can use (those the export writes
    /// to the name table).
    public static var propertyLanguages: [String] { ExportParameters.languageIDs.keys.sorted() }

    /// The file's `date` ("2024-01-31 12:00:00 +0000"), as text.
    public var dateText: String? {
        get { extra["date"]?.text }
        set { extra["date"] = newValue.flatMap { $0.isEmpty ? nil : .string($0) } }
    }
}


enum LocalizedProperty {
    static func translations(_ key: String, in extra: PlistExtras) -> [(language: String, value: String)] {
        guard let entry = (extra["properties"]?.array ?? []).first(where: { $0.dict?["key"]?.text == key }) else { return [] }
        return (entry.dict?["values"]?.array ?? []).compactMap { v in
            guard let language = v.dict?["language"]?.text, !["dflt", "default"].contains(language),
                  let text = v.dict?["value"]?.text else { return nil }
            return (language, text)
        }
    }

    static func replace(_ key: String, in extra: inout PlistExtras,
                        with translations: [(language: String, value: String)], defaultText: String?) {
        var entries = extra["properties"]?.array ?? []
        let index = entries.firstIndex { $0.dict?["key"]?.text == key }
        var d = index.flatMap { entries[$0].dict } ?? ["key": .string(key)]
        var values = (d["values"]?.array ?? []).filter { ["dflt", "default"].contains($0.dict?["language"]?.text ?? "") }
        if let defaultText, !translations.isEmpty || !values.isEmpty {
            values = [.dict(["language": .string("dflt"), "value": .string(defaultText)])]
        }
        if let single = d["value"] { values = [.dict(["language": .string("dflt"), "value": single])] }
        var seen = Set<String>()
        for t in translations {
            let language = t.language.trimmingCharacters(in: .whitespaces)
            guard !language.isEmpty, !t.value.isEmpty, !["dflt", "default"].contains(language),
                  seen.insert(language).inserted else { continue }
            values.append(.dict(["language": .string(language), "value": .string(t.value)]))
        }
        d["value"] = nil
        d["values"] = .array(values)
        if values.isEmpty {
            if let index { entries.remove(at: index) }
        } else if let index {
            entries[index] = .dict(d)
        } else {
            entries.append(.dict(d))
        }
        extra["properties"] = entries.isEmpty ? nil : .array(entries)
    }
}

extension Instance {
    public var styleTranslations: [(language: String, value: String)] {
        get { LocalizedProperty.translations("styleNames", in: extra) }
        set { LocalizedProperty.replace("styleNames", in: &extra, with: newValue, defaultText: nil) }
    }
}
