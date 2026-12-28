import Foundation

extension FontmakeExporter {
    /// glyphsLib does not transfer styleNames to the instance descriptors.
    /// Let it build the original UFOs and DesignSpace, then add the translations
    /// to those descriptors before fontmake builds static fonts or fvar.
    func localizedDesignspace(font: FontDocument, source: URL, work: URL) throws -> URL? {
        struct Style: Encodable {
            let name: String
            let location: [String: Double]
            let names: [String: String]
        }
        let styles = font.instances.compactMap { instance -> Style? in
            guard instance.active, instance.extra["type"]?.text != "variable" else { return nil }
            let names = ExportParameters.styleNames(in: instance.extra)
            guard !names.isEmpty else { return nil }
            var location: [String: Double] = [:]
            for (axis, value) in zip(font.axes, instance.axesValues) { location[axis.name] = value }
            return Style(name: instance.name, location: location,
                         names: Dictionary(uniqueKeysWithValues: names.map { (String($0.key), $0.value) }))
        }
        guard !styles.isEmpty else { return nil }
        let masters = work.appendingPathComponent("masters")
        let json = work.appendingPathComponent("style-names.json")
        try JSONEncoder().encode(styles).write(to: json)
        let build = try runFontmake(["-m", "fontmake", "-g", source.path, "-o", "ufo",
                                         "--master-dir", masters.path,
                                         "--instance-dir", work.appendingPathComponent("instances").path], in: work)
        guard build.status == 0 else { throw FontExportError.fontmakeFailed(String(build.log.suffix(2000))) }
        let files = try FileManager.default.contentsOfDirectory(at: masters, includingPropertiesForKeys: nil)
        let sources = files.filter { $0.pathExtension == "designspace" }
        guard sources.count == 1, let designspace = sources.first else { throw FontExportError.noOutput }
        let edit = try Self.run(python, ["-c", Self.addStyleNames, designspace.path, json.path], in: work)
        guard edit.status == 0 else { throw FontExportError.fontmakeFailed(String(edit.log.suffix(2000))) }
        return designspace
    }

    private static let addStyleNames = #"""
    import json, sys
    from fontTools.designspaceLib import DesignSpaceDocument
    from fontTools.ttLib.tables._n_a_m_e import _WINDOWS_LANGUAGES

    path, styles_path = sys.argv[1:]
    doc = DesignSpaceDocument.fromfile(path)
    with open(styles_path, encoding="utf-8") as stream:
        styles = json.load(stream)
    for style in styles:
        candidates = [i for i in doc.instances if i.styleName == style["name"]]
        if len(candidates) > 1:
            candidates = [i for i in candidates if all(
                axis not in i.designLocation or abs(i.designLocation[axis] - v) < 0.0001
                for axis, v in style["location"].items())]
        if len(candidates) != 1:
            raise ValueError("Cannot identify instance for translated style: " + style["name"])
        inst = candidates[0]
        info = inst.lib.setdefault("public.fontInfo", {})
        records = info.setdefault("openTypeNameRecords", [])
        for lang, text in style["names"].items():
            language = int(lang)
            tag = _WINDOWS_LANGUAGES.get(language)
            if tag:
                inst.localisedStyleName[tag] = text
            ids = [17]
            if (inst.styleMapStyleName or "regular").casefold() == inst.styleName.casefold():
                ids.append(2)
            for name_id in ids:
                record = dict(nameID=name_id, platformID=3, encodingID=10 if any(ord(c) > 65535 for c in text) else 1,
                              languageID=language)
                if not any(all(r.get(k) == v for k, v in record.items()) for r in records):
                    records.append(dict(record, string=text))
    doc.write(path)
    """#
}
