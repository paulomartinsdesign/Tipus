import Foundation

/// UFO data the model has no place for (the rest of fontinfo and lib, other
/// groups, glyph libs, the UFO's file name), kept as plist bytes in userData so
/// saving back to UFO/DesignSpace writes it again. Glyphs files carry it along.
enum UFOStash {
    static let fontInfo = "org.tipus.editor.ufo.fontinfo"
    static let lib = "org.tipus.editor.ufo.lib"
    static let groups = "org.tipus.editor.ufo.groups"
    static let glyphLib = "org.tipus.editor.ufo.glif.lib"
    static let fileName = "org.tipus.editor.ufo.filename"
    /// The `<note>` of a glyph in a non-default UFO layer ("" when it has none);
    /// the glyph's own note is the default layer's.
    static let layerNote = "org.tipus.editor.ufo.glif.note"
    /// DesignSpace data: the document's lib, its format, elements the model
    /// does not read (labels, variable-fonts…) and each axis's extra children.
    static let designspaceLib = "org.tipus.editor.designspace.lib"
    static let designspaceXML = "org.tipus.editor.designspace.xml"
    /// An instance's other attributes and child elements (lib, localized names…).
    static let designspaceInstance = "org.tipus.editor.designspace.instance"

    static func legacy(_ key: String) -> String {
        key.replacingOccurrences(of: "org.tipus.editor.", with: "com.glyphsclone.", options: .anchored)
    }

    static func get(_ extra: PlistExtras, _ key: String) -> Any? {
        let data = extra["userData"]?.dict
        switch data?[key] ?? data?[legacy(key)] {
        case .data(let data)?: return try? PropertyListSerialization.propertyList(from: data, format: nil)
        case .string(let s)?: return s
        default: return nil
        }
    }

    static func set(_ extra: inout PlistExtras, _ key: String, _ value: Any?) {
        var user = extra["userData"]?.dict ?? [:]
        user.removeValue(forKey: legacy(key))
        if let s = value as? String {
            user[key] = .string(s)
        } else if let value, !((value as? [String: Any])?.isEmpty ?? false),
                  let data = try? PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0) {
            user[key] = .data(data)
        } else {
            user[key] = nil
        }
        extra["userData"] = user.isEmpty ? nil : .dict(user)
    }

    /// `<dict>…</dict>` of a plist dictionary, for a GLIF `<lib>`.
    static func xmlDict(_ dict: [String: Any]) -> String? {
        guard !dict.isEmpty, let data = try? PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0),
              let text = String(data: data, encoding: .utf8),
              let start = text.range(of: "<dict>"), let end = text.range(of: "</dict>", options: .backwards) else { return nil }
        return String(text[start.lowerBound..<end.upperBound])
    }
}
