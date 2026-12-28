import AppKit
import CoreText
@testable import Tipus
import TipusCore

let _ = NSApplication.shared
let sample = """
{ familyName = Preview; unitsPerEm = 1000; fontMaster = (
    {id = L; weightValue = 100; capHeight = 700;},
    {id = H; weightValue = 200; capHeight = 780;}
  );
  glyphs = ({glyphname = A; unicode = 0041; layers = (
    {layerId = L; width = 500;}, {layerId = H; width = 700;}
  );});
  instances = (
    {name = Automatic; interpolationWeight = 150; instanceInterpolations = {L = 1;};},
    {name = Manual; interpolationWeight = 150; manualInterpolation = 1; instanceInterpolations = {L = 0.75; H = 0.25;};},
    {name = Split; interpolationWeight = 150; manualInterpolation = 1; instanceInterpolations = {L = "{0.75,0.25}"; H = "{0.25,0.75}";};},
    {name = Invalid; manualInterpolation = 1; instanceInterpolations = {L = "{0.75,?}";};}
  );
}
"""
let font = try GlyphsFile.parse(data: Data(sample.utf8))
func verify(_ condition: Bool, _ message: String) {
    guard condition else { print("FAILED", message); exit(1) }
    print("pass", message)
}
for (index, expected) in [(600, 740), (550, 720), (550, 760)].enumerated() {
    var notes: [String] = []
    guard let data = TextPreviewWindowController.fontData(font, source: "i:\(index)", notes: &notes),
          let descriptor = CTFontManagerCreateFontDescriptorFromData(data as CFData) else {
        print("FAILED", index, notes)
        exit(1)
    }
    let preview = CTFontCreateWithFontDescriptor(descriptor, 1000, nil)
    var letter: UniChar = 65
    var glyph: CGGlyph = 0
    let found = CTFontGetGlyphsForCharacters(preview, &letter, &glyph, 1)
    let advance = CTFontGetAdvancesForGlyphs(preview, .horizontal, &glyph, nil, 1)
    verify(found && advance == Double(expected.0) && CTFontGetCapHeight(preview) == CGFloat(expected.1),
           "Prévia Core Text de \(font.instances[index].name) com avanço \(advance) e altura \(CTFontGetCapHeight(preview))")
}
var notes: [String] = []
let invalid = TextPreviewWindowController.fontData(font, source: "i:3", notes: &notes)
verify(invalid == nil && notes.first?.contains("Invalid") == true, "Prévia avisa sobre fatores inválidos sem substituir pelo primeiro master")

var selectable = font
selectable.instances[0].extra["type"] = .string("variable")
selectable.instances[1].active = false
selectable.instances[1].name = "Split"
let save = NSSavePanel()
guard let picker = EditableInstancePicker(font: selectable, panel: save) else { fatalError("picker") }
verify(picker.index == 2 && picker.styles.numberOfItems == 3 && save.nameFieldStringValue == "Preview-Split.glyphs",
       "Cópia editável ignora exportação variável e começa na primeira instância ativa")
picker.styles.selectItem(at: 0)
picker.styles.sendAction(picker.styles.action, to: picker.styles.target)
verify(picker.index == 1 && picker.styles.title.contains("inativa"),
       "Seleção por índice distingue estilos homônimos e inativos")
save.nameFieldStringValue = "Teste pessoal.glyphs"
picker.formats.selectItem(at: 1)
picker.formats.sendAction(picker.formats.action, to: picker.formats.target)
verify(save.nameFieldStringValue == "Teste pessoal.glyphspackage", "Troca de formato respeita o nome escolhido")
selectable.instances = [selectable.instances[0]]
verify(EditableInstancePicker(font: selectable, panel: save) == nil, "Projeto só com instância variável não sugere cópia estática")
