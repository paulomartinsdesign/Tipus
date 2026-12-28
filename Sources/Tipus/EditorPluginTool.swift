import AppKit
import TipusCore

/// Serialize gestures for an active tool. Each gesture reads the previous result.
@MainActor
final class EditorPluginTool {
    var item: ScriptItem? {
        didSet { activation = UUID(); startTarget = nil }
    }
    var onError: ((String) -> Void)?
    private var activation = UUID()
    private var previous: Task<Void, Never>?
    private var python: URL?
    private var startTarget: Target?

    private struct Target: Equatable {
        let activation: UUID
        let document: UUID
        let glyph: String
        let layerID: String
        let background: Bool
    }

    private func target(in editor: EditorView) -> Target? {
        let session = editor.session
        guard editor.tool == .plugin, !editor.isHiddenOrHasHiddenAncestor, item != nil,
              let name = session.currentGlyph?.name, let layer = session.currentLayer else { return nil }
        return Target(activation: activation, document: session.editingContextID, glyph: name,
                      layerID: layer.layerId, background: session.editingBackground)
    }

    func begin(in editor: EditorView) { startTarget = target(in: editor) }

    func finish(in editor: EditorView, from start: CGPoint, to end: CGPoint, flags: NSEvent.ModifierFlags) {
        let expected = startTarget
        startTarget = nil
        guard let expected, expected == target(in: editor), let script = item?.script else { return }
        let keys: [(NSEvent.ModifierFlags, String)] = [(.shift, "shift"), (.option, "option"), (.control, "control"), (.command, "command")]
        let gesture = ToolGesture(start: start, end: end, modifiers: keys.compactMap { flags.contains($0.0) ? $0.1 : nil })
        previous = Task { [weak self, weak editor, previous] in
            await previous?.value
            guard let self, let editor, self.target(in: editor) == expected,
                  let before = editor.session.currentLayer else { return }
            let knownPython = self.python
            do {
                let (python, edited) = try await Task.detached(priority: .userInitiated) {
                    guard let python = knownPython ?? ScriptRunner.findPython() else {
                        throw NSError(domain: "Tipus.Tool", code: 2, userInfo: [NSLocalizedDescriptionKey: "Nenhum Python 3 encontrado."])
                    }
                    let layer = try ToolPluginRunner.editedLayer(script: script, glyph: expected.glyph,
                                                                 layer: before, gesture: gesture, python: python)
                    return (python, layer)
                }.value
                self.python = python
                guard self.target(in: editor) == expected else { return }
                guard editor.session.currentLayer == before else {
                    self.onError?("A camada mudou durante o gesto. Repita a operação na camada atual.")
                    return
                }
                if edited != before { editor.session.mutateCurrentLayer { $0 = edited } }
            } catch {
                if self.target(in: editor) == expected { self.onError?(error.localizedDescription) }
            }
        }
    }
}
