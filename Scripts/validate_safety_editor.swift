import AppKit
import TipusCore
@testable import Tipus

let _ = NSApplication.shared
let fm = FileManager.default
let folder = fm.temporaryDirectory.appendingPathComponent("tipus-editor-\(UUID().uuidString)")
try fm.createDirectory(at: folder, withIntermediateDirectories: false)
defer { try? fm.removeItem(at: folder) }
func check(_ condition: Bool, _ label: String) {
    guard condition else { print("FAILED", label); exit(1) }
    print("pass", label)
}

// Answer only this probe's NSAlert. Fail instead of waiting for human input.
func answer(_ response: NSApplication.ModalResponse, _ body: () -> Bool) -> Bool {
    var answered = false
    let timer = Timer(timeInterval: 0.04, repeats: true) { _ in
        if NSApp.modalWindow != nil {
            answered = true
            NSApp.stopModal(withCode: response)
        }
    }
    RunLoop.main.add(timer, forMode: .modalPanel)
    let result = body()
    timer.invalidate()
    check(answered, "document alert shown")
    return result
}

let session = FontSession(font: SampleFont.make())
let controller = MainWindowController(session: session)
controller.recovery = RecoveryStore(folder: folder.appendingPathComponent("editor-snapshots"))
let delegate = AppDelegate()
delegate.buildMenu(for: controller)
let window = controller.window!
let url = folder.appendingPathComponent("original.glyphs")
try GlyphsFile.write(session.font, to: url)
check(controller.open(url: url), "open scratch document")
session.mutate { $0.familyName = "Editada" }
let before = session.font
for text in ["{ unitsPerEm = 99999999999999999999; }",
             String(repeating: "(", count: 10000) + String(repeating: ")", count: 10000)] {
    let bad = folder.appendingPathComponent("invalida.glyphs")
    try Data(text.utf8).write(to: bad)
    let errorParent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 280),
                               styleMask: [.titled], backing: .buffered, defer: false)
    errorParent.orderFront(nil)
    let opened = controller.open(url: bad, errorWindow: errorParent)
    check(!opened && errorParent.attachedSheet != nil && session.font == before &&
          session.hasUnsavedChanges && controller.fileURL == url, "D-07 invalid document shows error and preserves unsaved work")
    if let sheet = errorParent.attachedSheet { errorParent.endSheet(sheet) }
    errorParent.orderOut(nil)
}
check(!answer(.alertSecondButtonReturn) { controller.windowShouldClose(window) } && session.hasUnsavedChanges,
      "D-01 cancel preserves edits")
check(!answer(.alertSecondButtonReturn) { delegate.applicationShouldTerminate(NSApp) == .terminateNow },
      "D-01 quit can be cancelled")
check(answer(.alertFirstButtonReturn) { controller.confirmClosing() } && !session.hasUnsavedChanges &&
      (try? FontFile.read(url: url).familyName) == "Editada", "D-01 save before closing")
session.mutate { $0.familyName = "Outra" }
var external = session.font
external.familyName = "Edição externa"
try GlyphsFile.write(external, to: url)
check(!answer(.alertFirstButtonReturn) { controller.writeFont(to: url) } && session.hasUnsavedChanges &&
      (try? FontFile.read(url: url))?.familyName == external.familyName, "D-05 external version preserved")
let copy = folder.appendingPathComponent("copia.glyphs")
check(controller.writeFont(to: copy) && (try? FontFile.read(url: copy))?.familyName == "Outra",
      "D-05 changes can be saved separately")
session.mutate { $0.familyName = "Não salvar" }
let store = RecoveryStore(folder: folder.appendingPathComponent("Recovery"))
store.save(.init(font: session.font, imageSource: copy)) { exit(1) }
let restored = try store.read(store.file)
check(restored.font == session.font && restored.imageSource == copy, "D-01 recovery snapshot round trip")
store.clear()
check(!fm.fileExists(atPath: store.file.path), "D-01 checkpoint cleared")
check(answer(.alertThirdButtonReturn) { controller.confirmClosing() } &&
      (try? FontFile.read(url: copy))?.familyName == "Outra", "D-01 discard does not write")
var mapped = SampleFont.make()
mapped.instances = []
func master(_ name: String, _ position: Double, _ user: Int) -> FontMaster {
    var result = FontMaster(id: name, name: name)
    result.axesValues = [position]
    result.extra["customParameters"] = .array([.dict(["name": .string("Axis Location"),
        "value": .array([.dict(["Axis": .string("Weight"), "Location": .number(String(user))])])])])
    return result
}
mapped.masters = [master("Light", 100, 300), master("Bold", 900, 700)]
mapped.glyphs = [Glyph(name: "A", layers: [Layer(layerId: "Light"), Layer(layerId: "Bold")])]
let axis = FontSession(font: mapped)
let id = try axis.configureMaster(id: "Light", duplicate: true, name: "Book", coordinates: [400])
check(axis.font.userLocation(axis: 0, design: 400) == 450, "D-04 duplicate keeps mapping")
_ = try axis.configureMaster(id: id, duplicate: false, name: "Book", coordinates: [500])
check(axis.font.userLocation(axis: 0, design: 500) == 500, "D-04 moving updates mapping")
axis.undo()
try GlyphsFile.write(axis.font, to: copy)
let reopened = try GlyphsFile.parse(url: copy)
check(reopened.userLocation(axis: 0, design: 400) == 450, "D-04 undo and reopen")
for name in [NSAppearance.Name.aqua, .darkAqua] {
    NSAppearance(named: name)!.performAsCurrentDrawingAppearance {
        func luminance(_ color: NSColor) -> Double {
            let rgb = color.usingColorSpace(.sRGB)!
            let c = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent].map { Double($0) }
                .map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return c[0] * 0.2126 + c[1] * 0.7152 + c[2] * 0.0722
        }
        let node = luminance(UI.nodeCorner)
        for canvas in [UI.canvasBackground, UI.canvasOutside] {
            let bg = luminance(canvas)
            check((max(node,bg)+0.05)/(min(node,bg)+0.05) >= 3, "L-04 node contrast \(name.rawValue)")
        }
    }
}

let orphan = controller.recovery.folder.appendingPathComponent("2147483646-stale.snapshot")
try fm.createDirectory(at: controller.recovery.folder, withIntermediateDirectories: true)
try PropertyListEncoder().encode(restored).write(to: orphan)
check(answer(.alertFirstButtonReturn) { controller.offerRecovery() } &&
      session.hasUnsavedChanges && controller.fileURL == nil && session.font == restored.font &&
      fm.fileExists(atPath: controller.recovery.file.path), "D-01 interrupted session restored as unsaved copy")
check(answer(.alertSecondButtonReturn) { window.performClose(nil); return window.isVisible },
      "D-01 close button respects cancellation")
check(answer(.alertThirdButtonReturn) { controller.confirmClosing() } &&
      !fm.fileExists(atPath: controller.recovery.file.path), "D-01 discard retires recovery data")
window.orderOut(nil)

let oldDomain = "test.tipus.old.\(UUID().uuidString)", newDomain = "test.tipus.new.\(UUID().uuidString)"
let preferences = UserDefaults.standard
defer { for domain in [oldDomain, newDomain] { preferences.removePersistentDomain(forName: domain) } }
preferences.setPersistentDomain(["shortcut": "custom", "style": "old"], forName: oldDomain)
preferences.setPersistentDomain(["style": "new"], forName: newDomain)
ProductIdentity.migratePreferences(preferences, from: oldDomain, to: newDomain)
let migrated = preferences.persistentDomain(forName: newDomain)!
check(migrated["style"] as? String == "new" && migrated["shortcut"] as? String == "custom" &&
      preferences.persistentDomain(forName: oldDomain)?["style"] as? String == "old",
      "L-07 migrate missing preferences without overwriting existing settings")
let bundle = URL(fileURLWithPath: "Fixtures/Plugins/DiamondTool.gsplugin")
let info = PluginInfo(bundle: bundle)!
let prompt = PluginManagerPanel.installAlert(info, url: bundle)
check(prompt.informativeText.contains(bundle.path) && prompt.informativeText.contains("rede") &&
      prompt.buttons.map(\.title) == ["Cancelar","Instalar"], "S-03 installation trust prompt defaults to cancel")

// Saving may fail after the user has already chosen Save in the close dialog.
let retrySession = FontSession(font: SampleFont.make())
let retryController = MainWindowController(session: retrySession)
retryController.recovery = RecoveryStore(folder: folder.appendingPathComponent("retry-snapshots"))
let protectedFolder = folder.appendingPathComponent("blocked")
try fm.createDirectory(at: protectedFolder, withIntermediateDirectories: false)
let protectedFile = protectedFolder.appendingPathComponent("exemplo.glyphs")
try GlyphsFile.write(retrySession.font, to: protectedFile)
let protectedBytes = try Data(contentsOf: protectedFile)
retryController.fileURL = protectedFile
let retryWindow = retryController.window!
retryWindow.orderFront(nil)
retrySession.mutate { $0.familyName = "Ainda não salvo" }
try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: protectedFolder.path)
let allowedClose = answer(.alertFirstButtonReturn) { retryController.windowShouldClose(retryWindow) }
try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: protectedFolder.path)
check(!allowedClose && retrySession.hasUnsavedChanges && retryWindow.attachedSheet != nil &&
      (try? Data(contentsOf: protectedFile)) == protectedBytes, "D-01 failed save stops close and preserves the original")
if let errorSheet = retryWindow.attachedSheet { retryWindow.endSheet(errorSheet) }
RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.45))
check(retryController.writeFont(to: protectedFile) && !retrySession.hasUnsavedChanges &&
      (try? FontFile.read(url: protectedFile))?.familyName == "Ainda não salvo", "D-01 save can be retried")
retryController.exportFont(nil)
RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.45))
func viewTree(_ root: NSView) -> [NSView] { [root] + root.subviews.flatMap(viewTree) }
let views = retryWindow.attachedSheet?.contentView.map(viewTree) ?? []
let chooser = views.compactMap { $0 as? NSButton }.first { $0.accessibilityLabel() == "Escolher Python" }
let field = views.compactMap { $0 as? NSTextField }.first { $0.placeholderString == "Detecção automática" }
check(chooser?.target != nil && chooser?.isEnabled == true && (field?.frame.width ?? 0) > 140,
      "E-01 export allows choosing Python and entering a virtual environment path")
if let sheet = retryWindow.attachedSheet { retryWindow.endSheet(sheet, returnCode: .alertSecondButtonReturn) }
RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.45))
retryWindow.orderOut(nil)

let isolatedID = "test.tipus.export." + UUID().uuidString
let isolated = UserDefaults(suiteName: isolatedID)!
defer { isolated.removePersistentDomain(forName: isolatedID) }
isolated.set("/example/old/bin/python", forKey: "FontmakePythonPath")
check(ExportSettings.saved(in: isolated).python == "/example/old/bin/python",
      "E-01 read the previous interpreter preference")
isolated.set(["format": "ttf", "python": "/example/new/bin/python"], forKey: ExportSettings.preferencesKey)
check(ExportSettings.saved(in: isolated).python == "/example/new/bin/python",
      "E-01 export, features and preview share the saved interpreter")
