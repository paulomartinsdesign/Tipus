import Foundation

/// A custom parameter of the font (Font Info → custom parameters).
public struct CustomParameter: Equatable, Sendable {
    public var name: String
    public var value: PlistValue
    public var disabled: Bool
    // Preserve per-entry extension data, including repeated parameter names.
    // The record follows the row when it is moved or renamed in Font Info.
    fileprivate var source: PlistExtras = [:]

    fileprivate var record: PlistValue {
        var d = source
        if d["name"]?.text != name { d["name"] = .string(name) }
        if d["value"] != nil || value != .string("") || source.isEmpty { d["value"] = value }
        if (d["disabled"]?.text == "1") != disabled {
            d["disabled"] = disabled ? .number("1") : nil
        }
        return .dict(d)
    }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.record == rhs.record }

    public init(name: String, value: PlistValue, disabled: Bool = false) {
        self.name = name
        self.value = value
        self.disabled = disabled
    }
}

extension PlistValue {
    /// The value as text to edit: strings and numbers as they are, arrays and
    /// dictionaries in OpenStep notation on one line.
    public var editingText: String {
        switch self {
        case .string(let s), .number(let s): return s
        default: return OpenStepWriter.inline(anyValue)
        }
    }

    /// Reads edited text: OpenStep `( … )` or `{ … }` when it parses, a number
    /// when it reads as one, else a string.
    public init(editingText text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = trimmed.first, ["(", "{", "<", "\""].contains(first),
           let parsed = (try? OpenStepParser.parse(Data("{v = \(trimmed);}".utf8))) as? [String: Any],
           parsed.count == 1, let value = parsed["v"].flatMap(PlistValue.init) {
            self = value
        } else if PlistNumber.looksNumeric(trimmed), Double(trimmed)?.isFinite == true {
            self = .number(trimmed)
        } else {
            self = .string(text)
        }
    }
}

enum CustomParameterList {
    static func read(_ extra: PlistExtras) -> [CustomParameter] {
        (extra["customParameters"]?.array ?? []).compactMap(\.dict).compactMap { d in
            guard let name = d["name"]?.text, !name.isEmpty else { return nil }
            var parameter = CustomParameter(name: name, value: d["value"] ?? .string(""), disabled: d["disabled"]?.text == "1")
            parameter.source = d
            return parameter
        }
    }

    static func write(_ parameters: [CustomParameter], into extra: inout PlistExtras) {
        var entries = parameters.filter { !$0.name.isEmpty }.map(\.record)
        // Opaque records have no editable row. Keep their original positions.
        for (index, item) in (extra["customParameters"]?.array ?? []).enumerated()
        where item.dict?["name"]?.text?.isEmpty != false {
            entries.insert(item, at: min(index, entries.count))
        }
        extra["customParameters"] = entries.isEmpty ? nil : .array(entries)
    }
}

extension FontDocument {
    /// The font's custom parameters in file order.
    public var customParameters: [CustomParameter] {
        get { CustomParameterList.read(extra) }
        set { CustomParameterList.write(newValue, into: &extra) }
    }
}

extension FontMaster {
    /// The master's custom parameters in file order.
    public var customParameters: [CustomParameter] {
        get { CustomParameterList.read(extra) }
        set { CustomParameterList.write(newValue, into: &extra) }
    }
}

extension Instance {
    /// The instance's custom parameters in file order.
    public var customParameters: [CustomParameter] {
        get { CustomParameterList.read(extra) }
        set { CustomParameterList.write(newValue, into: &extra) }
    }
}

extension CustomParameter {
    /// Custom parameter suggestions, using the names stored in Glyphs files.
    /// Includes parameters supported by the editor, glyphsLib and the native exporter.
    public static let knownNames: [String] = [
        "Axes", "Axis Location", "Axis Mappings", "blueScale", "blueShift", "codePageRanges", "Color Palettes",
        "compatibleFullName", "description", "Disable Last Change", "Don't use Production Names",
        "EditView Line Height", "Export STAT Table", "Feature for Feature Variations", "familyName", "fileName", "Filter", "Fit Curve Panel Settings", "fsType",
        "GASP Table", "glyphOrder", "Has WWS Names", "hheaAscender", "hheaDescender", "hheaLineGap",
        "isFixedPitch", "license", "licenseURL", "Link Metrics With First Master", "Link Metrics With Master",
        "macintoshFONDFamilyID", "macintoshFONDName", "Master Name", "meta Table", "Name Table Entry",
        "openTypeHeadFlags", "openTypeHeadLowestRecPPEM", "openTypeHheaCaretOffset", "openTypeHheaCaretSlopeRise",
        "openTypeHheaCaretSlopeRun", "openTypeOS2FamilyClass", "openTypeVheaCaretOffset",
        "openTypeVheaCaretSlopeRise", "openTypeVheaCaretSlopeRun", "panose", "postscriptBlueFuzz",
        "postscriptDefaultCharacter", "postscriptDefaultWidthX", "postscriptFamilyBlues",
        "postscriptFamilyOtherBlues", "postscriptFontName", "postscriptForceBold", "postscriptFullName",
        "postscriptNominalWidthX", "postscriptSlantAngle", "postscriptUniqueID", "postscriptWeightName",
        "postscriptWindowsCharacterSet", "preferredFamilyName", "preferredSubfamilyName", "PreFilter",
        "Reencode Glyphs", "Remove Classes", "Remove Features", "Remove Prefixes", "Rename Glyphs",
        "Replace Class", "Replace Feature", "Replace Prefix", "sampleText", "strikeoutPosition", "strikeoutSize",
        "styleMapFamilyName", "styleMapStyleName", "subscriptXOffset", "subscriptXSize", "subscriptYOffset",
        "subscriptYSize", "superscriptXOffset", "superscriptXSize", "superscriptYOffset", "superscriptYSize",
        "trademark", "TTFAutohint options", "typoAscender", "typoDescender", "typoLineGap", "underlinePosition",
        "underlineThickness", "unicodeRanges", "uniqueID", "Use Typo Metrics", "Variable Font Origin",
        "vendorID", "versionString", "vheaVertAscender", "vheaVertDescender", "vheaVertLineGap",
        "vheaVertTypoAscender", "vheaVertTypoDescender", "vheaVertTypoLineGap", "Virtual Master",
        "weightClass", "widthClass", WOFFMetadata.parameter, "winAscent", "winDescent", "WWSFamilyName", "WWSSubfamilyName",
    ]

    /// Known names that start with (or, failing that, contain) `text`, ignoring case.
    public static func suggestions(for text: String) -> [String] {
        let q = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return knownNames }
        let starts = knownNames.filter { $0.lowercased().hasPrefix(q) }
        return starts + knownNames.filter { !$0.lowercased().hasPrefix(q) && $0.lowercased().contains(q) }
    }
}
