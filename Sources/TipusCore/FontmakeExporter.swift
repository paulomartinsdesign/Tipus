import Foundation

public enum ExportFormat: String, CaseIterable, Sendable {
    case ttf, otf, variable

    public var title: String {
        switch self {
        case .ttf: return "TrueType (.ttf)"
        case .otf: return "OpenType CFF (.otf)"
        case .variable: return "TrueType variável (.ttf)"
        }
    }
}

/// Export choices beyond the format: overlap removal (on by default, as in
/// Glyphs) and TrueType autohinting with ttfautohint.
public struct ExportOptions: Equatable, Sendable {
    public var removeOverlap: Bool
    public var autohint: Bool

    public init(removeOverlap: Bool = true, autohint: Bool = false) {
        self.removeOverlap = removeOverlap
        self.autohint = autohint
    }
}

public enum ExportBackend: String, Sendable {
    case fontmake, native
}

public enum FontExportError: Error, LocalizedError {
    case needsFontmake(ExportFormat)
    case nativeOnlyTTF(ExportFormat)
    case fontmakeFailed(String)
    case incompleteFeatures(String)
    case noOutput

    public var errorDescription: String? {
        switch self {
        case .needsFontmake(let format):
            return "Para exportar em \(format.title), selecione um Python com fontmake instalado na janela de exportação."
        case .nativeOnlyTTF(let format):
            return "O exportador nativo gera fontes estáticas TrueType e CFF. Para \(format.title), escolha o fontmake."
        case .fontmakeFailed(let log):
            return "Falha ao executar o fontmake.\n\(log)"
        case .incompleteFeatures(let detail):
            return "A fonte pode sair sem kerning, marcas, ligaduras ou substituições OpenType. " + detail
        case .noOutput:
            return "A exportação não gerou nenhum arquivo de fonte. Verifique os formatos e as instâncias selecionadas."
        }
    }
}

public struct ExportResult: Sendable {
    public var files: [URL]
    public var backend: ExportBackend
    /// Why the native exporter was used, or what the fontmake run could not keep.
    public var notes: [String]
}

/// Runs fontmake (glyphsLib + ufo2ft) as a subprocess with a configurable Python.
public struct FontmakeExporter: Sendable {
    public var python: URL

    public init(python: URL) { self.python = python }

    /// Python interpreters to try, most specific first: an explicit path, the
    /// TIPUS_PYTHON environment variable, this checkout's `.venv` (when
    /// running from source), then common system locations.
    public static func candidatePythons(preferred: String?) -> [URL] {
        var paths = [preferred, ProductIdentity.environment()["TIPUS_PYTHON"]].compactMap { $0 }
        #if DEBUG
        let checkout = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        paths.append(checkout.appendingPathComponent(".venv/bin/python").path)
        #endif
        paths += ["/opt/homebrew/bin/python3", "/usr/local/bin/python3", "/usr/bin/python3"]
        return paths.filter { !$0.isEmpty }.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
    }

    /// The first candidate that can import fontmake, or nil.
    public static func find(preferred: String? = nil) -> FontmakeExporter? {
        for url in candidatePythons(preferred: preferred)
        where FileManager.default.isExecutableFile(atPath: url.path) {
            if let result = try? run(url, ["-c", "import fontmake"], in: nil, timeout: 10), result.status == 0 {
                return FontmakeExporter(python: url)
            }
        }
        return nil
    }

    /// fontmake arguments. Static fonts come from the instances when there are
    /// any, else from the masters.
    public static func arguments(source: URL, format: ExportFormat, outputDir: URL,
                                 interpolate: Bool, keepDirection: Bool, pathops: Bool,
                                 options: ExportOptions = ExportOptions()) -> [String] {
        let inputFlag = source.pathExtension == "designspace" ? "-m" : "-g"
        var args = ["-m", "fontmake", inputFlag, source.path, "-o", format.rawValue,
                    "--output-dir", outputDir.path]
        if interpolate && format != .variable { args.append("-i") }
        if keepDirection { args.append("--keep-direction") }
        if !options.removeOverlap { args.append("--keep-overlaps") }
        else if pathops { args += ["--overlaps-backend", "pathops"] }
        if options.autohint && format != .otf { args.append("-a") }
        return args
    }

    /// Builds `format` from the .glyphs file at `source` into a new temporary folder
    /// and returns the font files.
    public func export(source: URL, format: ExportFormat, font: FontDocument,
                       options: ExportOptions = ExportOptions(), documentURL: URL? = nil,
                       workRoot: URL = FileManager.default.temporaryDirectory) throws -> [URL] {
        let work = workRoot
            .appendingPathComponent("tipus-fontmake-\(UUID().uuidString)")
        let output = work.appendingPathComponent("fonts")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let pathops = (try? Self.run(python, ["-c", "import pathops"], in: nil, timeout: 10))?.status == 0
        try ExportControl.current?.check()
        var prepared = source
        // glyphsLib reads the v2 string "0" as a truthy exports flag. Give
        // fontmake normalized numeric flags without changing the original.
        let legacyFlags = font.sourceFormatVersion < 3 && font.instances.contains { instance in
            !instance.active || ["isBold", "isItalic", "manualInterpolation"].contains { instance.extra[$0]?.string != nil }
        }
        if font.generatesVerticalKerning || legacyFlags {
            let copy = try font.withVerticalKerningFeature(variable: format == .variable)
            prepared = work.appendingPathComponent("Prepared.glyphs")
            try FontFile.write(copy, to: prepared, preserving: documentURL ?? source)
        }
        let input = try localizedDesignspace(font: font, source: prepared, work: work) ?? prepared
        let args = Self.arguments(source: input, format: format, outputDir: output,
                                  interpolate: font.instances.contains(where: \.active),
                                  keepDirection: font.isDrawnInTrueTypeDirection, pathops: pathops, options: options)
        // fontmake writes intermediate UFOs into the working directory.
        let result = try runFontmake(args, in: work)
        guard result.status == 0 else {
            throw FontExportError.fontmakeFailed(String(result.log.suffix(2000)))
        }
        if format != .variable {
            try rebuildCustomInstances(font: font, documentURL: documentURL ?? source, format: format, output: output, work: work, pathops: pathops,
                                         options: options)
        }
        let files = (try? FileManager.default.contentsOfDirectory(at: output, includingPropertiesForKeys: nil)) ?? []
        let fonts = files.filter { ["ttf", "otf"].contains($0.pathExtension) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !fonts.isEmpty else { throw FontExportError.noOutput }
        return fonts
    }

    /// DesignSpace locations cannot express explicit master coefficients or
    /// Glyphs-specific filters. Build those static instances from a single
    /// resolved master and replace the corresponding automatic output.
    func rebuildCustomInstances(font: FontDocument, documentURL: URL, format: ExportFormat, output: URL, work: URL,
                                  pathops: Bool, options: ExportOptions = ExportOptions()) throws {
        for (i, instance) in font.instances.enumerated() where instance.active {
            try ExportControl.current?.check()
            let filters = FontDocument.filters(of: instance).filter { FilterSpec.supported.contains($0.name) }
            guard !filters.isEmpty || instance.usesManualInterpolation else { continue }
            var (single, _) = try font.instanceFont(instance)
            single.apply(filters: filters)
            // A real master's keys (stems…) with the instance's parameters; the
            // filters are done, so glyphsLib must not see them again.
            var params = single.masters[0].extra["customParameters"]?.array ?? []
            params.removeAll { ["Filter", "PreFilter"].contains($0.dict?["name"]?.text ?? "") }
            for key in ["weightClass", "widthClass"] where !params.contains(where: { $0.dict?["name"]?.text == key }) {
                if let value = instance.extra[key] { params.append(.dict(["name": .string(key), "value": value])) }
            }
            let translations = ExportParameters.styleNames(in: instance.extra)
            if !translations.isEmpty {
                let info = ExportInfo(font: single, master: single.masters[0])
                let names = info.nameRecords.filter { record in
                    [2, 17].contains(record.id) && translations[record.language] != nil
                }
                let entries: [PlistValue] = names.map { record in
                    let value = "\(record.id) \(record.platform) \(record.encoding) \(record.language); \(record.text)"
                    return .dict(["name": .string("Name Table Entry"), "value": .string(value)])
                }
                params.insert(contentsOf: entries, at: 0)
            }
            var extra = font.originMaster?.extra ?? [:]
            if let stems = single.masters[0].extra["stemValues"] { extra["stemValues"] = stems }
            extra["customParameters"] = params.isEmpty ? nil : .array(params)
            single.masters[0].extra = extra
            single.instances = []
            let dir = work.appendingPathComponent("filtered-\(i)")
            let fonts = dir.appendingPathComponent("fonts")
            try FileManager.default.createDirectory(at: fonts, withIntermediateDirectories: true)
            let source = dir.appendingPathComponent("instance.glyphs")
            try FontFile.write(single.withVerticalKerningFeature(variable: false), to: source, preserving: documentURL)
            let args = Self.arguments(source: source, format: format, outputDir: fonts, interpolate: false,
                                      keepDirection: font.isDrawnInTrueTypeDirection, pathops: pathops,
                                      options: options)
            let result = try runFontmake(args, in: dir)
            guard result.status == 0 else { throw FontExportError.fontmakeFailed(String(result.log.suffix(2000))) }
            for file in (try? FileManager.default.contentsOfDirectory(at: fonts, includingPropertiesForKeys: nil)) ?? [] {
                let target = output.appendingPathComponent(file.lastPathComponent)
                try? FileManager.default.removeItem(at: target)
                try FileManager.default.moveItem(at: file, to: target)
            }
        }
    }

    /// ufo2ft serializes feaLib's parsed feature names before compiling again.
    /// Some fontTools versions write raw quotes and backslashes on this second pass.
    /// On those versions use the encoding-aware name-record writer within this process.
    func runFontmake(_ arguments: [String], in directory: URL) throws -> (status: Int32, log: String) {
        let script = #"""
        import runpy
        from fontTools.feaLib import ast

        probe = ast.FeatureNameStatement("ss01", 3, 1, 1033, '"\\')
        if probe.string in probe.asFea():
            def feature_name(self, indent=""):
                record = ast.NameRecord.asFea(self, indent)
                tag = "sizemenuname" if self.nameID == "size" else "name"
                return tag + " " + record.split(" ", 2)[2]
            ast.FeatureNameStatement.asFea = feature_name
        # fontMath may copy public.verticalOrigin from the default master
        # while interpolating advances. Apply the glyph's own variation model
        # to this scalar too, including any intermediate layer sources.
        from fontMath.mathGlyph import MathGlyph
        origin_key = "public.verticalOrigin"
        probe_glyph = MathGlyph(None)
        probe_glyph.width = probe_glyph.height = 0
        probe_glyph.lib[origin_key] = 800
        if (probe_glyph * 0.5).lib.get(origin_key) == 800:
            try:
                from ufo2ft.instantiator import Variator
            except ImportError:
                Variator = None
            if Variator is not None:
                original_instance = Variator.instance_at
                def instance_with_origin(self, location):
                    result = original_instance(self, location)
                    if isinstance(result, MathGlyph) and origin_key in result.lib:
                        origins = [g.lib.get(origin_key) for g in self.masters]
                        if None not in origins and len(set(origins)) > 1:
                            result.lib[origin_key] = self.model.interpolateFromMasters(location, origins)
                    return result
                Variator.instance_at = instance_with_origin
        runpy.run_module("fontmake", run_name="__main__", alter_sys=True)
        """#
        return try Self.run(python, ["-c", script] + arguments.dropFirst(2), in: directory)
    }

    static func run(_ executable: URL, _ arguments: [String], in directory: URL?,
                    cancellation: ScriptCancellation? = nil, timeout: TimeInterval? = nil) throws
        -> (status: Int32, log: String) {
        let control = ExportControl.current
        try control?.check()
        let process = Process()
        process.executableURL = executable
        let tool = arguments.first == "-c"
        process.arguments = tool ? ["-I", "-B"] + arguments : arguments
        if let directory { process.currentDirectoryURL = directory }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        // Drain stdout and stderr together. Do not wait indefinitely for EOF from a grandchild.
        let input = pipe.fileHandleForReading
        defer { try? input.close() }
        let fd = input.fileDescriptor
        let deadline = ProcessInfo.processInfo.systemUptime + (timeout ?? (tool ? 300 : .infinity))
        let limit = 1 << 20
        var data = Data(), buffer = [UInt8](repeating: 0, count: 16384)
        var truncated = false
        while true {
            do {
                try control?.check()
                if cancellation?.cancelled == true { throw OutputError("Execução cancelada.") }
                if ProcessInfo.processInfo.systemUptime >= deadline {
                    if tool {
                        control?.interrupt(.timedOut)
                        throw ExportInterruption.timedOut
                    }
                    throw OutputError("O plugin excedeu o tempo limite.")
                }
            } catch {
                stop(process)
                throw error
            }
            var reader = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&reader, 1, 50)
            if ready < 0 && errno == EINTR { continue }
            if ready <= 0 {
                if !process.isRunning { break }
                continue
            }
            let n = read(fd, &buffer, buffer.count)
            if n < 0 && errno == EINTR { continue }
            if n <= 0 {
                if !process.isRunning { break }
                Thread.sleep(forTimeInterval: 0.01)
                continue
            }
            data.append(contentsOf: buffer.prefix(n))
            if data.count > limit {
                data.removeFirst(data.count - limit)
                truncated = true
            }
        }
        process.waitUntilExit()
        return (process.terminationStatus, (truncated ? "[saída abreviada]\n" : "") + String(decoding: data, as: UTF8.self))
    }

    private static func stop(_ process: Process) {
        guard process.isRunning else { return }
        let pid = process.processIdentifier
        // Include subprocesses only when Foundation gave the tool its own group.
        let grouped = pid > 1 && getpgid(pid) == pid && getpgrp() != pid
        let target = grouped ? -pid : pid
        func alive() -> Bool { process.isRunning || (grouped && kill(target, 0) == 0) }
        kill(target, SIGTERM)
        for _ in 0..<10 {
            if !alive() { return }
            Thread.sleep(forTimeInterval: 0.02)
        }
        if alive() { kill(target, SIGKILL) }
        for _ in 0..<25 where process.isRunning { Thread.sleep(forTimeInterval: 0.02) }
    }
}

extension FontDocument {
    /// True when most glyphs of the first master are drawn clockwise (the
    /// TrueType convention) instead of counter-clockwise (PostScript).
    public var isDrawnInTrueTypeDirection: Bool {
        guard let master = primaryMaster else { return false }
        var clockwise = 0, counterClockwise = 0
        for glyph in glyphs {
            guard let layer = glyph.layer(for: master.id) else { continue }
            let area = layer.paths.reduce(0.0) { total, path in
                let n = path.nodes
                return total + n.indices.reduce(0.0) { sum, i in
                    let a = n[i], b = n[(i + 1) % n.count]
                    return sum + (a.x * b.y - b.x * a.y) / 2
                }
            }
            if area < 0 { clockwise += 1 } else if area > 0 { counterClockwise += 1 }
        }
        return clockwise > counterClockwise
    }
}
