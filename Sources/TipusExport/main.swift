import Foundation
import TipusCore

// Command-line export.
//   TipusExport <input.glyphs> --out DIR [--format ttf|otf|variable]
//                      [--backend fontmake|native] [--python PATH] [--flavors plain,woff,woff2,eot]
//                      [--overlaps remove|keep] [--autohint yes|no]
//       fontmake when available (native TTF fallback), files written into DIR.
//   TipusExport <input.glyphs> <output.ttf> [masterID]
//       one master through the native TrueType writer (CFF for an .otf path).
//   TipusExport <input.glyphs> --save <output.glyphs> [--instance-index N]
//       N is the zero-based index of an instance to resolve as a new project.
//       open and save again (round-trip check); .glyphspackage also works.
//   TipusExport <legacy.glyphs> --save-v2 <copy.glyphs> [--protect-v2 yes|no]
//       Preserve the Glyphs 2 source and relocate linked images if needed.
//   TipusExport <input> --proof FILE.pdf [--master-id ID] [--palette-index N] [--include-inactive yes|no]
//   TipusExport <input> --sources DIR
//       UFO (one master) or DesignSpace + UFOs. Inputs: .glyphs, .glyphspackage, .ufo, .designspace, .ttf, .otf.

func fail(_ message: String, _ code: Int32) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

var positional: [String] = []
var options: [String: String] = [:]
var args = CommandLine.arguments.dropFirst()
while let arg = args.popFirst() {
    if arg.hasPrefix("--") {
        guard let value = args.popFirst() else { fail("Informe um valor para \(arg).", 2) }
        options[String(arg.dropFirst(2))] = value
    } else {
        positional.append(arg)
    }
}
guard let input = positional.first else {
    fail("Uso: TipusExport <entrada> --out PASTA [--format ttf|otf|variable] "
        + "[--backend fontmake|native] [--python CAMINHO] [--timeout SEGUNDOS]\n"
        + "     TipusExport <entrada> <saída.ttf|.otf> [ID_MESTRA]\n"
        + "     TipusExport <entrada> --save <saída.glyphs> [--instance-index N]\n"
        + "     TipusExport <entrada> --proof PROVA.pdf [--master-id ID] [--palette-index N] [--include-inactive yes|no]\n"
        + "     TipusExport <original.glyphs> --save-v2 <cópia.glyphs> [--protect-v2 yes|no]", 2)
}

do {
    let source = URL(fileURLWithPath: input)
    if options["proof"] == nil && ["master-id", "palette-index", "include-inactive"].contains(where: { options[$0] != nil }) {
        fail("As opções --master-id, --palette-index e --include-inactive exigem --proof.", 2)
    }
    if let output = options["save-v2"] {
        let protect = options["protect-v2"] ?? "no"
        guard options.keys.allSatisfy({ ["save-v2", "protect-v2"].contains($0) }),
              positional.count == 1, ["yes", "no"].contains(protect) else {
            fail("Use --save-v2 ARQUIVO [--protect-v2 yes|no]", 2)
        }
        let (font, legacy) = try FontFile.readForEditing(url: source)
        guard let legacy else { throw Glyphs2CopyError.notLegacy }
        try legacy.writeCopy(font, to: URL(fileURLWithPath: output), protectForGlyphs3: protect == "yes")
        print(output)
        exit(0)
    }
    if options["protect-v2"] != nil { fail("--protect-v2 exige --save-v2.", 2) }
    let font = try FontFile.read(url: source)
    if let path = options["proof"] {
        let include = options["include-inactive"] ?? "no"
        guard positional.count == 1,
              options.keys.allSatisfy({ ["proof", "master-id", "palette-index", "include-inactive"].contains($0) }),
              let palette = Int(options["palette-index"] ?? "0"),
              (0..<max(1, font.colorPalettes.count)).contains(palette),
              ["yes", "no"].contains(include) else {
            fail("Use --proof ARQUIVO.pdf [--master-id ID] [--palette-index N] [--include-inactive yes|no]", 2)
        }
        let proof = try FontProof(font: font, masterID: options["master-id"], palette: palette,
                                  includeInactive: include == "yes")
        try proof.write(to: URL(fileURLWithPath: path), protecting: [source])
        print(path)
    } else if let indexText = options["instance-index"] {
        guard let index = Int(indexText), let saved = options["save"] else {
            fail("Use --instance-index com um índice a partir de zero e --save ARQUIVO.", 2)
        }
        try FontFile.writeEditableInstance(font, at: index, to: URL(fileURLWithPath: saved), source: source)
        print(saved)
    } else if options["anchors"] != nil {
        // Propagated anchors of every layer, for comparison with glyphsLib.
        for glyph in font.glyphs {
            for layer in glyph.layers {
                let anchors = font.propagatedAnchors(of: glyph, layer: layer)
                    .map { "\($0.name)@\(GlyphsFile.number($0.x)),\(GlyphsFile.number($0.y))" }.sorted()
                print("\(glyph.name)\t\(layer.layerId)\t\(anchors.joined(separator: " "))")
            }
        }
    } else if let saved = options["save"] {
        try FontFile.write(font, to: URL(fileURLWithPath: saved), preserving: source)
        print(saved)
    } else if let folder = options["sources"] {
        print(try FontFile.exportSources(font, to: URL(fileURLWithPath: folder)).path)
    } else if let out = options["out"] {
        guard let format = ExportFormat(rawValue: options["format"] ?? "ttf") else { fail("Use --format ttf, otf ou variable.", 2) }
        let backend = options["backend"].map { ExportBackend(rawValue: $0) ?? { fail("Use --backend fontmake ou native.", 2) }() }
        let flavors = Set((options["flavors"] ?? "plain").split(separator: ",").map { name -> WebFlavor in
            guard let flavor = WebFlavor(rawValue: String(name)) else { fail("Formato de saída desconhecido em --flavors: \(name).", 2) }
            return flavor
        })
        guard let seconds = Double(options["timeout"] ?? "600"), seconds.isFinite, seconds > 0 else {
            fail("Informe um número positivo de segundos para --timeout.", 2)
        }
        let control = ExportControl(timeout: seconds)
        signal(SIGINT, SIG_IGN)
        let interrupt = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
        interrupt.setEventHandler { control.cancel() }
        interrupt.resume()
        defer { interrupt.cancel() }
        let result = try FontExport.export(font: font, savedFile: source, isModified: false, format: format,
                                           to: URL(fileURLWithPath: out), python: options["python"],
                                           backend: backend, flavors: flavors,
                                           options: ExportOptions(removeOverlap: options["overlaps"] != "keep",
                                                                  autohint: options["autohint"] == "yes"),
                                           allowIncomplete: options["allow-incomplete"] == "yes", control: control)
        print("backend: \(result.backend.rawValue)")
        result.notes.forEach { print("aviso: \($0)") }
        result.files.forEach { print($0.path) }
    } else {
        guard positional.count >= 2 else { fail("Informe o caminho de saída ou use --out PASTA.", 2) }
        try FontFile.protectCompiledSource(source, from: URL(fileURLWithPath: positional[1]))
        let master = positional.count > 2 ? positional[2] : nil
        var notes: [String] = []
        let data = positional[1].lowercased().hasSuffix(".otf")
            ? try OTFExporter.data(for: font, masterID: master) : try TTFExporter.data(for: font, masterID: master, notes: &notes)
        notes.forEach { print("aviso: \($0)") }
        try data.write(to: URL(fileURLWithPath: positional[1]), options: .atomic)
        print("\(positional[1]): \(data.count) bytes")
    }
} catch ExportInterruption.cancelled {
    fail(ExportInterruption.cancelled.localizedDescription, 130)
} catch {
    fail("erro: \(error.localizedDescription)", 1)
}
