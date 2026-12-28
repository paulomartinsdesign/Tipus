import AppKit
import TipusCore
@testable import Tipus

let _ = NSApplication.shared
func check(_ ok: Bool, _ label: String) {
    guard ok else { print("FAILED", label); exit(1) }
    print("pass", label)
}

func buttons(_ view: NSView) -> [NSButton] {
    view.subviews.flatMap { subview -> [NSButton] in
        if let button = subview as? NSButton { return [button] }
        return buttons(subview)
    }
}

func tap(_ title: String, in view: NSView) {
    guard let button = buttons(view).first(where: { $0.title == title }) else {
        print("FAILED missing button", title)
        exit(1)
    }
    button.performClick(nil)
}

let suite = "WelcomeTests." + UUID().uuidString
let prefs = UserDefaults(suiteName: suite)!
defer { prefs.removePersistentDomain(forName: suite) }
let chooser = ProjectChooser(preferences: prefs)
let catalog = ProjectScript.catalog
check(catalog.count == 36 && catalog.flatMap(\.sets).count == GlyphSets.all.count &&
      Set(catalog.flatMap(\.sets).map(\.id)) == Set(GlyphSets.all.map(\.id)), "gallery exposes every project repertoire once")
// Verify what the count next to each choice promises, including non-BMP
// characters, unnamed starters and combinations that share a space.
for set in GlyphSets.all {
    let document = FontDocument.newProject(familyName: "Teste", sets: [set])
    let data = Data(GlyphsFile.serialize(document).utf8)
    let reopened = try GlyphsFile.parse(data: data)
    let names = document.glyphs.map(\.name)
    let codes = Set(document.glyphs.compactMap(\.unicode))
    check(!set.codes.isEmpty && document.glyphs.count == GlyphSets.glyphCount(for: [set]) &&
          Set(names).count == names.count && codes == Set(set.codes).union([0x20]) &&
          reopened.glyphs == document.glyphs, "project creation and round trip for " + set.id)
}
let tiles = chooser.grid.subviews.compactMap { $0 as? LaunchTile }
check(tiles.count == 36 && tiles[0].frame.midX == 88 && tiles[3].frame.midX == 556 &&
      tiles[4].frame.midY - tiles[0].frame.midY == 110 && chooser.grid.frame.height > 520,
      "four columns with independent scrolling")
check(tiles[0].outline != nil && tiles[10].outline != nil && tiles[14].outline != nil, "native and fallback vector marks")
check(chooser.prepare.state == .off && chooser.chosen.isEmpty, "initial project starts without presets")
var created: FontDocument?
chooser.onCreate = { created = $0; return true }
tap("Criar projeto", in: chooser)
check(created?.glyphs.map(\.name) == ["space"] && created?.familyName == "Nova Fonte", "empty project contains just space")

func search(_ value: String) {
    chooser.search.stringValue = value
    chooser.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: chooser.search))
}
search("arabe")
check(chooser.grid.subviews.count == 1, "accent-insensitive search uses the repertoire name")
tap("Arábico", in: chooser)
check(chooser.prepare.state == .on && chooser.chosen.map(\.id) == ["arabic"], "select a writing system")
search("ucraniano")
tap("Cirílico", in: chooser)
check(Set(chooser.chosen.map(\.id)) == ["arabic", "cyrillic-ukrainian"], "search within a script selects its matching preset")
search("absentxxx")
check(chooser.grid.subviews.first is NSTextField && chooser.chosen.count == 2, "empty results preserve selections")
search("latino")
tap("Latino", in: chooser)
tap("Latim básico (ASCII)", in: chooser.sidebar)
check(buttons(chooser.sidebar).contains { $0.title == "Latim-1 (Europa Ocidental)" },
      "unchecking the only active subset leaves its siblings available")
tap("Latim básico (ASCII)", in: chooser.sidebar)
tap("Latim-1 (Europa Ocidental)", in: chooser.sidebar)
check(chooser.chosen.count == 4, "combine subsets and writing systems")
chooser.prepare.state = .off
_ = chooser.prepare.sendAction(chooser.prepare.action, to: chooser.prepare.target)
check(chooser.chosen.isEmpty && !tiles.contains { $0.selected }, "switch off without discarding the draft")
chooser.prepare.state = .on
_ = chooser.prepare.sendAction(chooser.prepare.action, to: chooser.prepare.target)
check(chooser.chosen.count == 4 && tiles.filter(\.selected).count == 3, "switch on restores the draft")
search("")
tap("Arábico", in: chooser)
check(chooser.chosen.count == 3 && !chooser.chosen.contains { $0.id == "arabic" }, "remove one script")
tap("Dados da fonte", in: chooser.sidebar)
chooser.nameField.stringValue = "  Tipos  "
chooser.upmField.stringValue = "2048"
chooser.onCreate = { _ in false }
chooser.create()
check(prefs.stringArray(forKey: "NewProjectGlyphSets") == [], "declining replacement does not persist changes")
chooser.onCreate = { created = $0; return true }
chooser.create()
check(created?.familyName == "Tipos" && created?.unitsPerEm == 2048 &&
      created?.glyphs.count == GlyphSets.glyphCount(for: chooser.chosen), "custom family, UPM and deduplicated count")
check(ProjectChooser(preferences: prefs).chosen == chooser.chosen, "confirmed selection survives reopening")

// Use the real launch path with local fixture data and volatile launch defaults.
let fixture = URL(fileURLWithPath: "Fixtures/glyphsLib/GlyphsUnitTestSans3.glyphs").standardizedFileURL
let defaults = UserDefaults.standard
var arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
arguments["RecentFiles"] = [fixture.path]
arguments["ShowWelcomeAtLaunch"] = true
arguments["NewProjectGlyphSets"] = [String]()
defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
if ProcessInfo.processInfo.environment["TIPUS_WELCOME_IMAGES"] != nil {
    NSApp.applicationIconImage = NSImage(contentsOfFile: "Support/AppIcon.icns")
}
let app = AppDelegate()
NSApp.delegate = app
app.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
let editor = NSApp.windows.compactMap { $0.windowController as? MainWindowController }.first!
let home = editor.welcomeController!
let window = home.window!
let first = window.contentView as! LaunchPage
let frame = window.frame
// Capture only our own test view and its synthetic recent-file list.
func documentPage(_ name: String) throws {
    guard let folder = ProcessInfo.processInfo.environment["TIPUS_WELCOME_IMAGES"] else { return }
    let view = window.contentView!
    if name == "inicio" {
        let deadline = Date(timeIntervalSinceNow: 3)
        while (first.grid.subviews.last as? LaunchTile)?.outline == nil && Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        }
    }
    view.layoutSubtreeIfNeeded()
    view.displayIfNeeded()
    let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: bitmap)
    let target = URL(fileURLWithPath: folder).appendingPathComponent(name + ".png")
    try bitmap.representation(using: .png, properties: [:])!.write(to: target)
}
try documentPage("inicio")
check(window.isVisible && editor.window?.isVisible == false, "only the welcome window is visible at launch")
check(!editor.validateMenuItem(NSMenuItem(title: "", action: #selector(AppDelegate.saveDocument(_:)), keyEquivalent: "")),
      "no save command for the hidden editor")
check(first.grid.subviews.count == 2 && first.grid.subviews[0].bounds.height >= 150, "uncropped new-document tile beside recent file")
tap("Novo documento", in: first)
check(window.contentView is ProjectChooser && window.frame == frame && window.attachedSheet == nil,
      "new document replaces the home page in place")
try documentPage("novo-projeto")
if ProcessInfo.processInfo.environment["TIPUS_WELCOME_IMAGES"] != nil {
    tap("Latino", in: window.contentView!)
    try documentPage("selecao-escritas")
    tap("Latino", in: window.contentView!)
}
tap("Cancelar", in: window.contentView!)
check(window.contentView === first && editor.window?.isVisible == false, "cancel restores welcome with no editor")
app.newProject(nil)
check(window.contentView is ProjectChooser, "menu command opens the same project page")
window.performClose(nil)
check(window.contentView === first, "closing the picker returns to welcome")
editor.newFromGlyphSets(nil)
let focused = (window.contentView as! ProjectChooser).search
check(focused.currentEditor() != nil, "new from glyph sets focuses search")
let text = focused.currentEditor()!
text.string = "Brahmi"
text.selectedRange = NSRange(location: 1, length: 0)
let selectAll = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                 timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                 characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0)!
check(window.performKeyEquivalent(with: selectAll) && text.selectedRange.length == 6, "command-A selects search text")
tap("Criar projeto", in: window.contentView!)
check(!window.isVisible && editor.window?.isVisible == true && editor.session.font.glyphs.map(\.name) == ["space"],
      "confirming the project reveals the editor with just space")
editor.newDocument(nil)
check(editor.session.font.glyphs.count == 66, "quick new document still uses its separate preset")
editor.newProject(nil)
check(editor.window?.attachedSheet?.contentView is ProjectChooser, "document menu opens the gallery as a sheet")
editor.window?.attachedSheet?.performClose(nil)
RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.45))
check(editor.window?.attachedSheet == nil && editor.session.font.glyphs.count == 66, "cancel sheet preserves existing font")
editor.showWelcome(nil)
let second = editor.welcomeController!.window!
tap(fixture.lastPathComponent, in: second.contentView!)
check(!second.isVisible && editor.window?.isVisible == true && editor.fileURL == fixture, "open a recent document and dismiss welcome")
editor.window?.orderOut(nil)

// Simulate a Finder request delivered by Launch Services before launch completes.
let finder = AppDelegate()
check(finder.application(NSApp, openFile: fixture.path), "queue a Finder document before startup")
finder.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
let opened = NSApp.windows.filter(\.isVisible).compactMap { $0.windowController as? MainWindowController }.first!
check(opened.welcomeController == nil && opened.fileURL == fixture, "launching with a file bypasses welcome")
opened.window?.orderOut(nil)
arguments["ShowWelcomeAtLaunch"] = false
defaults.removeVolatileDomain(forName: UserDefaults.argumentDomain)
defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
let direct = AppDelegate()
direct.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
let quick = NSApp.windows.filter(\.isVisible).compactMap { $0.windowController as? MainWindowController }.first!
check(quick.welcomeController == nil && quick.session.font.glyphs.count == 66, "disabled welcome opens quick new document")
quick.window?.orderOut(nil)
