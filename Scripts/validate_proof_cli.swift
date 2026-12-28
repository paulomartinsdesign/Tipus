// Run from the repository root with the path to TipusExport.
// PDFKit reads the product of the standalone CLI without importing our model.
import Foundation
import PDFKit

func check(_ condition: Bool, _ title: String) {
    if !condition { print("FAILED", title); exit(1) }
    print("pass", title)
}

guard CommandLine.arguments.count == 2 else {
    print("usage: swift Scripts/validate_proof_cli.swift <path to TipusExport>")
    exit(2)
}
let command = URL(fileURLWithPath: CommandLine.arguments[1])
let fm = FileManager.default
let tmp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: tmp) }
let file = tmp.appendingPathComponent("Prova de impressão.pdf")
let source = tmp.appendingPathComponent("Source.glyphs")
let package = tmp.appendingPathComponent("Family.glyphspackage")
let bold = "BFFFD157-90D3-4B85-B99D-9A2F366F03CA"
try fm.copyItem(at: URL(fileURLWithPath: "Fixtures/glyphsLib/GlyphsUnitTestSans3.glyphs"), to: source)

@discardableResult
func call(_ args: [String], success: Bool = true) throws -> String {
    let p = Process(), pipe = Pipe()
    p.executableURL = command
    p.arguments = args
    p.standardOutput = pipe
    p.standardError = pipe
    try p.run()
    let result = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    p.waitUntilExit()
    guard (p.terminationStatus == 0) == success else {
        print("FAILED", args, result)
        exit(1)
    }
    return result.trimmingCharacters(in: .whitespacesAndNewlines)
}

func proof(_ path: String, args: [String] = []) throws -> (pages: Int, text: String) {
    if fm.fileExists(atPath: file.path) { try fm.removeItem(at: file) }
    try call([path, "--proof", file.path] + args)
    let data = try Data(contentsOf: file)
    guard let document = PDFDocument(data: data),
          document.page(at: 0)?.bounds(for: .mediaBox).size == CGSize(width: 595, height: 842),
          let text = document.string else {
        print("FAILED unreadable PDF", path)
        exit(1)
    }
    return (document.pageCount, text)
}

let original = try Data(contentsOf: source)
let selected = try proof(source.path, args: ["--master-id", bold])
check(selected.text.contains("Bold") && selected.text.contains("U+0041"), "master chosen by identifier")
let all = try proof(source.path, args: ["--master-id", bold, "--include-inactive", "yes"])
check(!selected.text.contains("SEM EXPORT.") && all.text.components(separatedBy: "SEM EXPORT.").count == 3,
      "both inactive components appear only when requested")
try call([source.path, "--proof", file.path, "--master-id", bold, "--include-inactive", "no"])
let refreshed = PDFDocument(data: try Data(contentsOf: file))
check(refreshed?.string == selected.text && refreshed?.pageCount == selected.pages,
      "replacing an existing PDF restores the original active repertoire")
try call([source.path, "--save", package.path])
let packed = try proof(package.path, args: ["--master-id", bold])
check(selected == packed, "same proof text and page count after reopening a package")
let legacy = try proof("Fixtures/glyphsLib/GlyphsUnitTestSans.glyphs")
check(legacy.text.contains("Glyphs Unit Test Sans"), "v2 proof")
let quantico = "Fixtures/Quantico/Quantico-Regular.glyphs"
let large = try proof(quantico)
check(large.pages == 4 && large.text.contains("tilde.cap"), "all four pages preserve searchable glyph labels")
let ufo = try call([quantico, "--sources", tmp.appendingPathComponent("UFO").path])
let fromUFO = try proof(ufo)
check(fromUFO.pages == 4 && fromUFO.text.contains("U+0041"), "UFO proof")
let design = try call([source.path, "--sources", tmp.appendingPathComponent("Variation").path])
let fromDesign = try proof(design)
check(fromDesign.text.contains("Glyphs Unit Test Sans"), "DesignSpace proof in the standalone exporter")
let colors = try proof("Fixtures/Color/ColorPalettes.glyphs", args: ["--palette-index", "1"])
check(colors.text.contains("Color Palette Test"), "palette by zero-based index")
let lastGood = try Data(contentsOf: file)
for invalid in [["--master-id", "missing"], ["--palette-index", "-1"], ["--palette-index", "7"],
                ["--include-inactive", "unknown"], ["--save", source.path], ["--out", tmp.path]] {
    try call([source.path, "--proof", file.path] + invalid, success: false)
}
let alias = tmp.appendingPathComponent("linked.pdf")
try fm.linkItem(at: source, to: alias)
let inside = package.appendingPathComponent("Inside.pdf")
let shortcut = tmp.appendingPathComponent("shortcut.pdf")
try fm.createSymbolicLink(at: shortcut, withDestinationURL: source)
try call([source.path, "--proof", shortcut.path], success: false)
let link = try fm.destinationOfSymbolicLink(atPath: shortcut.path)
check(link == source.path, "symbolic link to the source left in place")
try call([source.path, "--proof", alias.path], success: false)
try call([source.path, "--proof", source.path], success: false)
try call([package.path, "--proof", inside.path], success: false)
try call([source.path, "--save", file.path, "--master-id", bold], success: false)
let after = try Data(contentsOf: source), unchanged = try Data(contentsOf: file)
check(original == after && unchanged == lastGood && !fm.fileExists(atPath: inside.path),
      "wrong arguments, hard links and nested destinations leave sources and existing output untouched")
