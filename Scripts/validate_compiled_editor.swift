import AppKit
import UniformTypeIdentifiers
import TipusCore
@testable import Tipus

let _ = NSApplication.shared
let fm = FileManager.default
let scratch = fm.temporaryDirectory.appendingPathComponent("tipus-import-\(UUID().uuidString)")
try fm.createDirectory(at: scratch, withIntermediateDirectories: false)
let recent = UserDefaults.standard.object(forKey: "RecentFiles")
defer {
    UserDefaults.standard.set(recent, forKey: "RecentFiles")
    try? fm.removeItem(at: scratch)
}
func check(_ condition: Bool, _ label: String) {
    guard condition else { print("FAILED", label); exit(1) }
    print("pass", label)
}

let types = MainWindowController.fontOpenPanel().allowedContentTypes
let session = FontSession(font: .newDocument())
let controller = MainWindowController(session: session)
controller.recovery = RecoveryStore(folder: scratch.appendingPathComponent("recovery"))
let source = SampleFont.make()
for ext in ["ttf", "otf"] {
    let input = scratch.appendingPathComponent("Import.\(ext)")
    let data = try ext == "ttf" ? TTFExporter.data(for: source) : OTFExporter.data(for: source)
    try data.write(to: input)
    check(types.contains(UTType(filenameExtension: ext)!), "\(ext) enabled in the open panel")
    check(controller.open(url: input) && controller.fileURL == nil &&
          controller.importedFontURL == input && !session.hasUnsavedChanges &&
          RecentFiles.urls.first?.path == input.path, "\(ext) opens as an independent document")
    check(controller.filteredIndices().count == source.glyphs.count + 1 &&
          session.currentGlyph?.name == "A", "\(ext) grid and initial selection")
    controller.openCurrentGlyphInEditor()
    let before = session.currentLayer!.paths[0].nodes[0].x
    session.mutateCurrentLayer { $0.paths[0].nodes[0].x += 21 }
    check(session.hasUnsavedChanges && session.currentLayer!.paths[0].nodes[0].x == before + 21,
          "\(ext) editable outlines")
    session.undo()
    check(session.currentLayer!.paths[0].nodes[0].x == before, "\(ext) undo")
    session.redo()
    let project = scratch.appendingPathComponent("Edited-\(ext).glyphs")
    check(controller.writeFont(to: project) && controller.fileURL == project &&
          controller.importedFontURL == nil && !session.hasUnsavedChanges, "\(ext) save as project")
    let unchanged = try Data(contentsOf: input) == data
    check(controller.open(url: project) && session.currentLayer!.paths[0].nodes[0].x == before + 21 &&
          unchanged, "\(ext) saved edits persist without changing original")
}
