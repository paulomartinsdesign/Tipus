import AppKit
import TipusCore

extension MainWindowController {

    /// Glifo → Informações do glifo…: name and Unicode values (any number,
    /// hex, separated by spaces). Renaming also updates components, corner
    /// components and kerning.
    @objc func glyphInfoAction(_ sender: Any?) {
        guard let glyph = session.currentGlyph else { return }
        let index = session.currentGlyphIndex
        let name = NSTextField(string: glyph.name)
        let unicodes = NSTextField(string: glyph.unicodes.map { String(format: "%04X", $0) }.joined(separator: " "))
        unicodes.placeholderString = "0041 00C0"
        guard runForm(title: "Informações do glifo",
                      message: "Unicodes em hexadecimal, separados por espaço; o primeiro é o principal. "
                        + "Renomear atualiza componentes, corner components e kerning (o código de features não muda).",
                      rows: [("Nome", name), ("Unicodes", unicodes)]) else { return }
        guard let values = FontDocument.parseUnicodes(unicodes.stringValue) else {
            return showError("“\(unicodes.stringValue)” não é uma lista de códigos hexadecimais.")
        }
        if let clash = session.font.glyphs.enumerated().first(where: { i, g in
            i != index && g.unicodes.contains(where: values.contains)
        }) {
            return showError("“\(clash.element.name)” já usa um desses Unicodes.")
        }
        var edited = session.font
        do {
            try edited.renameGlyph(at: index, to: name.stringValue)
        } catch {
            return showError(error.localizedDescription)
        }
        edited.glyphs[index].unicodes = values
        guard edited != session.font else { return }
        session.mutate { $0 = edited }
    }
}
