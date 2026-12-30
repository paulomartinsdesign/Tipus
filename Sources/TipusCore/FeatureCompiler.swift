import Foundation

/// A feature compilation error, located in the font's own code.
public struct FeatureError: Error, LocalizedError, Hashable, Sendable {
    public var message: String
    /// The prefix, class or feature it is in (nil when outside any).
    public var section: FeatureSection?
    /// Line within that section's code (1-based), or in the whole file without a section.
    public var line: Int
    public var column: Int

    public init(message: String, section: FeatureSection?, line: Int, column: Int) {
        self.message = message
        self.section = section
        self.line = line
        self.column = column
    }

    public var errorDescription: String? {
        guard let section else { return "linha \(line): \(message)" }
        let kind = ["prefix": "prefixo", "glyphClass": "classe", "feature": "feature", "generated": "kern/mark gerados"]
        return "\(kind[section.kind.rawValue] ?? "") \(section.name), linha \(line): \(message)"
    }
}

/// Compiles AFDKO feature code with fontTools' feaLib in a Python subprocess.
public enum FeatureCompiler {

    /// The first candidate Python (see `FontmakeExporter.candidatePythons`) with fontTools.
    public static func findPython(preferred: String? = nil) -> URL? {
        FontmakeExporter.candidatePythons(preferred: preferred).first { url in
            FileManager.default.isExecutableFile(atPath: url.path)
                && (try? FontmakeExporter.run(url, ["-c", "import fontTools.feaLib"], in: nil, timeout: 10))?.status == 0
        }
    }

    private static let script = #"""
import json, re, sys
from fontTools.feaLib.builder import addOpenTypeFeatures
from fontTools.feaLib.error import FeatureLibError
from fontTools.ttLib import TTFont
mode, fea, out = sys.argv[1], sys.argv[2], sys.argv[3]
if mode == "check":
    from fontTools.fontBuilder import FontBuilder
    from fontTools.pens.ttGlyphPen import TTGlyphPen
    order = [n for n in open(sys.argv[4], encoding="utf-8").read().split("\n") if n]
    fb = FontBuilder(1000, isTTF=True)
    fb.setupGlyphOrder(order)
    fb.setupCharacterMap({})
    fb.setupGlyf({n: TTGlyphPen(None).glyph() for n in order})
    fb.setupHorizontalMetrics({n: (0, 0) for n in order})
    fb.setupHorizontalHeader()
    font = fb.font
else:
    font = TTFont(sys.argv[4])
    # The feature code uses the font's glyph names; the file has production
    # names. Compile with the font's names, then put the production ones back.
    production = None
    if len(sys.argv) > 5:
        names = [n for n in open(sys.argv[5], encoding="utf-8").read().split("\n") if n]
        production = font.getGlyphOrder()
        if len(names) == len(production):
            font.setGlyphOrder(names)
        else:
            production = None
try:
    addOpenTypeFeatures(font, fea)
except FeatureLibError as e:
    loc = getattr(e, "location", None)
    msg = str(e).split(": ", 1)[-1] if loc else str(e)
    line, column = getattr(loc, "line", 0) or 0, getattr(loc, "column", 0) or 0
    if not line:
        # Some errors (missing glyphs) only give the place inside the message.
        m = re.search(r"\(first found at .*:(\d+):(\d+)\)", msg)
        if m:
            line, column = int(m.group(1)), int(m.group(2))
            msg = msg[:m.start()].replace("\n", " ").strip()
    print(json.dumps({"error": msg, "line": line, "column": column}))
    sys.exit(0)
except Exception as e:
    print(json.dumps({"error": str(e), "line": 0, "column": 0}))
    sys.exit(0)
if mode == "compile":
    if production:
        # Layout tables hold glyph names until they are compiled: compile
        # them with the font's names, then read them back with the file's.
        from fontTools.ttLib import newTable
        built = {t: font[t].compile(font) for t in ("GDEF", "GSUB", "GPOS") if t in font}
        font.setGlyphOrder(production)
        for t, data in built.items():
            table = newTable(t)
            table.decompile(data, font)
            font[t] = table
    font.save(out)
print(json.dumps({"ok": True, "tables": sorted(t for t in ("GSUB", "GPOS", "GDEF") if t in font)}))
"""#

    /// Compiles `fea` for a glyph set; nil when it compiles, else the error.
    public static func check(fea: String, sections: [FeatureSection], glyphOrder: [String], python: URL) throws -> FeatureError? {
        let dir = try workDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let order = dir.appendingPathComponent("order.txt")
        try glyphOrder.joined(separator: "\n").write(to: order, atomically: true, encoding: .utf8)
        return try run(mode: "check", fea: fea, sections: sections, input: order, output: nil, python: python, dir: dir).error
    }

    /// Compile against the source names in the same glyph order as the
    /// native outline writers, including any generated color-layer glyphs.
    public static func addFeatures(to binary: Data, file: (text: String, sections: [FeatureSection]),
                                   font: FontDocument, master: FontMaster, python: URL) throws -> Data {
        let set = try TTFExporter.GlyphSet(font: font.withSmartComponentsDecomposed(), master: master)
        let names = set.ordered.map { $0?.name ?? ".notdef" }
        return try addFeatures(to: binary, fea: file.text, sections: file.sections, python: python,
                               glyphNames: names == set.names ? nil : names)
    }

    /// Adds the features in `fea` to a TrueType font; throws the compile error.
    /// `glyphNames`: the font's names of the file's glyphs, in glyph order,
    /// when the file uses other (production) names; the code is compiled
    /// against them and the file keeps its own.
    public static func addFeatures(to ttf: Data, fea: String, sections: [FeatureSection], python: URL,
                                   glyphNames: [String]? = nil) throws -> Data {
        let dir = try workDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let input = dir.appendingPathComponent("in.ttf"), output = dir.appendingPathComponent("out.ttf")
        try ttf.write(to: input)
        var extra: [String] = []
        if let glyphNames {
            let names = dir.appendingPathComponent("names.txt")
            try glyphNames.joined(separator: "\n").write(to: names, atomically: true, encoding: .utf8)
            extra = [names.path]
        }
        if let error = try run(mode: "compile", fea: fea, sections: sections, input: input, output: output,
                               python: python, dir: dir, extra: extra).error {
            throw error
        }
        return try Data(contentsOf: output)
    }

    /// The font's feature file compiled against its exported glyphs.
    public static func check(font: FontDocument, python: URL) throws -> FeatureError? {
        let file = font.featureFile()
        let order = [".notdef"] + font.glyphs.filter { $0.export && $0.name != ".notdef" }.map(\.name)
        return try check(fea: file.text, sections: file.sections, glyphOrder: order, python: python)
    }

    private static func workDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tipus-fea-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func run(mode: String, fea: String, sections: [FeatureSection], input: URL, output: URL?,
                            python: URL, dir: URL, extra: [String] = []) throws -> (error: FeatureError?, tables: [String]) {
        let feaURL = dir.appendingPathComponent("features.fea")
        try fea.write(to: feaURL, atomically: true, encoding: .utf8)
        let result = try FontmakeExporter.run(python, ["-c", script, mode, feaURL.path,
                                                       (output ?? dir.appendingPathComponent("unused")).path, input.path] + extra,
                                              in: dir)
        let lastLine = result.log.split(separator: "\n").last.map(String.init) ?? ""
        guard let json = try? JSONSerialization.jsonObject(with: Data(lastLine.utf8)) as? [String: Any] else {
            return (FeatureError(message: result.log.isEmpty ? "feaLib falhou" : String(result.log.suffix(500)),
                                 section: nil, line: 0, column: 0), [])
        }
        if let message = json["error"] as? String {
            let line = json["line"] as? Int ?? 0
            let section = sections.last { $0.firstLine <= line }
            let local = section.map { line - $0.firstLine + 1 } ?? line
            return (FeatureError(message: message, section: section, line: local, column: json["column"] as? Int ?? 0), [])
        }
        return (nil, json["tables"] as? [String] ?? [])
    }
}
