import Foundation

public enum EditableInstanceError: LocalizedError {
    case unavailable, unsupportedFormat, sameSource, incomplete([String])

    public var errorDescription: String? {
        switch self {
        case .unavailable: return "Escolha uma instância disponível na fonte."
        case .unsupportedFormat: return "Escolha um arquivo .glyphs ou um pacote .glyphspackage."
        case .sameSource: return "Escolha outro destino para manter o projeto original."
        case .incomplete(let problems):
            let examples = problems.prefix(5).joined(separator: "\n")
            let more = problems.count > 5 ? "\nMais \(problems.count - 5) ocorrências." : ""
            return "Não foi possível interpolar todos os glifos da cópia.\n\(examples)\(more)"
        }
    }
}

extension FontDocument {
    /// A separate, editable source, with geometry resolved before export
    /// filters. The original document and all its design locations stay intact.
    public func editableInstance(at index: Int) throws -> FontDocument {
        try checkWritable()
        guard instances.indices.contains(index), instances[index].extra["type"]?.text != "variable" else { throw EditableInstanceError.unavailable }
        if sourceFormatVersion < 3 {
            // Normalize v2 metrics, settings, axis definitions and user data once,
            // just as for a normal v3 save. Never copy v2 keys into the new root.
            let data = Data(GlyphsFile.serialize(try preparedForGlyphs3()).utf8)
            let modern = try GlyphsFile.parse(data: data)
            return try modern.editableInstance(at: index)
        }
        var style = instances[index]
        let weights = try InstanceFactors(font: self, instance: style)
        let (resolved, problems) = try instanceFont(style)
        var single = resolved
        guard problems.isEmpty else { throw EditableInstanceError.incomplete(problems) }

        // A normal, single-master instance lets Glyphs 3.5 open and re-save
        // even a design that originally had independent X/Y factors.
        style.active = true
        style.extra.removeValue(forKey: "instanceInterpolations")
        style.extra.removeValue(forKey: "manualInterpolation")
        style.extra.removeValue(forKey: "type")
        style.extra.removeValue(forKey: "variableStyleName")
        // These substitutions have already been applied to the resolved source.
        let applied: Set<String> = ["Replace Feature", "Replace Class", "Replace Prefix",
                                    "Remove Features", "Remove Classes", "Remove Prefixes", "Reencode Glyphs"]
        style.customParameters.removeAll { !$0.disabled && applied.contains($0.name) }
        style.extra["weightClass"] = single.masters[0].extra["weightClass"]
        single.instances = [style]
        // A background from the first source is not an interpolated result.
        for g in single.glyphs.indices {
            for l in single.glyphs[g].layers.indices { single.glyphs[g].layers[l].background = nil }
        }
        single.customParameters.removeAll { ["Variable Font Origin", "Virtual Master", "Axis Mappings"].contains($0.name) }
        single.masters[0].axesValues = style.axesValues

        // The export model intentionally puts instance options on its temporary
        // master. Restore the two scopes for an editable project, keeping the
        // interpolated stems, overshoots, filtered metrics and vertical defaults.
        let temporary = single.masters[0].extra
        var master: PlistExtras = [:]
        if let stems = temporary["stemValues"] { master["stemValues"] = stems }
        let vertical: Set<String> = ["vheaVertTypoAscender", "vheaVertTypoDescender", "vheaVertTypoLineGap"]
        var parameters = originMaster?.customParameters ?? []
        let header = single.masters[0].customParameters.filter { !$0.disabled && vertical.contains($0.name) }
        parameters.removeAll { p in
            p.name == "Axis Location" || header.contains { $0.name == p.name }
        }
        let metricCount = extra["metrics"]?.array?.count ?? 0
        if metricCount > 0 {
            let rows = masters.map { $0.extra["metricValues"]?.array ?? [] }
            master["metricValues"] = .array((0..<metricCount).map { metric in
                var fields: PlistExtras = [:]
                for key in ["pos", "over"] {
                    var value = 0.0
                    for (row, weight) in zip(rows, weights.y) where row.indices.contains(metric) {
                        value += (row[metric].dict?[key]?.text.flatMap(Double.init) ?? 0) * weight
                    }
                    if value != 0 { fields[key] = .number(GlyphsFile.number(value)) }
                }
                return .dict(fields)
            })
        }
        single.masters[0].extra = master
        single.masters[0].customParameters = parameters + header
        single.setItalicAngle(temporary["italicAngle"]?.text.flatMap(Double.init) ?? 0, master: 0)
        return single
    }
}

extension FontFile {
    public static func writeEditableInstance(_ font: FontDocument, at index: Int, to url: URL,
                                             source: URL?, legacySource: URL? = nil) throws {
        guard native.contains(url.pathExtension.lowercased()) else { throw EditableInstanceError.unsupportedFormat }
        guard isSeparate(url, from: [source, legacySource]) else { throw EditableInstanceError.sameSource }
        let copy = try font.editableInstance(at: index)
        try write(copy, to: url)
    }
}
