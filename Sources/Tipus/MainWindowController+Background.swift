import AppKit
import TipusCore

/// Background commands (Handbook, Background).
extension MainWindowController {

    /// ⌘B: the editing tools switch between the layer and its background.
    @objc func toggleEditBackgroundAction(_ sender: Any?) {
        guard mode == .edit, session.currentForegroundLayer != nil else { return NSSound.beep() }
        session.editingBackground.toggle()
        editor.needsDisplay = true
    }

    /// ⌘⇧B: shows the background behind the layer (and the layer behind the background).
    @objc func toggleShowBackgroundAction(_ sender: Any?) {
        editor.showBackground.toggle()
    }

    @objc func toggleReferenceImage(_ sender: Any?) {
        editor.showReferenceImage.toggle()
    }

    /// Paths with a selected node, nil when nothing is selected (everything).
    private var selectedPathIndices: [Int]? {
        session.selection.isEmpty ? nil : Set(session.selection.map(\.path)).sorted()
    }

    /// ⌘J: the background becomes the selection (everything without one).
    /// While editing the background it goes the other way: the layer becomes
    /// the background's selection.
    @objc func selectionToBackgroundAction(_ sender: Any?) { selectionToBackground(add: false) }

    /// ⌥⌘J: adds the selection to the background.
    @objc func addSelectionToBackgroundAction(_ sender: Any?) { selectionToBackground(add: true) }

    private func selectionToBackground(add: Bool) {
        let paths = selectedPathIndices
        let reverse = session.editingBackground
        mutateForeground { layer in
            if reverse { layer.swapWithBackground() }
            layer.selectionToBackground(paths: paths, add: add)
            if reverse { layer.swapWithBackground() }
        }
    }

    /// ⌃⌘J: the layer and its background change places.
    @objc func swapWithBackgroundAction(_ sender: Any?) {
        mutateForeground { $0.swapWithBackground() }
    }

    /// Empties the background of the current layer.
    @objc func clearBackgroundAction(_ sender: Any?) {
        mutateForeground { $0.clearBackground() }
    }

    /// Changes the current layer itself, also while the background is being edited.
    private func mutateForeground(_ body: @escaping (inout Layer) -> Void) {
        guard session.currentForegroundLayer != nil else { return NSSound.beep() }
        let editingBackground = session.editingBackground
        if editingBackground { session.editingBackground = false }
        session.mutateCurrentLayer(body)
        if editingBackground { session.editingBackground = true }
    }
}
