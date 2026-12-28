import AppKit
import TipusCore

extension MainWindowController {

    // MARK: - Kerning groups in bulk

    /// Fonte → Renomear grupo de kerning…: rename, merge (an existing name) or
    /// remove (empty name) a group on every glyph and in every master's kerning.
    @objc func renameKerningGroupAction(_ sender: Any?) {
        let groups: [(side: KerningSide, name: String, count: Int)] =
            [KerningSide.left, .right].flatMap { side in
                session.font.kerningGroups(side: side).map { (side, $0.key, $0.value.count) }
            }
            .sorted { ($0.side.rawValue, $0.name.lowercased()) < ($1.side.rawValue, $1.name.lowercased()) }
        guard !groups.isEmpty else { return showError("A fonte não tem grupos de kerning.") }
        let menu = NSPopUpButton(frame: .zero, pullsDown: false)
        for group in groups {
            let side = group.side == .left ? "lado esquerdo" : "lado direito"
            menu.addItem(withTitle: "\(group.name) (\(side), \(group.count) \(group.count == 1 ? "glifo" : "glifos"))")
        }
        if let glyph = session.currentGlyph,
           let i = groups.firstIndex(where: { $0.side == .left && $0.name == glyph.leftKerningGroup }) {
            menu.selectItem(at: i)
        }
        let field = NSTextField(string: "")
        field.placeholderString = "vazio remove o grupo"
        guard runForm(title: "Renomear grupo de kerning",
                      message: "Muda o nome em todos os glifos do grupo e nos pares de kerning de todos os masters. "
                        + "Um nome que já existe junta os dois grupos (os pares que o outro grupo já tem ficam). "
                        + "Sem nome, o grupo e os seus pares são removidos.",
                      rows: [("Grupo", menu), ("Novo nome", field)]) else { return }
        let group = groups[max(menu.indexOfSelectedItem, 0)]
        let name = field.stringValue.trimmingCharacters(in: .whitespaces)
        session.mutate { $0.renameKerningGroup(group.name, to: name.isEmpty ? nil : name, side: group.side) }
    }

    /// Fonte → Atribuir grupos de kerning…: one or both sides' groups for the
    /// glyphs whose names match (spaces between names; `*` and `?` wildcards).
    @objc func assignKerningGroupsAction(_ sender: Any?) {
        let names = NSTextField(string: session.currentGlyph?.name ?? "")
        names.placeholderString = "A Aacute A.* "
        let left = NSTextField(string: ""), right = NSTextField(string: "")
        for f in [left, right] { f.placeholderString = "sem mudança" }
        let clear = NSButton(checkboxWithTitle: "Campos vazios tiram o grupo", target: nil, action: nil)
        guard runForm(title: "Atribuir grupos de kerning",
                      message: "Define o grupo do lado esquerdo e/ou direito de vários glifos de uma vez. "
                        + "Separe os nomes com espaços; * e ? funcionam como curinga.",
                      rows: [("Glifos", names), ("Grupo esquerdo", left), ("Grupo direito", right), ("", clear)]) else { return }
        let patterns = names.stringValue
        let removes = clear.state == .on
        let sides = [(KerningSide.left, left.stringValue), (.right, right.stringValue)]
            .filter { removes || !$0.1.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !sides.isEmpty, !patterns.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        var probe = session.font
        let changed = Set(sides.flatMap { probe.assignKerningGroup($0.1, side: $0.0, toGlyphsMatching: patterns) })
        guard !changed.isEmpty else { return showError("Nenhum glifo mudou (confira os nomes).") }
        session.mutate { $0 = probe }
    }
}
