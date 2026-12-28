import AppKit

/// Switch only the conflicting bindings. Leave the same menu actions, tags,
/// responder chain and validation in use for both profiles.
enum KeyboardShortcuts {
    static let classicKey = "UseClassicGlyphShortcuts"

    static func items(in menu: NSMenu) -> [NSMenuItem] {
        menu.items.flatMap { item -> [NSMenuItem] in
            if let child = item.submenu { return items(in: child) }
            return item.isSeparatorItem ? [] : [item]
        }
    }

    static func configure(_ menu: NSMenu, classic: Bool) {
        let alternate: NSEvent.ModifierFlags = [.command, .option, .shift]
        for item in items(in: menu) {
            switch item.action {
            case #selector(AppDelegate.penToolAction(_:)), #selector(AppDelegate.rectangleToolAction(_:)):
                let key = item.action == #selector(AppDelegate.penToolAction(_:)) ? "p" : "r"
                ShortcutKey(classic ? key : "", [.command, .option]).apply(to: item)
            case #selector(AppDelegate.toggleInspectorAction(_:)), #selector(MainWindowController.repeatScript(_:)):
                let key = item.action == #selector(AppDelegate.toggleInspectorAction(_:)) ? "p" : "r"
                ShortcutKey(classic ? "" : key, [.command, .option]).apply(to: item)
            case #selector(AppDelegate.showKerningSheet(_:)), #selector(AppDelegate.checkCompatibility(_:)):
                let shifted = (item.action == #selector(AppDelegate.showKerningSheet(_:))) == classic
                ShortcutKey("k", shifted ? alternate : [.command, .option]).apply(to: item)
            case #selector(AppDelegate.nextMasterByNumber(_:)):
                item.keyEquivalentModifierMask = classic ? [.command, .option] : [.command]
            case #selector(AppDelegate.showTabAction(_:)), #selector(AppDelegate.showFontViewAction(_:)):
                item.keyEquivalentModifierMask = classic ? [.command] : [.command, .option]
            case #selector(AppDelegate.correctAllMasters(_:)):
                item.keyEquivalentModifierMask = classic ? [.command, .control, .shift] : alternate
            case #selector(AppDelegate.reversePaths(_:)):
                item.keyEquivalent = classic ? "R" : "r"
                item.keyEquivalentModifierMask = classic ? alternate : [.command, .option, .control]
            case #selector(AppDelegate.tidyAllMasters(_:)):
                item.keyEquivalentModifierMask = classic ? [.command, .control, .shift] : alternate
            case #selector(AppDelegate.tidyUpPaths(_:)):
                item.keyEquivalentModifierMask = classic ? alternate : [.command, .shift]
            case #selector(AppDelegate.addComponentAllMasters(_:)):
                item.keyEquivalentModifierMask = classic ? [.command, .control, .shift] : alternate
            case #selector(AppDelegate.componentFromSelection(_:)):
                item.keyEquivalentModifierMask = classic ? alternate : [.command, .control, .shift]
            default: break
            }
        }
    }

    static func label(_ item: NSMenuItem) -> String { ShortcutKey(item).label }

    struct Row {
        let section: String
        let action: String
        let key: String
        let binding: ShortcutBindings.Action?
        let changed: Bool
        var isHeader: Bool { action.isEmpty }

        init(_ section: String, _ action: String, _ key: String,
             binding: ShortcutBindings.Action? = nil, changed: Bool = false) {
            self.section = section
            self.action = action
            self.key = key
            self.binding = binding
            self.changed = changed
        }
    }

    /// Accept the order used on the keyboard, in the manual or in a menu.
    static func query(_ text: String) -> String {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let modifiers = ["control": "⌃", "ctrl": "⌃", "option": "⌥", "alt": "⌥",
                         "shift": "⇧", "command": "⌘", "cmd": "⌘"]
        var input = raw.lowercased()
        for (name, symbol) in modifiers {
            input = input.replacingOccurrences(of: name + "+", with: symbol)
        }
        let order = "⌃⌥⇧⌘"
        let prefix = input.prefix { order.contains($0) }
        guard !prefix.isEmpty else { return raw }
        let key = input.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
        return order.filter { prefix.contains($0) } + key.uppercased()
    }

    static func rows(for bindings: ShortcutBindings) -> [Row] {
        let actions = bindings.actions.map { action in
            Row(action.section, action.title, bindings.current(action).label, binding: action,
                changed: bindings.overrides[action.id] != nil)
        }
        // Keep explanations for gestures and text input separate from
        // the shortcuts whose dispatch can actually be reassigned.
        var notes = [
            Row("Grade", "Selecionar vários glifos", "⌘ ou ⇧ + clique"),
            Row("Grade", "Abrir seleção em nova aba", "⌘ + duplo clique"),
            Row("Editor", "Selecionar temporariamente", "Segurar ⌘"),
            Row("Editor", "Prévia e arraste da tela", "Espaço"),
            Row("Editor", "Zoom no ponteiro", "⌥ + rolagem"),
            Row("Editor", "Zoom temporário se disponível no macOS", "⌘Espaço + clique"),
            Row("Editor", "Diminuir zoom temporário", "⌥⌘Espaço + clique"),
            Row("Editor", "Mover por 1, 10 ou 100 unidades", "Setas / ⇧ / ⌘"),
            Row("Editor", "Mover nó sem as alças", "⌥ + setas"),
            Row("Editor", "Preservar a direção da alça", "⌥ + setas"),
            Row("Editor", "Criar alças na reta", "⌥ + clique"),
            Row("Editor", "Selecionar contorno", "Duplo clique na linha"),
            Row("Editor", "Abrir contorno", "Caneta + clique no nó"),
            Row("Editor", "Fechar ou unir contornos", "Arrastar ponta até ponta"),
            Row("Editor", "Prévia da marca compatível", "Clicar na âncora"),
            Row("Texto", "Alternar texto e seleção", "Esc")
        ]
        for (selector, section, title, suffix) in [
            (#selector(AppDelegate.findGlyphsAction(_:)), "Grade", "Buscar na barra lateral", ""),
            (#selector(AppDelegate.deleteSelection(_:)), "Grade", "Excluir seleção", ""),
            (#selector(AppDelegate.selectAllNodes(_:)), "Editor", "Incluir âncoras e componentes", " duas vezes")
        ] {
            if let entry = actions.first(where: { $0.binding?.item?.action == selector }), !entry.key.isEmpty {
                notes.append(Row(section, title, entry.key + suffix, binding: entry.binding))
            }
        }
        return actions.filter { $0.binding?.item == nil } + notes + actions.filter { $0.binding?.item != nil }
    }
}
