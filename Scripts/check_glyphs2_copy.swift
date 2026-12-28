// Exercise the public editor API against unmodified .glyphs files. Work on
// temporary duplicates. The second output is checked by openstep_plist.
import Foundation
import TipusCore

func exercise(_ input: URL, _ output: URL) throws {
    let (font, captured) = try FontFile.readForEditing(url: input)
    guard let captured else { throw Glyphs2CopyError.notLegacy }
    let unedited = output.deletingLastPathComponent().appendingPathComponent("NoChange.glyphs")
    try captured.writeCopy(font, to: unedited)
    guard FileManager.default.contentsEqual(atPath: input.path, andPath: unedited.path) else {
        throw Glyphs2CopyError.unsupported("byte comparison")
    }
    var edited = font
    edited.familyName += " QA"
    if !edited.glyphs.isEmpty, !edited.glyphs[0].layers.isEmpty {
        edited.glyphs[0].layers[0].width += 3.25
    }
    try captured.writeCopy(edited, to: output)
}

guard CommandLine.arguments.count == 3 else { exit(2) }
do {
    try exercise(URL(fileURLWithPath: CommandLine.arguments[1]), URL(fileURLWithPath: CommandLine.arguments[2]))
} catch {
    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
    exit(1)
}
