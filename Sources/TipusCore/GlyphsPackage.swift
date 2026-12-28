import Foundation

/// Glyphs 3 packages (`.glyphspackage`): a folder with `fontinfo.plist` (the
/// font without its glyphs), `glyphs/*.glyph` (one glyph each), `order.plist`
/// (glyph order) and `UIState.plist` (display strings).
public enum GlyphsPackage {

    /// Top-level keys that live in `UIState.plist`.
    static let uiStateKeys: Set<String> = ["displayStrings", "DisplayStrings"]

    public static func read(url: URL) throws -> FontDocument {
        let fm = FileManager.default
        guard let info = try OpenStepParser.parse(Data(contentsOf: url.appendingPathComponent("fontinfo.plist")))
                as? [String: Any] else { throw GlyphsFileError.missingRoot }
        var root = info
        let orderURL = url.appendingPathComponent("order.plist")
        let order = fm.fileExists(atPath: orderURL.path)
            ? (try OpenStepParser.parse(Data(contentsOf: orderURL)) as? [Any])?.compactMap { $0 as? String } ?? []
            : []
        let uiURL = url.appendingPathComponent("UIState.plist")
        if fm.fileExists(atPath: uiURL.path), let ui = try OpenStepParser.parse(Data(contentsOf: uiURL)) as? [String: Any] {
            for (key, value) in ui where uiStateKeys.contains(key) { root["DisplayStrings"] = value }
        }
        let glyphsDir = url.appendingPathComponent("glyphs")
        let files = try fm.contentsOfDirectory(at: glyphsDir, includingPropertiesForKeys: nil)
        var glyphs: [[String: Any]] = []
        for file in files where file.pathExtension == "glyph" {
            guard let glyph = try OpenStepParser.parse(Data(contentsOf: file)) as? [String: Any] else {
                throw GlyphsFileError.invalidPlist
            }
            glyphs.append(glyph)
        }
        // Glyph order from order.plist; glyphs missing from it follow by name.
        let position = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        func key(_ g: [String: Any]) -> (Int, String) {
            let name = GlyphsFile.string(g["glyphname"]) ?? ""
            return (position[name] ?? Int.max, name)
        }
        root["glyphs"] = glyphs.sorted { key($0) < key($1) }
        try readFormat4Parts(url, into: &root)
        return try GlyphsFile.checkedDocument(root)
    }

    /// Format 4 packages keep kerning, the font note and feature code in their
    /// own files (GlyphsSDK format 4 specification): kerning.plist, note.md and
    /// features/*.fea ("_" prefixes, "@" classes, tags; ".2", ".3" when a name
    /// repeats). Entries the font info lists get their code from the files; files
    /// it does not list are added by kind, in name order. Absent in format 3.
    static func readFormat4Parts(_ url: URL, into root: inout [String: Any]) throws {
        let fm = FileManager.default
        let kerningURL = url.appendingPathComponent("kerning.plist")
        if fm.fileExists(atPath: kerningURL.path),
           let kerning = try OpenStepParser.parse(Data(contentsOf: kerningURL)) as? [String: Any] {
            for (key, value) in kerning where root[key] == nil { root[key] = value }
        }
        let noteURL = url.appendingPathComponent("note.md")
        if root["note"] == nil, let note = try? String(contentsOf: noteURL, encoding: .utf8), !note.isEmpty {
            root["note"] = note
        }
        let dir = url.appendingPathComponent("features")
        guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        var code: [String: String] = [:]
        for file in files where file.pathExtension == "fea" {
            code[file.deletingPathExtension().lastPathComponent] = try? String(contentsOf: file, encoding: .utf8)
        }
        var used = Set<String>()
        for (key, mark, nameKey) in [("featurePrefixes", "_", "name"), ("classes", "@", "name"), ("features", "", "tag")] {
            var entries = (root[key] as? [Any] ?? []).compactMap { $0 as? [String: Any] }
            func file(for name: String) -> String? {
                var base = mark + name, n = 1
                while used.contains(base) { n += 1; base = mark + name + ".\(n)" }
                return code[base] != nil ? base : nil
            }
            for i in entries.indices where entries[i]["code"] == nil {
                let name = GlyphsFile.string(entries[i][nameKey]) ?? GlyphsFile.string(entries[i]["name"]) ?? ""
                if let base = file(for: name) { entries[i]["code"] = code[base]; used.insert(base) }
            }
            let listed = Set(entries.compactMap { GlyphsFile.string($0[nameKey]) ?? GlyphsFile.string($0["name"]) })
            for base in code.keys.sorted() where !used.contains(base) {
                let isKind = mark.isEmpty ? !(base.hasPrefix("_") || base.hasPrefix("@")) : base.hasPrefix(mark)
                guard isKind else { continue }
                var name = String(base.dropFirst(mark.count))
                if let dot = name.range(of: #"\.\d+$"#, options: .regularExpression) { name.removeSubrange(dot) }
                if listed.contains(name) && !base.contains(".") { continue }
                entries.append([nameKey: name, "code": code[base]!])
                used.insert(base)
            }
            if !entries.isEmpty { root[key] = entries }
        }
    }

    public static func write(_ font: FontDocument, to url: URL, imageSource: URL? = nil) throws {
        let prepared = try font.preparedForGlyphs3()
        let fm = FileManager.default
        var root = GlyphsFile.serializedRoot(prepared)
        let glyphs = root.removeValue(forKey: "glyphs") as? [[String: Any]] ?? []
        var ui: [String: Any] = [:]
        for key in uiStateKeys { if let v = root.removeValue(forKey: key) { ui["displayStrings"] = v } }

        // Written to a temporary folder first, then swapped in.
        let temp = url.deletingLastPathComponent()
            .appendingPathComponent(".\(url.lastPathComponent)-\(UUID().uuidString)")
        try fm.createDirectory(at: temp.appendingPathComponent("glyphs"), withIntermediateDirectories: true)
        do {
            let source = imageSource ?? url
            if source.pathExtension.lowercased() == "glyphspackage", fm.fileExists(atPath: source.path) {
                let previous = source.appendingPathComponent("UIState.plist")
                if fm.fileExists(atPath: previous.path) {
                    guard let state = try OpenStepParser.parse(Data(contentsOf: previous)) as? [String: Any] else {
                        throw GlyphsFileError.invalidPlist
                    }
                    for (key, value) in state where !uiStateKeys.contains(key) { ui[key] = value }
                }
                let owned = ["fontinfo.plist", "UIState.plist", "order.plist", "glyphs"]
                for file in try fm.contentsOfDirectory(at: source, includingPropertiesForKeys: nil)
                    where !owned.contains(file.lastPathComponent) {
                    try fm.copyItem(at: file, to: temp.appendingPathComponent(file.lastPathComponent))
                }
                let dir = source.appendingPathComponent("glyphs")
                if fm.fileExists(atPath: dir.path) {
                    for file in try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
                        where file.pathExtension != "glyph" {
                        try fm.copyItem(at: file, to: temp.appendingPathComponent("glyphs").appendingPathComponent(file.lastPathComponent))
                    }
                }
            }
            func put(_ value: Any, _ path: String) throws {
                try (OpenStepWriter.string(from: value) + "\n")
                    .write(to: temp.appendingPathComponent(path), atomically: false, encoding: .utf8)
            }
            try put(root, "fontinfo.plist")
            try put(glyphs.map { GlyphsFile.string($0["glyphname"]) ?? "" }, "order.plist")
            try put(ui, "UIState.plist")
            var used: Set<String> = []
            for glyph in glyphs {
                let name = fileName(for: GlyphsFile.string(glyph["glyphname"]) ?? "glyph", used: &used)
                try put(glyph, "glyphs/\(name).glyph")
            }
            if fm.fileExists(atPath: url.path) {
                _ = try fm.replaceItemAt(url, withItemAt: temp)
            } else {
                try fm.moveItem(at: temp, to: url)
            }
        } catch {
            try? fm.removeItem(at: temp)
            throw error
        }
    }

    /// A file name safe on case-insensitive volumes: capitals get a trailing
    /// "_", a leading period becomes "_", unsafe characters are replaced, and
    /// clashes get a number.
    public static func fileName(for glyph: String, used: inout Set<String>) -> String {
        var name = ""
        for (i, c) in glyph.enumerated() {
            if i == 0 && c == "." { name += "_"; continue }
            if "\"*+/:<>?[\\]|".contains(c) || c.asciiValue.map({ $0 < 32 || $0 == 127 }) == true {
                name += "_"
            } else {
                name.append(c)
                if c.isUppercase { name += "_" }
            }
        }
        if name.isEmpty { name = "_" }
        name = String(name.prefix(200))
        var candidate = name
        var n = 1
        while used.contains(candidate.lowercased()) {
            candidate = "\(name)\(String(format: "%015d", n))"
            n += 1
        }
        used.insert(candidate.lowercased())
        return candidate
    }
}
