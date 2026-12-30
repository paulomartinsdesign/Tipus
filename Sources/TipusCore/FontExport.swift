import Foundation

/// Export entry point: fontmake when it is available, the native TrueType
/// and CFF writers as a fallback (static fonts only).
public enum FontExport {

    /// Exports `font` as `format` into the folder `destination`, replacing files
    /// with the same names.
    /// - Parameters:
    ///   - savedFile: the document's .glyphs file. fontmake reads it directly when
    ///     `isModified` is false; otherwise the edits are saved to a temporary copy,
    ///     which keeps everything for Glyphs 3 sources.
    ///   - python: an explicit Python interpreter for fontmake, or nil to search.
    ///   - backend: force a backend, or nil for fontmake with native fallback.
    public static func export(font: FontDocument, savedFile: URL?, isModified: Bool,
                              format: ExportFormat, to destination: URL,
                              python: String? = nil, backend: ExportBackend? = nil,
                              flavors: Set<WebFlavor> = [.plain],
                              options: ExportOptions = ExportOptions(), allowIncomplete: Bool = false,
                              protecting original: URL? = nil, control: ExportControl = ExportControl()) throws -> ExportResult {
        if backend == .native && format == .variable { throw FontExportError.nativeOnlyTTF(format) }
        let fontmake = try control.perform { backend == .native ? nil : FontmakeExporter.find(preferred: python) }
        return try export(font: font, savedFile: savedFile, isModified: isModified, format: format,
                          to: destination, fontmake: fontmake, backend: backend, flavors: flavors,
                          python: python, options: options, allowIncomplete: allowIncomplete, protecting: original, control: control)
    }

    /// Same, with the fontmake runner given (nil when it is not available).
    public static func export(font: FontDocument, savedFile: URL?, isModified: Bool,
                              format: ExportFormat, to destination: URL,
                              fontmake: FontmakeExporter?, backend: ExportBackend? = nil,
                              flavors: Set<WebFlavor> = [.plain], python: String? = nil,
                              options: ExportOptions = ExportOptions(), allowIncomplete: Bool = false,
                              protecting original: URL? = nil, control: ExportControl = ExportControl()) throws -> ExportResult {
        try control.perform {
            try build(font: font, savedFile: savedFile, isModified: isModified, format: format,
                      to: destination, fontmake: fontmake, backend: backend, flavors: flavors,
                      python: python, options: options, allowIncomplete: allowIncomplete, protecting: original)
        }
    }

    private static func build(font: FontDocument, savedFile: URL?, isModified: Bool,
                              format: ExportFormat, to destination: URL,
                              fontmake: FontmakeExporter?, backend: ExportBackend?, flavors: Set<WebFlavor>,
                              python: String?, options: ExportOptions, allowIncomplete: Bool,
                              protecting original: URL?) throws -> ExportResult {
        var notes: [String] = []
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("tipus-export-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: work) }
        if format != .variable {
            var seen = Set<String>()
            for instance in font.instances where instance.active && instance.extra["type"]?.text != "variable" {
                let family = instance.extra["familyName"]?.text ?? font.familyName
                let name = ExportInfo.postScriptName(family: family, style: instance.name)
                guard seen.insert(name.lowercased()).inserted else {
                    throw OutputError("Instâncias com o mesmo nome de saída: \(name). Diferencie os nomes antes de exportar.")
                }
            }
        }
        var files: [URL] = []
        var used = ExportBackend.native

        let hasInstructions = format != .otf && font.glyphs.contains { glyph in
            glyph.export && glyph.layers.contains { $0.isMasterLayer && !$0.trueTypeRecords.isEmpty }
        }
        if hasInstructions && format == .ttf && backend == nil && !options.autohint {
            notes.append("Exportador nativo selecionado para compilar as instruções TrueType manuais.")
        } else if let fontmake, backend != .native {
            do {
                files = try withSourceFile(font: font, savedFile: savedFile, isModified: isModified) { source in
                    try fontmake.export(source: source, format: format, font: font, options: options,
                                        documentURL: savedFile, workRoot: work)
                }
                used = .fontmake
            } catch {
                try ExportControl.current?.check()
                guard format != .variable, backend == nil else { throw error }
                notes.append("O fontmake falhou. Foi usado o exportador nativo. \(error.localizedDescription)")
            }
        } else if backend == .fontmake || format == .variable {
            throw backend == .native ? FontExportError.nativeOnlyTTF(format) : FontExportError.needsFontmake(format)
        } else if backend == nil {
            notes.append("O fontmake não foi encontrado. Foi usado o exportador nativo.")
        }

        if used == .native {
            files = try nativeFonts(font: font, format: format, notes: &notes,
                                   python: FeatureCompiler.findPython(preferred: fontmake?.python.path ?? python),
                                   options: options, work: work, allowIncomplete: allowIncomplete)
        }
        if hasInstructions {
            if options.autohint {
                notes.append("O autohint está ativado. As instruções TrueType manuais foram omitidas.")
            } else if used == .fontmake {
                notes.append("O fontmake não compila as instruções TrueType manuais do projeto. Use TTF estático com o exportador nativo.")
            }
        }
        try ExportControl.current?.check()
        let web = !flavors.isDisjoint(with: [.woff, .woff2])
        let metadata = web ? try WOFFMetadata.payloads(font: font, files: files, format: format, backend: used) : [:]
        let webPython = flavors.contains(.woff2) ? fontmake?.python ?? FeatureCompiler.findPython(preferred: python) : nil
        files = try applyFlavors(flavors, to: files, metadata: metadata, python: webPython, notes: &notes)
        for file in files {
            let target = destination.appendingPathComponent(file.lastPathComponent)
            try FontFile.protectCompiledSource(savedFile, from: target)
            try FontFile.protectCompiledSource(original, from: target)
        }
        return ExportResult(files: try move(files, to: destination), backend: used, notes: notes)
    }

    /// Pass current Glyphs documents directly to fontmake. Unsaved edits use
    /// the same image-path relocation and serialization as a native Save As.
    static func withSourceFile<T>(font: FontDocument, savedFile: URL?, isModified: Bool,
                                  build: (URL) throws -> T) throws -> T {
        if let savedFile, !isModified, FontFile.native.contains(savedFile.pathExtension.lowercased()) {
            return try build(savedFile)
        }
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent("tipus-source-\(UUID().uuidString)")
        try fm.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temp) }
        let url = temp.appendingPathComponent("Source.glyphs")
        try FontFile.write(font, to: url, preserving: savedFile)
        return try build(url)
    }

    /// One TrueType (or CFF, for `.otf`) file per active instance
    /// (interpolated), or per master when the font has no active instances;
    /// named by PostScript name.
    static func nativeFonts(font: FontDocument, format: ExportFormat = .ttf, notes: inout [String], python: URL? = nil,
                            options: ExportOptions = ExportOptions(), work: URL, allowIncomplete: Bool) throws -> [URL] {
        let temp = work
            .appendingPathComponent("tipus-native-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        try ExportControl.current?.check()
        try font.checkComponentDepth()
        func missing(_ detail: String) throws {
            let error = FontExportError.incompleteFeatures(detail)
            guard allowIncomplete else { throw error }
            notes.append(error.localizedDescription)
        }
        var autohintOptions = ""
        func write(_ font: FontDocument, _ master: FontMaster, beforeFilters: FontDocument? = nil) throws -> URL {
            try ExportControl.current?.check()
            // File named Family-Style like fontmake, even when postscriptFontName differs.
            let info = ExportInfo(font: font, master: master)
            let name = ExportInfo.postScriptName(family: info.familyName, style: info.styleName)
            let url = temp.appendingPathComponent("\(name).\(format == .otf ? "otf" : "ttf")")
            guard !FileManager.default.fileExists(atPath: url.path) else {
                throw OutputError("Duas instâncias ou mestras geram o arquivo \(url.lastPathComponent). Revise os nomes.")
            }
            var outlines = font
            if options.removeOverlap, !outlines.removeOverlapsForExport(masterID: master.id) {
                notes.append("\(master.name): as sobreposições foram mantidas. Para removê-las, é necessário o macOS 14 ou posterior.")
            }
            try ExportControl.current?.check()
            var data: Data
            if format == .otf {
                data = try OTFExporter.data(for: outlines, masterID: master.id)
            } else {
                let hints = options.autohint ? [:] : (beforeFilters ?? font).trueTypeSources(masterID: master.id)
                data = try TTFExporter.data(for: outlines, masterID: master.id, instructionSources: hints, notes: &notes)
            }
            // Feature code plus generated kern/mark/mkmk, compiled with feaLib.
            // Automatic features follow the glyphs, as when Glyphs exports.
            try ExportControl.current?.check()
            let featureFont = font.refreshingAutomaticFeatures()
            let file = featureFont.featureFile(extra: font.positioningFeatureCode(layerID: master.id))
            if !file.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, python == nil {
                try missing("Python com fontTools não foi encontrado.")
            }
            if let python, !file.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                do {
                    data = try FeatureCompiler.addFeatures(to: data, file: file, font: outlines, master: master, python: python)
                } catch {
                    try ExportControl.current?.check()
                    try missing("\(master.name): \(error.localizedDescription)")
                }
            }
            try ExportControl.current?.check()
            try data.write(to: url)
            if format == .otf { subroutinize(url, python: python, notes: &notes) }
            if options.autohint && format != .otf { autohint(url, python: python, options: autohintOptions, notes: &notes) }
            return url
        }
        let instances = font.instances.filter(\.active)
        guard !instances.isEmpty else {
            return try font.masters.map { try write(font, $0) }
        }
        return try instances.map { instance in
            try ExportControl.current?.check()
            // An instance's "TTFAutohint options" (as fontmake reads them).
            autohintOptions = FontDocument.parameter(instance.extra, "TTFAutohint options")?.text ?? ""
            var (instanceFont, problems) = try font.instanceFont(instance)
            notes += problems.map { "\(instance.name): \($0)" }
            let beforeFilters = instanceFont
            for skipped in instanceFont.apply(filters: FontDocument.filters(of: instance)) {
                notes.append("\(instance.name): o exportador nativo não oferece suporte ao filtro \(skipped).")
            }
            return try write(instanceFont, instanceFont.masters[0], beforeFilters: beforeFilters)
        }
    }

    /// Moves repeated charstring parts of a CFF font into subroutines with
    /// cffsubr (as fontmake does by default), in place; the font stays as it
    /// is when the module is missing.
    static func subroutinize(_ url: URL, python: URL?, notes: inout [String]) {
        guard let python else {
            return notes.append("\(url.lastPathComponent): sem sub-rotinas. É necessário Python com cffsubr.")
        }
        let script = "import sys, cffsubr\nfrom fontTools.ttLib import TTFont\n"
            + "f = TTFont(sys.argv[1]); cffsubr.subroutinize(f); f.save(sys.argv[1])"
        let result = try? FontmakeExporter.run(python, ["-c", script, url.path], in: nil)
        if result?.status != 0 {
            notes.append("\(url.lastPathComponent): sem sub-rotinas. Verifique o cffsubr (pip install cffsubr). "
                + (result?.log.split(separator: "\n").last.map(String.init) ?? ""))
        }
    }

    /// Runs ttfautohint (the ttfautohint-py module) on a TTF in place, with
    /// ttfautohint command-line options ("-l 8 -r 50") when given.
    static func autohint(_ url: URL, python: URL?, options: String = "", notes: inout [String]) {
        guard let python else {
            return notes.append("\(url.lastPathComponent): sem autohint. É necessário Python com ttfautohint-py.")
        }
        let script = "import sys, shlex\nfrom ttfautohint import ttfautohint\nfrom ttfautohint.options import parse_args\n"
            + "ttfautohint(**parse_args(shlex.split(sys.argv[3]) + [sys.argv[1], sys.argv[2]]))"
        let hinted = url.deletingLastPathComponent().appendingPathComponent("hinted-" + url.lastPathComponent)
        let result = try? FontmakeExporter.run(python, ["-c", script, url.path, hinted.path, options], in: nil)
        if result?.status == 0, (try? FileManager.default.replaceItemAt(url, withItemAt: hinted)) != nil { return }
        notes.append("\(url.lastPathComponent): sem autohint. Verifique o ttfautohint-py (pip install ttfautohint-py). "
            + (result?.log.split(separator: "\n").last.map(String.init) ?? ""))
    }

    static func move(_ files: [URL], to destination: URL) throws -> [URL] {
        try ExportControl.current?.check()
        guard !files.isEmpty else { throw FontExportError.noOutput }
        let fm = FileManager.default
        let names = files.map(\.lastPathComponent)
        try StagedOutput.run(in: destination, names: names) { stage in
            for file in files {
                try ExportControl.current?.check()
                try fm.copyItem(at: file, to: stage.appendingPathComponent(file.lastPathComponent))
            }
            try ExportControl.current?.check(beginPublishing: true)
        }
        return names.map { destination.appendingPathComponent($0) }
    }
}
