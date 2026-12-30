import Foundation
import AppKit
@testable import TipusCore
@testable import Tipus

let fm = FileManager.default
let root = fm.temporaryDirectory.appendingPathComponent("tipus-failures-\(UUID().uuidString)")
try fm.createDirectory(at: root, withIntermediateDirectories: false)
defer { try? fm.removeItem(at: root) }
func file(_ name: String) -> URL { root.appendingPathComponent(name) }
func check(_ result: Bool, _ name: String) {
    guard result else { print("FAILED", name); exit(1) }
    print("pass", name)
}
func fails(_ operation: () throws -> Void) -> Bool {
    do { try operation(); return false } catch { return true }
}
let old = Data("anterior".utf8), new = Data("nova".utf8)
for value in [0.0000000123456789, -1234.56789012345, 40.0] {
    let token = GlyphsFile.number(value)
    check(Double(token) == value && !token.contains("e"), "Coordinate round-trip for \(value)")
}
let fullDisk = Result {
    try StagedOutput.run(in: root, names: ["Texto.ttf"]) { _ -> Void in
        throw CocoaError(.fileWriteOutOfSpace)
    }
}
if case .failure(let error) = fullDisk {
    check(error.localizedDescription.contains("espaço suficiente"), "Localized out-of-space error during staging")
} else { check(false, "Out-of-space error not propagated") }
try old.write(to: file("Texto.ttf"))
try fm.createDirectory(at: file("nova"), withIntermediateDirectories: false)
try new.write(to: file("nova/Texto.ttf"))
let exportFailed = fails {
    _ = try FontExport.move([file("nova/Texto.ttf"), file("inexistente.ttf")], to: root)
}
check(exportFailed && (try? Data(contentsOf: file("Texto.ttf"))) == old, "Q-01 missing input preserves previous font")
let rollback = fails {
    try StagedOutput.run(in: root, names: ["Texto.ttf","segunda.ttf"]) { stage in
        try new.write(to: stage.appendingPathComponent("Texto.ttf"))
    }
}
check(rollback && (try? Data(contentsOf: file("Texto.ttf"))) == old, "D-03 rollback after second item fails")
let collision = fails {
    try StagedOutput.run(in: root, names: ["Texto.ttf"], requireNew: true) { stage in
        try new.write(to: stage.appendingPathComponent("Texto.ttf"))
    }
}
check(collision && (try? Data(contentsOf: file("Texto.ttf"))) == old, "First save never overwrites a competing file")
let _ = NSApplication.shared
let sheet = ExportProgressPanel()
let cancel = sheet.contentView?.subviews.compactMap { $0 as? NSButton }.first
check(cancel?.keyEquivalent == "\u{1b}" && cancel?.title == "Cancelar", "Export sheet offers Esc and Cancel")
cancel?.performClick(nil)
let cancelled = Result {
    try sheet.control.perform { try FontExport.move([file("nova/Texto.ttf")], to: root) }
}
if case .failure(ExportInterruption.cancelled) = cancelled {
    check(cancel?.isEnabled == false && (try? Data(contentsOf: file("Texto.ttf"))) == old,
          "Cancel prevents publishing and preserves old output")
} else { check(false, "Export cancelled by the button") }
let timedOut = Result {
    try ExportControl(timeout: 0).perform { try TTFExporter.data(for: .newDocument()) }
}
if case .failure(ExportInterruption.timedOut) = timedOut {
    check(true, "Native export respects expired deadline")
} else { check(false, "Expired export must stop") }
let committing = ExportControl()
try committing.check(beginPublishing: true)
check(!committing.cancel(), "Cancel cannot interrupt publication")
let plugin = file("nova/Prova.gsplugin")
try fm.createDirectory(at: plugin, withIntermediateDirectories: false)
try Data("{}".utf8).write(to: plugin.appendingPathComponent("plugin.json"))
try old.write(to: plugin.appendingPathComponent("plugin.py"))
let installed = try PluginLoader.install(plugin, into: root)
try new.write(to: plugin.appendingPathComponent("plugin.py"))
let blocked = plugin.appendingPathComponent("extra")
try old.write(to: blocked)
try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: blocked.path)
let refused = fails { _ = try PluginLoader.install(plugin, into: root) }
try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: blocked.path)
check(refused && (try? Data(contentsOf: installed.appendingPathComponent("plugin.py"))) == old, "Q-01 copy failure preserves installed plugin")
_ = try PluginLoader.install(plugin, into: root)
check((try? Data(contentsOf: installed.appendingPathComponent("plugin.py"))) == new, "Q-01 update commits after validation")
let sample = SampleFont.make()
let oldUserData: PlistExtras = ["userData": .dict(["com.glyphsclone.ufo.filename": .string("Preservar.ufo")])]
check(UFOStash.get(oldUserData, UFOStash.fileName) as? String == "Preservar.ufo", "L-07 migration reads previous UFO names")
let ufo = file("Prova.ufo")
try FontFile.write(sample, to: ufo)
let original = try FileWrapper(url: ufo, options: .immediate)
try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
let protected = fails { try FontFile.write(sample, to: ufo) }
try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
check(protected && original.matchesContents(of: ufo), "D-03 destination permissions preserve previous UFO")

// Include explicit positioning, substitution and glyph classes. The stock
// glyphsLib fixture only generates GSUB without additional marks or kerning.
var font = SampleFont.make()
font.instances = []
font.features = [Feature(tag: "salt", code: "sub A by B;")]
font.setKerning(master: font.masters[0].id, left: "A", right: "V", value: -70)
font.featurePrefixes = [FeaturePrefix(name: "ClassDef", code: "table GDEF { GlyphClassDef [A B V], , , ; } GDEF;")]
var notes: [String] = []
let needsConfirmation: Bool
do {
    _ = try FontExport.nativeFonts(font: font, notes: &notes, python: nil, work: root, allowIncomplete: false)
    needsConfirmation = false
} catch FontExportError.incompleteFeatures { needsConfirmation = true }
check(needsConfirmation, "E-01 missing compiler requires explicit consent")
let partial = try FontExport.nativeFonts(font: font, notes: &notes, python: nil, work: root, allowIncomplete: true)
check(!partial.isEmpty && notes.contains { $0.contains("OpenType") }, "E-01 override reports incomplete export")
func temps() throws -> Set<String> {
    let names = try fm.contentsOfDirectory(atPath: fm.temporaryDirectory.path)
    return Set(names.filter { name in
        ["tipus-export-", "tipus-fea-", "tipus-native-", "tipus-fontmake-"].contains { name.hasPrefix($0) }
    })
}
let initial = try temps()
let result = try FontExport.export(font: font, savedFile: nil, isModified: true, format: .ttf, to: root, backend: .native)
func tags(_ url: URL) throws -> Set<String> {
    let bytes = try Data(contentsOf: url)
    let count = Int(bytes[4]) * 256 + Int(bytes[5])
    return Set((0..<count).map { index in
        let offset = 12 + index * 16
        return String(decoding: bytes[offset..<(offset + 4)], as: UTF8.self)
    })
}
let completeTags = try tags(result.files[0])
let absent = try tags(partial[0])
let expected: Set<String> = ["GPOS","GSUB","GDEF"]
check(completeTags.isSuperset(of: expected) && absent.isDisjoint(with: expected), "E-01 comparison of OpenType tables")
var duplicate = sample
duplicate.instances.append(duplicate.instances[0])
_ = fails { _ = try FontExport.export(font: duplicate, savedFile: nil, isModified: true, format: .ttf, to: root, backend: .native) }
let after = try temps()
check(after.subtracting(initial).isEmpty, "Q-04 native export, feature compilation and error clean up workspaces")
