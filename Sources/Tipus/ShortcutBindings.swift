import AppKit

/// Canonical form shared by AppKit's menu items, the recorder and the canvas.
struct ShortcutKey: Hashable, Codable {
    static let modifiers: NSEvent.ModifierFlags = [.control, .option, .shift, .command]
    static let none = ShortcutKey("")
    let key: String
    private let bits: UInt
    var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: bits) }

    init(_ key: String, _ flags: NSEvent.ModifierFlags = []) {
        self.key = key.lowercased()
        bits = key.isEmpty ? 0 : flags.intersection(Self.modifiers).rawValue
    }

    init(_ item: NSMenuItem) { self.init(item.keyEquivalent, item.keyEquivalentModifierMask) }

    init(_ event: NSEvent) {
        let special: [UInt16: String] = [36: "\r", 76: "\r", 48: "\t", 49: " ", 51: "\u{8}",
            53: "\u{1b}", 115: "\u{f729}", 119: "\u{f72b}", 117: "\u{f728}", 123: "\u{f702}",
            124: "\u{f703}", 125: "\u{f701}", 126: "\u{f700}"]
        var key = special[event.keyCode] ?? event.charactersIgnoringModifiers ?? ""
        if special[event.keyCode] == nil, event.modifierFlags.contains(.shift),
           key.first?.isLetter == false, let plain = event.characters(byApplyingModifiers: []), !plain.isEmpty {
            key = plain
        }
        self.init(key, event.modifierFlags)
    }

    var label: String {
        let symbols = ["\t": "Tab", "\r": "Return", "\u{8}": "⌫", "\u{1b}": "Esc", " ": "Espaço",
                       "\u{f700}": "↑", "\u{f701}": "↓", "\u{f702}": "←", "\u{f703}": "→",
                       "\u{f729}": "Home", "\u{f72b}": "End", "\u{f728}": "⌦", "\u{f72c}": "Page Up", "\u{f72d}": "Page Down"]
        var name = symbols[key] ?? key.uppercased()
        if let n = functionNumber { name = "F\(n)" }
        return (flags.contains(.control) ? "⌃" : "") + (flags.contains(.option) ? "⌥" : "")
            + (flags.contains(.shift) ? "⇧" : "") + (flags.contains(.command) ? "⌘" : "") + name
    }

    var functionNumber: Int? {
        guard let scalar = key.unicodeScalars.first, (0xf704...0xf717).contains(scalar.value) else { return nil }
        return Int(scalar.value) - 0xf703
    }

    func apply(to item: NSMenuItem) {
        // Case matters to AppKit, including when Shift is also in the mask.
        item.keyEquivalent = flags.contains(.shift) ? key.uppercased() : key
        item.keyEquivalentModifierMask = flags
    }
}

enum CanvasCommand: String, CaseIterable {
    case select, pen, knife, shape, alternateShape, rotate, scale, measure, hand, zoom, text
    case alternateSelection, eraser, alternateCutter, pencil, pixel, alternatePencil, alternatePixel
    case annotation, superTool, instructor
    case next, previous, smooth, previousGlyph, nextGlyph, previousVisible, nextVisible
    case line, curve, quadratic, offcurve
    case renameAnchor, lockGuide, globalGuide, openComponent, alignComponent, flipCornerX, flipCornerY, scaleCorner
    case fit1, fit2, fit3, fit4, fit5, fit6, fit7, fit8

    var info: (String, ShortcutKey) {
        switch self {
        case .select: return ("Selecionar com a seta", .init("v"))
        case .pen: return ("Caneta", .init("p"))
        case .alternateSelection: return ("Alternar modos de seleção", .init("v", .shift))
        case .knife: return ("Estilete", .none)
        case .eraser: return ("Borracha ou estilete", .init("e"))
        case .alternateCutter: return ("Alternar borracha e estilete", .init("e", .shift))
        case .pencil: return ("Lápis", .init("b"))
        case .pixel: return ("Pixel", .init("x"))
        case .alternatePencil: return ("Alternar lápis e pixel", .init("b", .shift))
        case .alternatePixel: return ("Alternar pixel e lápis", .init("x", .shift))
        case .annotation: return ("Anotações", .init("a"))
        case .superTool: return ("SuperTool", .init("u"))
        case .instructor: return ("TrueType Instructor", .init("i"))
        case .shape: return ("Última forma usada", .init("f"))
        case .alternateShape: return ("Alternar retângulo e elipse", .init("f", .shift))
        case .rotate: return ("Girar", .init("r"))
        case .scale: return ("Redimensionar", .init("s"))
        case .measure: return ("Medir", .init("l"))
        case .hand: return ("Mão", .init("h"))
        case .zoom: return ("Zoom", .init("z"))
        case .text: return ("Escrever no editor", .init("t"))
        case .next: return ("Próximo ponto ou alça", .init("\t"))
        case .previous: return ("Ponto ou alça anterior", .init("\t", .shift))
        case .smooth: return ("Alternar canto e nó suave", .init("\r"))
        case .previousGlyph: return ("Glifo anterior", .init("\u{f729}"))
        case .nextGlyph: return ("Próximo glifo", .init("\u{f72b}"))
        case .previousVisible: return ("Glifo visível anterior", .init("\u{f729}", .shift))
        case .nextVisible: return ("Próximo glifo visível", .init("\u{f72b}", .shift))
        case .line: return ("Nó de linha", .init("1"))
        case .curve: return ("Nó de curva", .init("2"))
        case .quadratic: return ("Nó quadrático", .init("3"))
        case .offcurve: return ("Nó fora da curva", .init("4"))
        case .renameAnchor: return ("Renomear âncora selecionada", .none)
        case .lockGuide: return ("Bloquear ou desbloquear guia", .none)
        case .globalGuide: return ("Tornar guia global", .none)
        case .openComponent: return ("Abrir glifo do componente", .none)
        case .alignComponent: return ("Alternar alinhamento automático do componente", .none)
        case .flipCornerX: return ("Espelhar corner na horizontal", .none)
        case .flipCornerY: return ("Espelhar corner na vertical", .none)
        case .scaleCorner: return ("Escala do corner…", .none)
        case .fit1, .fit2, .fit3, .fit4, .fit5, .fit6, .fit7, .fit8:
            let digit = String(rawValue.suffix(1))
            return ("Ajustar curva · \(digit)", .init(digit, [.control, .option]))
        }
    }

    static let original = Dictionary(uniqueKeysWithValues: allCases.filter { $0.info.1 != .none }.map { ($0.info.1, $0) })
}

/// Keep the original operation independent of the keys chosen by the user.
/// A vertical run uses Up/Down for its original Left/Right equivalents.
struct TextAdjustment {
    let id: String
    let title: String
    let original: ShortcutKey
    let delta: Double

    static let all: [TextAdjustment] = {
        let operations: [(String, String, NSEvent.ModifierFlags)] = [
            ("left", "Margem esquerda", .control), ("right", "Margem direita", .command),
            ("move", "Deslocar desenho", [.control, .command]),
            ("kernLeft", "Kerning à esquerda", [.control, .option]),
            ("kernRight", "Kerning à direita", [.command, .option])
        ]
        var result: [TextAdjustment] = []
        for (name, label, flags) in operations {
            for step in [-1, 1, -10, 10] {
                let mask = abs(step) == 10 ? flags.union(.shift) : flags
                let key = ShortcutKey(step > 0 ? "\u{f703}" : "\u{f702}", mask)
                let value = name == "left" ? -step : step
                let title = "\(label) · \(value > 0 ? "+" : "")\(value)"
                result.append(TextAdjustment(id: "text.\(name).\(step)", title: title, original: key, delta: Double(step)))
            }
        }
        return result
    }()
    static let defaults = Dictionary(uniqueKeysWithValues: all.map { ($0.original, $0) })
}

/// Snapshot the static menu before AppKit adds window titles and scripts.
/// The two profiles share actions, but each owns its own set of overrides.
final class ShortcutBindings {
    struct Action {
        let id: String
        let section: String
        let title: String
        let item: NSMenuItem?
        let command: CanvasCommand?
        let modern: ShortcutKey
        let classic: ShortcutKey
        var adjustment: TextAdjustment? = nil
    }

    static let renameID = "grid.rename"
    private let preferences: UserDefaults
    private(set) var classic: Bool
    private(set) var actions: [Action] = []
    private(set) var overrides: [String: ShortcutKey] = [:]
    private(set) var canvas = CanvasCommand.original
    private(set) var text = TextAdjustment.defaults
    private(set) var rename = ShortcutKey("\r")
    private(set) var openSelection = ShortcutKey("\u{f701}", .command)
    var didApply: (() -> Void)?
    private var preferenceKey: String { classic ? "ShortcutOverridesClassic.v1" : "ShortcutOverridesModern.v1" }

    init(menu: NSMenu, preferences: UserDefaults = .standard) {
        self.preferences = preferences
        classic = preferences.bool(forKey: KeyboardShortcuts.classicKey)
        actions.append(Action(id: Self.renameID, section: "Grade", title: "Renomear o glifo", item: nil,
                              command: nil, modern: rename, classic: rename))
        for command in CanvasCommand.allCases {
            let (title, key) = command.info
            actions.append(Action(id: "canvas." + command.rawValue, section: "Editor", title: title,
                                  item: nil, command: command, modern: key, classic: key))
        }
        for adjustment in TextAdjustment.all {
            actions.append(Action(id: adjustment.id, section: "Texto", title: adjustment.title, item: nil,
                                  command: nil, modern: adjustment.original, classic: adjustment.original, adjustment: adjustment))
        }
        let items = KeyboardShortcuts.items(in: menu).filter { $0.action != nil }
        KeyboardShortcuts.configure(menu, classic: true)
        let oldKeys = items.map(ShortcutKey.init)
        KeyboardShortcuts.configure(menu, classic: false)
        for (item, old) in zip(items, oldKeys) {
            guard let selector = item.action, let section = item.menu?.title else { continue }
            let key = ShortcutKey(item)
            var id = "menu.\(NSStringFromSelector(selector)).\(item.tag)"
            // Aliases share a selector. TrueType choices use a represented object.
            if item.isHidden { id += ".alias." + key.label }
            if item.representedObject != nil { id += ".\(section).\(item.title)" }
            let title = item.title + (item.isHidden ? " (alternativo)" : "")
            actions.append(Action(id: id, section: section, title: title, item: item,
                                  command: nil, modern: key, classic: old))
        }
        load()
    }

    func useProfile(classic: Bool) {
        self.classic = classic
        preferences.set(classic, forKey: KeyboardShortcuts.classicKey)
        load()
    }

    func original(_ action: Action) -> ShortcutKey { classic ? action.classic : action.modern }
    func current(_ action: Action) -> ShortcutKey { overrides[action.id] ?? original(action) }

    private func load() {
        let data = preferences.data(forKey: preferenceKey) ?? Data()
        let saved = (try? JSONDecoder().decode([String: ShortcutKey].self, from: data)) ?? [:]
        overrides.removeAll()
        for action in actions {
            if let key = saved[action.id], key != original(action), invalidReason(key, for: action) == nil {
                overrides[action.id] = key
            }
        }
        // Resolve stale overrides after a menu change. Whole maps are loaded
        // together so a key explicitly freed by another action stays available.
        while let conflict = actions.first(where: { overrides[$0.id] != nil && owner(of: current($0), except: $0) != nil }) {
            // A newly introduced default must not silently replace a
            // user shortcut saved by an earlier version.
            if let other = owner(of: current(conflict), except: conflict), overrides[other.id] == nil,
               other.item != nil || other.command != nil {
                overrides[other.id] = ShortcutKey.none
            } else {
                overrides.removeValue(forKey: conflict.id)
            }
        }
        apply()
    }

    private func invalidReason(_ key: ShortcutKey, for action: Action) -> String? {
        if key == .none || key == original(action) { return nil }
        guard key.key.count == 1, key == ShortcutKey(key.key, key.flags) else { return "Tecla inválida." }
        if key.key == " " || (["\u{8}", "\u{f728}", "\u{1b}"].contains(key.key) && key.flags.isEmpty) ||
            ["\u{f700}", "\u{f701}", "\u{f702}", "\u{f703}"].contains(key.key) {
            return "Essa tecla é reservada para navegação ou edição."
        }
        if action.item != nil || action.adjustment != nil, key.functionNumber == nil, key.flags.isDisjoint(with: [.command, .control]) {
            return "Para comandos de menu ou texto, use ⌘ ou ⌃ com a tecla ou escolha uma tecla de função."
        }
        return nil
    }

    private func owner(of key: ShortcutKey, except action: Action) -> Action? {
        guard key != .none else { return nil }
        return actions.first { other in
            guard other.id != action.id, current(other) == key else { return false }
            // Return, for example, can be used independently in grid and canvas.
            return other.item != nil || action.item != nil || other.section == action.section
        }
    }

    /// Return an explanation without changing the old shortcut on failure.
    func set(_ key: ShortcutKey, for action: Action) -> String? {
        if let conflict = owner(of: key, except: action) {
            return "\(key.label) já está em uso em “\(conflict.title)” (\(conflict.section))."
        }
        if let message = invalidReason(key, for: action) { return message }
        overrides[action.id] = key == original(action) ? nil : key
        save()
        return nil
    }

    func reset() {
        overrides.removeAll()
        save()
    }

    private func save() {
        if overrides.isEmpty { preferences.removeObject(forKey: preferenceKey) }
        else if let data = try? JSONEncoder().encode(overrides) { preferences.set(data, forKey: preferenceKey) }
        apply()
    }

    private func apply() {
        canvas.removeAll()
        text.removeAll()
        for action in actions {
            let key = current(action)
            if let item = action.item {
                key.apply(to: item)
                if item.action == #selector(AppDelegate.openSelectedGlyphs(_:)) { openSelection = key }
            } else if let command = action.command {
                if key != .none { canvas[key] = command }
            } else if let adjustment = action.adjustment {
                if key != .none { text[key] = adjustment }
            } else if action.id == Self.renameID { rename = key }
        }
        didApply?()
    }
}
