import Foundation

public enum UFOError: Error, LocalizedError {
    case unreadable(String)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let what): return "UFO inválido: \(what)"
        }
    }
}

/// Unified Font Object (UFO 3) sources: one master per UFO.
public enum UFOFormat {

    // MARK: - Writing

    /// Writes one master as a UFO 3 folder, its brace layers as extra UFO
    /// layers named "{coordinates}" (or their own name when it has braces), and
    /// other named layers (backups, layers read from a UFO) under their names.
    /// Smart components are decomposed; bracket layers are left out. Returns
    /// the brace layers' names and locations.
    @discardableResult
    /// `alternates`: bracket layers as glyphs of their own (DesignSpace only).
    public static func write(_ font: FontDocument, masterID: String, to url: URL, alternates: [BracketAlternate] = []) throws
        -> [(name: String, location: [Double])] {
        try StagedOutput.run(in: url.deletingLastPathComponent(), names: [url.lastPathComponent]) { folder in
            try stage(font, masterID: masterID, to: folder.appendingPathComponent(url.lastPathComponent),
                      replacing: url, alternates: alternates)
        }
    }

    static func stage(_ font: FontDocument, masterID: String, to url: URL, replacing old: URL,
                      alternates: [BracketAlternate]) throws -> [(name: String, location: [Double])] {
        try font.checkWritable()
        guard let master = font.masters.first(where: { $0.id == masterID }) else { throw UFOError.unreadable("master") }
        let original = font
        let font = font.withSmartComponentsDecomposed()
        /// The layer as it was before smart components were decomposed.
        func before(_ glyph: Glyph, _ layer: Layer) -> Layer? {
            original.glyph(named: glyph.name)?.layers.first { $0.layerId == layer.layerId }
        }
        let fm = FileManager.default
        if fm.fileExists(atPath: old.path) {
            guard !StagedOutput.linked(old), old.pathExtension.lowercased() == "ufo",
                  let meta = try readPlist(old, "metainfo.plist") as? [String: Any],
                  meta["formatVersion"] != nil else {
                throw OutputError("A pasta \(old.lastPathComponent) não é um UFO válido. Escolha outro destino.")
            }
            try fm.createDirectory(at: url, withIntermediateDirectories: false)
            let owned = ["metainfo.plist","fontinfo.plist","groups.plist","kerning.plist","features.fea",
                         "lib.plist","layercontents.plist","glyphs"]
            let layers = try readPlist(old, "layercontents.plist") as? [[String]] ?? []
            let managed = Set(owned + layers.compactMap { $0.last }.filter { $0.hasPrefix("glyphs.") })
            for item in try fm.contentsOfDirectory(at: old, includingPropertiesForKeys: nil)
                where !managed.contains(item.lastPathComponent) {
                try fm.copyItem(at: item, to: url.appendingPathComponent(item.lastPathComponent))
            }
        }
        let glyphsDir = url.appendingPathComponent("glyphs")
        try fm.createDirectory(at: glyphsDir, withIntermediateDirectories: true)

        try plist(["creator": ProductIdentity.identifier, "formatVersion": 3], url, "metainfo.plist")
        // Keys read from a UFO come back, under the values the model holds.
        // Values derived for export (names, classes) only fill in what the UFO lacked.
        var info = UFOStash.get(master.extra, UFOStash.fontInfo) as? [String: Any] ?? [:]
        let derived: Set<String> = ["postscriptFontName", "styleMapFamilyName", "styleMapStyleName",
                                    "openTypeOS2WeightClass", "openTypeOS2WidthClass"]
        for (key, value) in fontInfo(font, master) where !(derived.contains(key) && info[key] != nil) {
            info[key] = value
        }
        let vertical = font.usesVerticalMetrics ? VerticalMetrics(font: font, master: master) : nil
        writeVerticalInfo(&info, font: font, master: master, vertical: vertical)
        let guides = ufoGuidelines(master.extra["guides"]?.array ?? [])
        if !guides.isEmpty { info["guidelines"] = guides }
        try plist(info, url, "fontinfo.plist")

        // Kerning groups: a glyph's right group kerns it as the first glyph (kern1).
        var groups: [String: [String]] = [:]
        for glyph in font.glyphs {
            if let g = glyph.rightKerningGroup { groups["public.kern1." + g, default: []].append(glyph.name) }
            if let g = glyph.leftKerningGroup { groups["public.kern2." + g, default: []].append(glyph.name) }
        }
        // Alternates kern like their base glyph.
        for alt in alternates where alt.layers[masterID] != nil {
            guard let base = font.glyph(named: alt.base) else { continue }
            if let g = base.rightKerningGroup { groups["public.kern1." + g, default: []].append(alt.name) }
            if let g = base.leftKerningGroup { groups["public.kern2." + g, default: []].append(alt.name) }
        }
        for (name, members) in UFOStash.get(master.extra, UFOStash.groups) as? [String: [String]] ?? [:]
        where groups[name] == nil {
            groups[name] = members
        }
        if !groups.isEmpty { try plist(groups, url, "groups.plist") }
        var kerning: [String: [String: Double]] = [:]
        for (left, pairs) in font.kerning[masterID] ?? [:] {
            for (right, value) in pairs {
                let l = groupName(left), r = groupName(right)
                guard kerning[l, default: [:]].updateValue(value, forKey: r) == nil else {
                    throw OutputError("Par de kerning duplicado no UFO: \(l) / \(r).")
                }
            }
        }
        var expanded = kerning
        for alt in alternates where alt.layers[masterID] != nil {
            for (left, rights) in kerning {
                for (right, value) in rights {
                    let l = left == alt.base ? alt.name : left, r = right == alt.base ? alt.name : right
                    if l != left || r != right { expanded[l, default: [:]][r] = value }
                }
            }
        }
        if !expanded.isEmpty { try plist(expanded, url, "kerning.plist") }

        // Features read from a UFO go back as they were.
        let fromUFO = font.featurePrefixes.count == 1 && font.featurePrefixes[0].name == "features.fea"
            && font.features.isEmpty && font.classes.isEmpty
        let fea = fromUFO ? font.featurePrefixes[0].code : font.featureFile().text
        if !fea.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            try (fea + "\n").write(to: url.appendingPathComponent("features.fea"), atomically: true, encoding: .utf8)
        }
        let stashed = UFOStash.get(master.extra, UFOStash.lib) as? [String: Any]
        var lib = stashed ?? [:]
        // UFO's kerning.plist represents horizontal pairs. Preserve editable
        // vertical pairs separately, one table per source, without master IDs.
        let verticalPairs = font.fileKerningTable(master: masterID, direction: .topToBottom)
        if !verticalPairs.isEmpty { lib[verticalPairsKey] = verticalPairs }
        lib["public.glyphOrder"] = font.glyphs.map(\.name)
        // A UFO read without a skip list (non-exporting glyphs marked in their
        // lib only) is written back without one.
        let skipped = font.glyphs.filter { !$0.export }.map(\.name)
        if stashed == nil || lib["public.skipExportGlyphs"] != nil {
            lib["public.skipExportGlyphs"] = skipped.isEmpty ? nil : skipped
        }
        // Open corners are erased when ufo2ft builds the font, as in glyphsLib's UFOs.
        var filters = lib["com.github.googlei18n.ufo2ft.filters"] as? [[String: Any]] ?? []
        // Corner components go on first, when any layer of this master has one.
        let hasCorners = font.glyphs.contains { g in
            g.layers.contains { ($0.associatedMasterId ?? $0.layerId) == masterID && !FontDocument.cornerNames($0).isEmpty }
        }
        if hasCorners && !filters.contains(where: { $0["name"] as? String == "cornerComponents" }) {
            filters.insert(["namespace": "glyphsLib.filters", "name": "cornerComponents", "pre": true], at: 0)
        }
        if !filters.contains(where: { $0["name"] as? String == "eraseOpenCorners" }) {
            filters.append(["namespace": "glyphsLib.filters", "name": "eraseOpenCorners", "pre": true])
        }
        lib["com.github.googlei18n.ufo2ft.filters"] = filters
        try plist(lib, url, "lib.plist")

        var contents: [String: String] = [:]
        var used: Set<String> = []
        for glyph in font.glyphs {
            guard let layer = glyph.layers.first(where: { $0.layerId == masterID }) else { continue }
            let file = GlyphsPackage.fileName(for: glyph.name, used: &used) + ".glif"
            contents[glyph.name] = file
            var written = layer
            written.anchors = font.propagatedAnchors(of: glyph, layer: layer)
            try glif(glyph, written, vertical: vertical, original: before(glyph, layer)).write(to: glyphsDir.appendingPathComponent(file),
                                                                           atomically: true, encoding: .utf8)
        }
        for alt in alternates {
            guard let layer = alt.layers[masterID], let base = font.glyph(named: alt.base) else { continue }
            var glyph = Glyph(name: alt.name, unicode: nil, export: true, layers: [layer])
            glyph.leftKerningGroup = base.leftKerningGroup
            glyph.rightKerningGroup = base.rightKerningGroup
            let file = GlyphsPackage.fileName(for: alt.name, used: &used) + ".glif"
            contents[alt.name] = file
            var written = layer
            written.anchors = font.propagatedAnchors(of: base, layer: layer)
            try glif(glyph, written, vertical: vertical).write(to: glyphsDir.appendingPathComponent(file), atomically: true, encoding: .utf8)
        }
        try plist(contents, glyphsDir, "contents.plist")

        // Brace layers, one UFO layer per location.
        var braces: [(name: String, location: [Double]?, folder: String, contents: [String: String], used: Set<String>)] = []
        var layerFolders: Set<String> = ["glyphs"]
        for glyph in font.glyphs {
            for layer in glyph.layers where layer.associatedMasterId == masterID {
                let location = font.braceLocation(of: layer)
                let name: String
                if let location {
                    let coords = layer.braceCoordinates(glyphs2Names: font.sourceFormatVersion < 3) ?? location
                    name = layer.name.flatMap { $0.contains("{") ? $0 : nil } ?? "{" + coords.map(number).joined(separator: ", ") + "}"
                } else if font.bracketRules(of: layer) == nil, let own = layer.name, !own.isEmpty, own != "public.default" {
                    name = own
                } else {
                    continue
                }
                var index = braces.firstIndex { $0.name == name }
                if index == nil {
                    var used = layerFolders
                    let folder = "glyphs." + GlyphsPackage.fileName(for: name, used: &used)
                    layerFolders.insert(folder.lowercased())
                    try fm.createDirectory(at: url.appendingPathComponent(folder), withIntermediateDirectories: true)
                    braces.append((name, location, folder, [:], []))
                    index = braces.count - 1
                }
                let file = GlyphsPackage.fileName(for: glyph.name, used: &braces[index!].used) + ".glif"
                braces[index!].contents[glyph.name] = file
                var written = layer
                written.anchors = font.propagatedAnchors(of: glyph, layer: layer)
                try glif(glyph, written, vertical: vertical, original: before(glyph, layer))
                    .write(to: url.appendingPathComponent(braces[index!].folder).appendingPathComponent(file),
                           atomically: true, encoding: .utf8)
            }
        }
        // Backgrounds as glyphsLib names them: "public.background" for the
        // master layer, "<layer name>.background" for named layers.
        for glyph in font.glyphs {
            for layer in glyph.layers where layer.layerId == masterID || layer.associatedMasterId == masterID {
                guard let background = layer.background, !background.isEmpty else { continue }
                let owner = layer.layerId == masterID ? nil : layer.name
                guard layer.layerId == masterID || owner != nil else { continue }
                let name = owner.map { $0 + ".background" } ?? "public.background"
                var index = braces.firstIndex { $0.name == name }
                if index == nil {
                    var used = layerFolders
                    let folder = "glyphs." + GlyphsPackage.fileName(for: name, used: &used)
                    layerFolders.insert(folder.lowercased())
                    try fm.createDirectory(at: url.appendingPathComponent(folder), withIntermediateDirectories: true)
                    braces.append((name, nil, folder, [:], []))
                    index = braces.count - 1
                }
                let file = GlyphsPackage.fileName(for: glyph.name, used: &braces[index!].used) + ".glif"
                braces[index!].contents[glyph.name] = file
                var back = layer.backgroundLayer
                back.width = layer.width
                var plain = glyph
                plain.unicode = nil
                plain.extra["unicodes"] = nil
                let hasMetrics = back.extra["vertWidth"] != nil || back.extra["vertOrigin"] != nil
                try glif(plain, back, vertical: hasMetrics ? VerticalMetrics(font: font, master: master) : nil)
                    .write(to: url.appendingPathComponent(braces[index!].folder).appendingPathComponent(file),
                           atomically: true, encoding: .utf8)
            }
        }
        for brace in braces { try plist(brace.contents, url.appendingPathComponent(brace.folder), "contents.plist") }
        try plist([["public.default", "glyphs"]] + braces.map { [$0.name, $0.folder] }, url, "layercontents.plist")
        return braces.compactMap { b in b.location.map { (b.name, $0) } }
    }

    /// Names of the UFO's layers other than the default one.
    public static func layerNames(url: URL) -> [String] {
        let layers = (try? readPlist(url, "layercontents.plist")) as? [[String]] ?? []
        return layers.dropFirst().compactMap(\.first)
    }

    /// Adds the UFO layers named in `names` as plain layers of `masterID` (no
    /// brace or bracket meaning), so they are written back. Background layers
    /// (glyphsLib's "public.background" and "<layer>.background") become the
    /// backgrounds of the master layer or of the named layer.
    static func addPlainLayers(_ names: [String], from url: URL, masterID: String, to font: inout FontDocument) throws {
        // Named layers first, so "<name>.background" finds its foreground.
        let backgrounds = names.filter { $0 == "public.background" || $0.hasSuffix(".background") }
        for name in names.filter({ !backgrounds.contains($0) }) + backgrounds {
            for (glyphName, var layer) in try readLayer(url: url, name: name, layerID: UUID().uuidString) {
                guard let g = font.glyphIndex(named: glyphName) else { continue }
                if backgrounds.contains(name) {
                    let owner = name == "public.background" ? nil : String(name.dropLast(".background".count))
                    if let l = font.glyphs[g].layers.firstIndex(where: {
                        owner == nil ? $0.layerId == masterID : $0.name == owner && $0.associatedMasterId == masterID
                    }) {
                        layer.layerId = font.glyphs[g].layers[l].layerId
                        font.glyphs[g].layers[l].setBackground(from: layer)
                        continue
                    }
                }
                layer.associatedMasterId = masterID
                layer.name = name
                font.glyphs[g].layers.append(layer)
            }
        }
    }

    /// Glyph layers of a named (non-default) UFO layer, by glyph name.
    public static func readLayer(url: URL, name: String, layerID: String) throws -> [String: Layer] {
        let layers = try readPlist(url, "layercontents.plist") as? [[String]] ?? []
        guard let folder = layers.first(where: { $0.first == name })?.last,
              StagedOutput.isLeaf(folder), !StagedOutput.linked(url.appendingPathComponent(folder)),
              let contents = try readPlist(url.appendingPathComponent(folder), "contents.plist") as? [String: String] else {
            throw UFOError.unreadable("layer \(name)")
        }
        let info = try readPlist(url, "fontinfo.plist") as? [String: Any] ?? [:]
        var result: [String: Layer] = [:]
        for (glyph, file) in contents {
            guard StagedOutput.isLeaf(file) else { throw UFOError.unreadable("contents.plist") }
            let read = try readGlif(url.appendingPathComponent(folder).appendingPathComponent(file), layerID: layerID,
                                    originBase: verticalOriginBase(info))
            var layer = read.layers[0]
            UFOStash.set(&layer.extra, UFOStash.layerNote, read.extra["note"]?.text ?? "")
            result[glyph] = layer
        }
        return result
    }

    /// "@MMK_L_x" → "public.kern1.x", "@MMK_R_x" → "public.kern2.x".
    static func groupName(_ key: String) -> String {
        if key.hasPrefix(FontDocument.leftGroupPrefix) { return "public.kern1." + key.dropFirst(FontDocument.leftGroupPrefix.count) }
        if key.hasPrefix(FontDocument.rightGroupPrefix) { return "public.kern2." + key.dropFirst(FontDocument.rightGroupPrefix.count) }
        return key
    }

    static func fontInfo(_ font: FontDocument, _ master: FontMaster) -> [String: Any] {
        let info = ExportInfo(font: font, master: master)
        var d: [String: Any] = [
            "familyName": font.familyName,
            "styleName": master.name,
            "unitsPerEm": font.unitsPerEm,
            "versionMajor": font.versionMajor,
            "versionMinor": font.versionMinor,
            "ascender": master.ascender,
            "descender": master.descender,
            "xHeight": master.xHeight,
            "capHeight": master.capHeight,
            "postscriptFontName": info.postScriptName,
            "styleMapFamilyName": info.styleMapFamilyName,
            "styleMapStyleName": info.styleMapStyleName.lowercased(),
            "openTypeOS2WeightClass": info.weightClass,
            "openTypeOS2WidthClass": info.widthClass,
        ]
        if !["regular", "bold", "italic", "bold italic"].contains(d["styleMapStyleName"] as! String) {
            d["styleMapStyleName"] = "regular"
        }
        return d
    }

    static func plist(_ value: Any, _ folder: URL, _ name: String) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: value, format: .xml, options: 0)
        try data.write(to: folder.appendingPathComponent(name))
    }

    static func xml(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// Shortest text that reads back as the same value ("12", "12.5").
    static func number(_ value: Double) -> String {
        value == value.rounded() && abs(value) < 1e15 ? String(Int(value)) : String(value)
    }

    /// A glyph layer in GLIF 2.
    static func glif(_ glyph: Glyph, _ layer: Layer, vertical: VerticalMetrics?, original: Layer? = nil) -> String {
        let n = number
        var out = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<glyph name=\"\(xml(glyph.name))\" format=\"2\">\n"
        var lib = glyphLib(glyph, layer, original: original)
        for key in ["kernBottom", "kernTop"] {
            if let group = glyph.extra[key]?.text { lib["org.tipus.editor." + key] = group }
        }
        let height = writeVerticalMetrics(layer, defaults: vertical, lib: &lib)
        let heightAttribute = height.map { " height=\"\(n($0))\"" } ?? ""
        out += "  <advance width=\"\(n(layer.width))\"\(heightAttribute)/>\n"
        for u in glyph.unicodes { out += "  <unicode hex=\"\(String(format: "%04X", u))\"/>\n" }
        out += guidelineElements(layer)
        for a in layer.anchors {
            out += "  <anchor x=\"\(n(a.x))\" y=\"\(n(a.y))\" name=\"\(xml(a.name))\"/>\n"
        }
        if let image = backgroundImageElement(layer) { out += "  " + image + "\n" }
        if !layer.paths.isEmpty || !layer.components.isEmpty {
            out += "  <outline>\n"
            for path in layer.paths where !path.nodes.isEmpty {
                out += "    <contour>\n"
                // A closed Glyphs path starts at its last node (as glyphsLib writes it).
                let nodes = path.closed ? [path.nodes.last!] + path.nodes.dropLast() : path.nodes
                for (i, node) in nodes.enumerated() {
                    var attrs = "x=\"\(n(node.x))\" y=\"\(n(node.y))\""
                    switch node.type {
                    case .offcurve: break
                    case .line: attrs += " type=\"\(!path.closed && i == 0 ? "move" : "line")\""
                    case .curve: attrs += " type=\"\(!path.closed && i == 0 ? "move" : "curve")\""
                    case .qcurve: attrs += " type=\"\(!path.closed && i == 0 ? "move" : "qcurve")\""
                    }
                    if node.smooth && node.type.isOnCurve && (path.closed || i > 0) { attrs += " smooth=\"yes\"" }
                    if let name = node.extra?.dict?["name"]?.text { attrs += " name=\"\(xml(name))\"" }
                    out += "      <point \(attrs)/>\n"
                }
                out += "    </contour>\n"
            }
            for c in layer.components {
                let t = c.transform.count == 6 ? c.transform : [1, 0, 0, 1, 0, 0]
                var attrs = "base=\"\(xml(c.ref))\""
                for (key, value, identity) in [("xScale", t[0], 1.0), ("xyScale", t[1], 0), ("yxScale", t[2], 0),
                                               ("yScale", t[3], 1), ("xOffset", t[4], 0), ("yOffset", t[5], 0)]
                where value != identity {
                    attrs += " \(key)=\"\(n(value))\""
                }
                out += "    <component \(attrs)/>\n"
            }
            out += "  </outline>\n"
        }
        // A layer read from a UFO keeps its own note; others get the glyph's.
        let note = UFOStash.get(layer.extra, UFOStash.layerNote) as? String ?? glyph.extra["note"]?.text
        if let note, !note.isEmpty { out += "  <note>\(xml(note))</note>\n" }
        if let xml = UFOStash.xmlDict(lib) {
            out += "  <lib>\n" + xml + "\n  </lib>\n"
        }
        return out + "</glyph>\n"
    }

    // MARK: - Reading

    /// One UFO as a single-master document.
    /// `includeLayers`: also the UFO's other layers, as plain named layers.
    public static func read(url: URL, masterID: String = UUID().uuidString, includeLayers: Bool = true) throws -> FontDocument {
        let info = try readPlist(url, "fontinfo.plist") as? [String: Any] ?? [:]
        let lib = try readPlist(url, "lib.plist") as? [String: Any] ?? [:]
        let groups = try readPlist(url, "groups.plist") as? [String: [String]] ?? [:]
        let kerning = try readPlist(url, "kerning.plist") as? [String: [String: Any]] ?? [:]

        var master = FontMaster(id: masterID, name: info["styleName"] as? String ?? "Regular",
                                ascender: double(info["ascender"]) ?? 800, capHeight: double(info["capHeight"]) ?? 700,
                                descender: double(info["descender"]) ?? -200, xHeight: double(info["xHeight"]) ?? 500)
        master.axesValues = []
        var modeledInfo: Set<String> = ["familyName", "styleName", "unitsPerEm", "versionMajor", "versionMinor", "ascender",
                                         "descender", "xHeight", "capHeight", "guidelines"]
        for (key, name) in verticalParameters {
            guard let value = double(info[key]) else { continue }
            master.customParameters.append(CustomParameter(name: name, value: .number(GlyphsFile.number(value))))
            modeledInfo.insert(key)
        }
        if let guides = info["guidelines"] as? [[String: Any]], !guides.isEmpty { master.extra["guides"] = guidesFromUFO(guides) }
        UFOStash.set(&master.extra, UFOStash.fontInfo, info.filter { !modeledInfo.contains($0.key) })
        UFOStash.set(&master.extra, UFOStash.lib, lib.filter { $0.key != "public.glyphOrder" && $0.key != verticalPairsKey && $0.key != UFOStash.legacy(verticalPairsKey) })
        UFOStash.set(&master.extra, UFOStash.groups, groups.filter { !$0.key.hasPrefix("public.kern1.") && !$0.key.hasPrefix("public.kern2.") })
        UFOStash.set(&master.extra, UFOStash.fileName, url.lastPathComponent)
        var font = FontDocument(familyName: info["familyName"] as? String ?? "Untitled",
                                unitsPerEm: Int(double(info["unitsPerEm"]) ?? 1000),
                                versionMajor: Int(double(info["versionMajor"]) ?? 1),
                                versionMinor: Int(double(info["versionMinor"]) ?? 0),
                                masters: [master])

        // Default layer folder (layercontents.plist, else "glyphs").
        let layers = try readPlist(url, "layercontents.plist") as? [[String]] ?? [["public.default", "glyphs"]]
        let layerName = layers.first?.last ?? "glyphs"
        guard StagedOutput.isLeaf(layerName), !StagedOutput.linked(url.appendingPathComponent(layerName)) else {
            throw UFOError.unreadable("layercontents.plist")
        }
        let folder = url.appendingPathComponent(layerName)
        guard let contents = try readPlist(folder, "contents.plist") as? [String: String] else {
            throw UFOError.unreadable("glyphs/contents.plist")
        }
        let order = lib["public.glyphOrder"] as? [String] ?? []
        let skipped = Set(lib["public.skipExportGlyphs"] as? [String] ?? [])
        let names = order.filter { contents[$0] != nil } + contents.keys.filter { !order.contains($0) }.sorted()
        let leftGroup = groupMembership(groups, prefix: "public.kern1.")
        let rightGroup = groupMembership(groups, prefix: "public.kern2.")
        for name in names {
            guard let leaf = contents[name], StagedOutput.isLeaf(leaf) else { throw UFOError.unreadable("contents.plist") }
            var glyph = try readGlif(folder.appendingPathComponent(leaf), layerID: masterID,
                                     originBase: verticalOriginBase(info))
            glyph.name = name
            glyph.export = glyph.export && !skipped.contains(name)
            glyph.rightKerningGroup = leftGroup[name]
            glyph.leftKerningGroup = rightGroup[name]
            font.glyphs.append(glyph)
        }
        var pairs: [String: [String: Double]] = [:]
        for (left, rights) in kerning {
            for (right, value) in rights {
                if let v = double(value) { pairs[glyphsGroupName(left), default: [:]][glyphsGroupName(right)] = v }
            }
        }
        if let vertical = (lib[verticalPairsKey] ?? lib[UFOStash.legacy(verticalPairsKey)]) as? [String: [String: Any]] {
            let table = vertical.mapValues { $0.compactMapValues { double($0) } }.filter { !$0.value.isEmpty }
            if !table.isEmpty { font.extra["kerningVertical"] = PlistValue([masterID: table]) }
        }
        if !pairs.isEmpty { font.kerning = [masterID: pairs] }
        if includeLayers { try addPlainLayers(layerNames(url: url), from: url, masterID: masterID, to: &font) }
        let fea = url.appendingPathComponent("features.fea")
        if !StagedOutput.linked(fea), let code = try? String(contentsOf: fea, encoding: .utf8),
           !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            font.featurePrefixes = [FeaturePrefix(name: "features.fea", code: code)]
        }
        return font
    }

    /// "public.kern1.x" → "@MMK_L_x", "public.kern2.x" → "@MMK_R_x".
    static func glyphsGroupName(_ key: String) -> String {
        if key.hasPrefix("public.kern1.") { return FontDocument.leftGroupPrefix + key.dropFirst(13) }
        if key.hasPrefix("public.kern2.") { return FontDocument.rightGroupPrefix + key.dropFirst(13) }
        return key
    }

    static func groupMembership(_ groups: [String: [String]], prefix: String) -> [String: String] {
        var result: [String: String] = [:]
        for (name, members) in groups.sorted(by: { $0.key < $1.key }) where name.hasPrefix(prefix) {
            for m in members where result[m] == nil { result[m] = String(name.dropFirst(prefix.count)) }
        }
        return result
    }

    static func readPlist(_ folder: URL, _ name: String) throws -> Any? {
        let file = folder.appendingPathComponent(name)
        guard !StagedOutput.linked(file) else { throw UFOError.unreadable(name) }
        guard let data = try? Data(contentsOf: file) else { return nil }
        do {
            return try PropertyListSerialization.propertyList(from: data, format: nil)
        } catch {
            throw UFOError.unreadable(name)
        }
    }

    static func double(_ any: Any?) -> Double? {
        if let n = any as? NSNumber { return n.doubleValue }
        if let s = any as? String { return Double(s) }
        return nil
    }

    static func readGlif(_ file: URL, layerID: String, originBase: Double) throws -> Glyph {
        guard !StagedOutput.linked(file), let doc = try? XMLDocument(contentsOf: file, options: [.nodeLoadExternalEntitiesNever]), let root = doc.rootElement(), root.name == "glyph" else {
            throw UFOError.unreadable(file.lastPathComponent)
        }
        func attr(_ e: XMLElement, _ name: String) -> String? { e.attribute(forName: name)?.stringValue }
        func num(_ e: XMLElement, _ name: String, _ fallback: Double = 0) -> Double { attr(e, name).flatMap(Double.init) ?? fallback }
        var glyph = Glyph(name: attr(root, "name") ?? file.deletingPathExtension().lastPathComponent)
        var layer = Layer(layerId: layerID, width: 0)
        for e in root.elements(forName: "advance") {
            layer.width = num(e, "width")
            if let height = attr(e, "height").flatMap(Double.init) {
                layer.extra["vertWidth"] = .number(GlyphsFile.number(height))
            }
        }
        glyph.unicodes = root.elements(forName: "unicode").compactMap { attr($0, "hex").flatMap { UInt32($0, radix: 16) } }
        for e in root.elements(forName: "anchor") {
            layer.anchors.append(Anchor(name: attr(e, "name") ?? "", x: num(e, "x"), y: num(e, "y")))
        }
        for outline in root.elements(forName: "outline") {
            for contour in outline.elements(forName: "contour") {
                let points = contour.elements(forName: "point")
                guard !points.isEmpty else { continue }
                let open = attr(points[0], "type") == "move"
                var nodes: [Node] = points.map { p in
                    let type: NodeType
                    switch attr(p, "type") {
                    case "curve": type = .curve
                    case "qcurve": type = .qcurve
                    case "line", "move": type = .line
                    default: type = .offcurve
                    }
                    var node = Node(x: num(p, "x"), y: num(p, "y"), type: type, smooth: attr(p, "smooth") == "yes")
                    if let name = attr(p, "name") { node.extra = .dict(["name": .string(name)]) }
                    return node
                }
                // A closed contour of off-curves only (TrueType) has an implied on-curve.
                if !open && !nodes.contains(where: { $0.type.isOnCurve }) {
                    let a = nodes[nodes.count - 1], b = nodes[0]
                    nodes.append(Node(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2, type: .qcurve, smooth: true))
                }
                if !open { nodes.append(nodes.removeFirst()) }
                layer.paths.append(OutlinePath(closed: !open, nodes: nodes))
            }
            for c in outline.elements(forName: "component") {
                layer.components.append(Component(ref: attr(c, "base") ?? "", transform: [
                    num(c, "xScale", 1), num(c, "xyScale"), num(c, "yxScale"), num(c, "yScale", 1),
                    num(c, "xOffset"), num(c, "yOffset"),
                ]))
            }
        }
        let guidelines = root.elements(forName: "guideline").map { e -> [String: Any] in
            var g: [String: Any] = [:]
            for key in ["x", "y", "angle"] { if let v = attr(e, key).flatMap(Double.init) { g[key] = v } }
            for key in ["name", "color", "identifier"] { if let v = attr(e, key) { g[key] = v } }
            return g
        }
        if !guidelines.isEmpty { layer.extra["guides"] = guidesFromUFO(guidelines) }
        if let image = root.elements(forName: "image").first, let path = attr(image, "fileName") {
            let matrix = [num(image, "xScale", 1), num(image, "xyScale"), num(image, "yxScale"), num(image, "yScale", 1),
                          num(image, "xOffset"), num(image, "yOffset")]
            var d: [String: PlistValue] = ["imagePath": .string(path)]
            if let f = Glyphs3Transform(matrix: matrix) {
                d.merge(f.imageProperties) { _, new in new }
            } else if matrix.allSatisfy(\.isFinite) {
                d["transform"] = .array(matrix.map { .number(String($0)) })
            }
            layer.extra["backgroundImage"] = .dict(d)
        }
        if let libElement = root.elements(forName: "lib").first?.elements(forName: "dict").first,
           let data = ("<plist version=\"1.0\">" + libElement.xmlString + "</plist>").data(using: .utf8),
           var dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            for key in ["kernBottom", "kernTop"] {
                let id = "org.tipus.editor." + key
                let prior = dict.removeValue(forKey: UFOStash.legacy(id))
                if let group = (dict.removeValue(forKey: id) ?? prior) as? String {
                    glyph.extra[key] = .string(group)
                }
            }
            readVerticalMetrics(&layer, base: originBase, lib: &dict)
            applyGlyphLib(dict, to: &glyph, layer: &layer)
        }
        if let note = root.elements(forName: "note").first?.stringValue, !note.isEmpty { glyph.extra["note"] = .string(note) }
        glyph.layers = [layer]
        return glyph
    }
}
