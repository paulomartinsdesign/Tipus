import Foundation

/// DesignSpace documents (format 4.1): axes, one UFO per master, instances.
public enum DesignspaceFile {

    /// DesignSpace lib key: alternate glyph → its bracket box.
    static let bracketBoxesKey = "org.tipus.editor.bracketBoxes"

    // Use the same Windows language IDs as OpenType export. CLDR folds "fr-FR"
    // to "fr" but keeps distinct regions such as pt-PT and pt-BR apart.
    private static let languages: [String: String] = ExportParameters.languageIDs.compactMapValues { id in
        Locale.identifier(fromWindowsLocaleCode: Int(id)).map { Locale.Language(identifier: $0).minimalIdentifier }
    }

    private static func styleLanguage(_ element: XMLElement) -> (glyphs: String, xml: String)? {
        guard element.name == "stylename", let tag = element.attribute(forName: "xml:lang")?.stringValue else { return nil }
        let normalized = Locale.Language(identifier: tag).minimalIdentifier
        guard let key = languages.first(where: { $0.value == normalized })?.key else { return nil }
        return (key, tag)
    }

    /// UFO file name of a master: "Family-Master.ufo" without spaces.
    public static func ufoName(_ font: FontDocument, _ master: FontMaster) -> String {
        let clean = { (s: String) in s.filter { !$0.isWhitespace && $0 != "/" && $0 != ":" } }
        return "\(clean(font.familyName))-\(clean(master.name)).ufo"
    }

    /// Writes `url` (a .designspace file) and the masters' UFOs next to it.
    /// Axes with "Axis Mappings"/"Axis Location" get a user range and `<map>`
    /// points; the others use design coordinates for both.
    public static func write(_ font: FontDocument, to url: URL) throws {
        try font.checkWritable()
        let folder = url.deletingLastPathComponent()
        // Only reuse direct neighbours already owned by this DesignSpace.
        // Save As (and unrelated files in the same folder) get fresh names.
        var owned = Set<String>()
        if FileManager.default.fileExists(atPath: url.path), let old = try? XMLDocument(contentsOf: url, options: [.nodeLoadExternalEntitiesNever]),
           let sources = old.rootElement()?.elements(forName: "sources").first {
            for item in sources.elements(forName: "source") {
                if let name = item.attribute(forName: "filename")?.stringValue, StagedOutput.isLeaf(name) {
                    owned.insert(name)
                }
            }
        }
        var used = Set<String>()
        let names = font.masters.map { master -> String in
            let stored = UFOStash.get(master.extra, UFOStash.fileName) as? String
            let base = stored.flatMap { StagedOutput.isLeaf($0) && $0.lowercased().hasSuffix(".ufo") ? $0 : nil }
                ?? ufoName(font, master)
            var file = base, suffix = 1
            while used.contains(file.lowercased()) ||
                    (!owned.contains(file) && FileManager.default.fileExists(atPath: folder.appendingPathComponent(file).path)) {
                suffix += 1
                file = String(base.dropLast(4)) + "-\(suffix).ufo"
            }
            used.insert(file.lowercased())
            return file
        }
        try StagedOutput.run(in: folder, names: names + [url.lastPathComponent]) { stage in
            try build(font, to: stage.appendingPathComponent(url.lastPathComponent), names: names, destination: folder)
        }
    }

    private static func build(_ font: FontDocument, to url: URL, names: [String], destination: URL) throws {
        let folder = url.deletingLastPathComponent()
        let x = UFOFormat.xml
        let n = UFOFormat.number
        let axes = font.axes.isEmpty ? [Axis(name: "Weight", tag: "wght")] : font.axes
        let bounds = font.axes.isEmpty ? [(min: 0.0, default: 0.0, max: 0.0)] : font.axisBounds
        // Axes that do nothing are left out, as glyphsLib does; with none left,
        // a Weight axis fixed at 400 keeps the DesignSpace valid.
        let included = font.axes.isEmpty ? [0] : axes.indices.filter(font.designspaceIncludesAxis)
        let placeholderWeight = included.isEmpty
        func location(_ values: [Double]) -> String {
            if placeholderWeight {
                return "      <location>\n        <dimension name=\"Weight\" xvalue=\"400\"/>\n      </location>\n"
            }
            return "      <location>\n" + included.map { i in
                "        <dimension name=\"\(x(axes[i].name))\" xvalue=\"\(n(values.indices.contains(i) ? values[i] : bounds[i].default))\"/>\n"
            }.joined() + "      </location>\n"
        }
        let kept = UFOStash.get(font.extra, UFOStash.designspaceXML) as? [String: Any] ?? [:]
        let keptAxes = kept["axes"] as? [String: [String]] ?? [:]
        var out = "<?xml version='1.0' encoding='UTF-8'?>\n<designspace format=\"\(x(kept["format"] as? String ?? "4.1"))\">\n  <axes>\n"
        if placeholderWeight {
            out += "    <axis tag=\"wght\" name=\"Weight\" minimum=\"400\" maximum=\"400\" default=\"400\"/>\n"
        }
        for (i, (axis, b)) in zip(axes, bounds).enumerated() where included.contains(i) {
            let map = font.axes.isEmpty ? nil : font.axisMap(i)
            let (lo, def, hi) = map.map { ($0.minimum, $0.defaultValue, $0.maximum) } ?? (b.min, b.default, b.max)
            out += "    <axis tag=\"\(x(axis.tag))\" name=\"\(x(axis.name))\" minimum=\"\(n(lo))\" maximum=\"\(n(hi))\" default=\"\(n(def))\""
            out += axis.hidden ? " hidden=\"1\"" : ""
            let extraChildren = keptAxes[axis.tag] ?? []
            guard map != nil || !extraChildren.isEmpty else { out += "/>\n"; continue }
            out += ">\n"
            for p in map?.points ?? [] { out += "      <map input=\"\(n(p.user))\" output=\"\(n(p.design))\"/>\n" }
            for child in extraChildren { out += "      " + child + "\n" }
            out += "    </axis>\n"
        }
        out += "  </axes>\n"
        // Bracket layers: alternate glyphs and the rules that switch to them.
        var alternates: [BracketAlternate] = []
        var rules: [(box: VariationBox, subs: Substitutions)] = []
        if !font.axes.isEmpty {
            let brackets = font.withSmartComponentsDecomposed().bracketAlternates()
            alternates = brackets.alternates
            rules = brackets.rules
        }
        let featureTag = FontDocument.parameter(font.extra, "Feature for Feature Variations")?.text
        if !rules.isEmpty {
            out += featureTag == "rclt" ? "  <rules processing=\"last\">\n" : "  <rules>\n"
            for rule in rules {
                out += "    <rule name=\"\(x(FontDocument.bracketRuleName(rule.box)))\">\n      <conditionset>\n"
                for r in rule.box.ranges {
                    out += "        <condition name=\"\(x(r.axis))\" minimum=\"\(n(r.min))\" maximum=\"\(n(r.max))\"/>\n"
                }
                out += "      </conditionset>\n"
                for (a, b) in rule.subs { out += "      <sub name=\"\(x(a))\" with=\"\(x(b))\"/>\n" }
                out += "    </rule>\n"
            }
            out += "  </rules>\n"
        }
        out += "  <sources>\n"
        for (master, file) in zip(font.masters, names) {
            let braces = try UFOFormat.stage(font, masterID: master.id, to: folder.appendingPathComponent(file),
                                             replacing: destination.appendingPathComponent(file), alternates: alternates)
            out += "    <source filename=\"\(x(file))\" name=\"\(x(master.name))\" familyname=\"\(x(font.familyName))\" stylename=\"\(x(master.name))\">\n"
            out += location(master.axesValues)
            out += "    </source>\n"
            // Brace layers are sparse sources: a layer of the master's UFO.
            for brace in braces {
                out += "    <source filename=\"\(x(file))\" name=\"\(x(master.name)) \(x(brace.name))\" layer=\"\(x(brace.name))\">\n"
                out += location(brace.location)
                out += "    </source>\n"
            }
        }
        out += "  </sources>\n"
        for element in kept["top"] as? [String] ?? [] { out += "  " + element + "\n" }
        if !font.instances.isEmpty {
            out += "  <instances>\n"
            for instance in font.instances where instance.active {
                let stash = UFOStash.get(instance.extra, UFOStash.designspaceInstance) as? [String: Any] ?? [:]
                let attributes = (stash["attributes"] as? [String: String] ?? [:]).sorted { $0.key < $1.key }
                    .map { " \($0.key)=\"\(x($0.value))\"" }.joined()
                out += "    <instance name=\"\(x(font.familyName)) \(x(instance.name))\" familyname=\"\(x(font.familyName))\" stylename=\"\(x(instance.name))\"\(attributes)>\n"
                out += location(instance.axesValues)
                let originalTags = stash["styleLanguages"] as? [String: String] ?? [:]
                var translations = instance.styleTranslations
                if !translations.contains(where: { $0.language == "ENG" }),
                   let english = ExportParameters.styleNames(in: instance.extra)[0x0409] {
                    translations.append(("ENG", english))
                }
                for (language, value) in translations {
                    guard let tag = originalTags[language] ?? languages[language] else { continue }
                    out += "      <stylename xml:lang=\"\(x(tag))\">\(x(value))</stylename>\n"
                }
                for child in stash["children"] as? [String] ?? [] {
                    // Older projects stored every localized name as raw XML.
                    if originalTags.isEmpty, !translations.isEmpty, let element = try? XMLElement(xmlString: child),
                       let tag = styleLanguage(element), translations.contains(where: { $0.language == tag.glyphs }) { continue }
                    out += "      " + child + "\n"
                }
                out += "    </instance>\n"
            }
            out += "  </instances>\n"
        }
        var lib = ""
        if let stashed = UFOStash.get(font.extra, UFOStash.designspaceLib) as? [String: Any],
           let dict = UFOStash.xmlDict(stashed) {
            // The stashed keys, inside the dict written below.
            lib += dict.dropFirst("<dict>".count).dropLast("</dict>".count).trimmingCharacters(in: .newlines) + "\n"
        }
        if !rules.isEmpty, let featureTag, featureTag != "rclt", featureTag != "rvrn" {
            lib += "      <key>com.github.fonttools.varLib.featureVarsFeatureTag</key>\n      <string>\(x(featureTag))</string>\n"
        }
        // Each alternate's own box: overlaid rules alone can't give it back.
        if !alternates.isEmpty {
            lib += "      <key>\(bracketBoxesKey)</key>\n      <dict>\n"
            for alt in alternates {
                lib += "        <key>\(x(alt.name))</key>\n        <array>\n"
                for r in alt.box.ranges {
                    lib += "          <array><string>\(x(r.axis))</string><real>\(n(r.min))</real><real>\(n(r.max))</real></array>\n"
                }
                lib += "        </array>\n"
            }
            lib += "      </dict>\n"
        }
        if !lib.isEmpty { out += "  <lib>\n    <dict>\n" + lib + "    </dict>\n  </lib>\n" }
        out += "</designspace>\n"
        try out.write(to: url, atomically: true, encoding: .utf8)
    }

    /// Reads a .designspace and its UFO sources into one document: masters
    /// from the sources (sparse layer sources are skipped), glyphs merged by name.
    public static func read(url: URL) throws -> FontDocument {
        guard let doc = try? XMLDocument(contentsOf: url, options: [.nodeLoadExternalEntitiesNever]), let root = doc.rootElement(), root.name == "designspace" else {
            throw UFOError.unreadable(url.lastPathComponent)
        }
        func attr(_ e: XMLElement, _ name: String) -> String? { e.attribute(forName: name)?.stringValue }
        func children(_ e: XMLElement?, _ group: String, _ item: String) -> [XMLElement] {
            e?.elements(forName: group).first?.elements(forName: item) ?? []
        }
        let axisElements = children(root, "axes", "axis")
        let axes = axisElements.map { Axis(name: attr($0, "name") ?? "", tag: attr($0, "tag") ?? "", hidden: attr($0, "hidden") == "1") }
        // User → design points of each axis; the default is a user value.
        let maps = axisElements.map { axis in
            axis.elements(forName: "map").compactMap { m -> (Double, Double)? in
                guard let i = attr(m, "input").flatMap(Double.init), let o = attr(m, "output").flatMap(Double.init) else { return nil }
                return (i, o)
            }
        }
        let defaults = zip(axisElements, maps).map { axis, map in
            FontDocument.piecewise(attr(axis, "default").flatMap(Double.init) ?? 0, map)
        }
        func location(_ e: XMLElement) -> [Double] {
            var values = defaults
            for d in e.elements(forName: "location").first?.elements(forName: "dimension") ?? [] {
                if let i = axes.firstIndex(where: { $0.name == attr(d, "name") }), let v = attr(d, "xvalue").flatMap(Double.init) {
                    values[i] = v
                }
            }
            return values
        }

        var font: FontDocument?
        var masterOfFile: [String: String] = [:]
        let sources = children(root, "sources", "source")
        for (index, source) in sources.enumerated() where attr(source, "layer") == nil {
            guard let file = attr(source, "filename") else { continue }
            let id = "m\(String(format: "%02d", index + 1))-\(UUID().uuidString.prefix(8))"
            var ufo = try UFOFormat.read(url: url.deletingLastPathComponent().appendingPathComponent(file), masterID: id,
                                         includeLayers: false)
            masterOfFile[file] = id
            var master = ufo.masters[0]
            master.axesValues = location(source)
            UFOStash.set(&master.extra, UFOStash.fileName, file)
            if let style = attr(source, "stylename") { master.name = style }
            guard var merged = font else {
                ufo.masters = [master]
                ufo.axes = axes
                font = ufo
                continue
            }
            merged.masters.append(master)
            for glyph in ufo.glyphs {
                if let i = merged.glyphIndex(named: glyph.name) {
                    merged.glyphs[i].layers += glyph.layers
                } else {
                    merged.glyphs.append(glyph)
                }
            }
            if let pairs = ufo.extra["kerningVertical"]?.dict?[id] {
                var tables = merged.extra["kerningVertical"]?.dict ?? [:]
                tables[id] = pairs
                merged.extra["kerningVertical"] = .dict(tables)
            }
            if let pairs = ufo.kerning[id] { merged.kerning[id] = pairs }
            font = merged
        }
        guard var result = font else { throw UFOError.unreadable("nenhum master em \(url.lastPathComponent)") }
        // Sparse layer sources become brace layers of the master whose UFO holds them.
        for source in sources {
            guard let layerName = attr(source, "layer"), let file = attr(source, "filename"),
                  let masterID = masterOfFile[file] else { continue }
            let location = location(source)
            let layers = try UFOFormat.readLayer(url: url.deletingLastPathComponent().appendingPathComponent(file),
                                                 name: layerName, layerID: UUID().uuidString)
            for (name, var layer) in layers {
                guard let g = result.glyphIndex(named: name) else { continue }
                layer.associatedMasterId = masterID
                layer.name = layerName
                layer.setBraceCoordinates(location)
                result.glyphs[g].layers.append(layer)
            }
        }
        // UFO layers no source names stay as plain layers of their master.
        for (file, masterID) in masterOfFile {
            let ufoURL = url.deletingLastPathComponent().appendingPathComponent(file)
            let used = Set(sources.filter { attr($0, "filename") == file }.compactMap { attr($0, "layer") })
            try UFOFormat.addPlainLayers(UFOFormat.layerNames(url: ufoURL).filter { !used.contains($0) }, from: ufoURL,
                                         masterID: masterID, to: &result)
        }
        // Alternate glyphs of rules ("a.BRACKET.varAlt01") go back to bracket layers.
        var savedBoxes: [String: VariationBox] = [:]
        let dsLib = root.elements(forName: "lib").first?.elements(forName: "dict").first
            .flatMap { ("<plist version=\"1.0\">" + $0.xmlString + "</plist>").data(using: .utf8) }
            .flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }
        if let lib = dsLib, let boxes = (lib[bracketBoxesKey] ?? lib[UFOStash.legacy(bracketBoxesKey)]) as? [String: [[Any]]] {
            for (alt, ranges) in boxes {
                var box = VariationBox()
                for r in ranges where r.count == 3 {
                    if let axis = r[0] as? String, let lo = (r[1] as? NSNumber)?.doubleValue, let hi = (r[2] as? NSNumber)?.doubleValue {
                        box.set(axis, (lo, hi))
                    }
                }
                savedBoxes[alt] = box
            }
        }
        result.restoreBracketLayers(boxes: savedBoxes, rules: children(root, "rules", "rule").map { rule in
            var box = VariationBox()
            for c in rule.elements(forName: "conditionset").first?.elements(forName: "condition") ?? [] {
                guard let name = attr(c, "name") else { continue }
                box.set(name, (attr(c, "minimum").flatMap(Double.init) ?? -.infinity, attr(c, "maximum").flatMap(Double.init) ?? .infinity))
            }
            let subs = rule.elements(forName: "sub").compactMap { e -> (String, String)? in
                guard let a = attr(e, "name"), let b = attr(e, "with") else { return nil }
                return (a, b)
            }
            return (box, subs)
        })
        // Every glyph gets a layer per master.
        for g in result.glyphs.indices {
            for master in result.masters { result.glyphs[g].ensureLayer(for: master.id, width: 0) }
        }
        result.instances = children(root, "instances", "instance").map { e in
            var instance = Instance(name: attr(e, "stylename") ?? attr(e, "name") ?? "Regular", axesValues: location(e))
            let modeled: Set<String> = ["name", "familyname", "stylename"]
            let attributes = (e.attributes ?? []).reduce(into: [String: String]()) { out, a in
                if let name = a.name, !modeled.contains(name), let value = a.stringValue { out[name] = value }
            }
            var originalTags: [String: String] = [:]
            var translations: [(language: String, value: String)] = []
            var others: [String] = []
            for child in (e.children ?? []).compactMap({ $0 as? XMLElement }) where child.name != "location" {
                if let tag = styleLanguage(child), let text = child.stringValue, !text.isEmpty,
                   originalTags[tag.glyphs] == nil {
                    translations.append((tag.glyphs, text))
                    originalTags[tag.glyphs] = tag.xml
                } else {
                    others.append(child.xmlString)
                }
            }
            if !translations.isEmpty { instance.styleTranslations = translations }
            if !attributes.isEmpty || !others.isEmpty || !originalTags.isEmpty {
                UFOStash.set(&instance.extra, UFOStash.designspaceInstance,
                             ["attributes": attributes, "children": others, "styleLanguages": originalTags])
            }
            return instance
        }
        // What the model does not read comes back on saving.
        var kept: [String: Any] = [:]
        if let format = attr(root, "format") { kept["format"] = format }
        let modeledTop: Set<String> = ["axes", "rules", "sources", "instances", "lib"]
        let top = (root.children ?? []).compactMap { $0 as? XMLElement }.filter { !modeledTop.contains($0.name ?? "") }.map(\.xmlString)
        if !top.isEmpty { kept["top"] = top }
        var axisChildren: [String: [String]] = [:]
        for axis in axisElements {
            let extra = (axis.children ?? []).compactMap { $0 as? XMLElement }.filter { $0.name != "map" }.map(\.xmlString)
            if !extra.isEmpty, let tag = attr(axis, "tag") { axisChildren[tag] = extra }
        }
        if !axisChildren.isEmpty { kept["axes"] = axisChildren }
        if kept.count > 1 || (kept["format"] as? String).map({ !$0.hasPrefix("4") }) == true {
            UFOStash.set(&result.extra, UFOStash.designspaceXML, kept)
        }
        if var lib = dsLib {
            lib.removeValue(forKey: bracketBoxesKey)
            lib.removeValue(forKey: UFOStash.legacy(bracketBoxesKey))
            lib.removeValue(forKey: "com.github.fonttools.varLib.featureVarsFeatureTag")
            if !lib.isEmpty { UFOStash.set(&result.extra, UFOStash.designspaceLib, lib) }
        }
        // Mapped axes come back as "Axis Location" on every master.
        if maps.contains(where: { !$0.isEmpty }) {
            for m in result.masters.indices {
                let locations: [PlistValue] = axes.indices.map { i in
                    let design = result.masters[m].axesValues.indices.contains(i) ? result.masters[m].axesValues[i] : 0
                    let user = maps[i].isEmpty ? design : FontDocument.piecewise(design, maps[i].map { ($0.1, $0.0) })
                    return .dict(["Axis": .string(axes[i].name), "Location": .number(GlyphsFile.number(user))])
                }
                var params = result.masters[m].extra["customParameters"]?.array ?? []
                params.removeAll { $0.dict?["name"]?.text == "Axis Location" }
                params.append(.dict(["name": .string("Axis Location"), "value": .array(locations)]))
                result.masters[m].extra["customParameters"] = .array(params)
            }
        }
        return result
    }
}
