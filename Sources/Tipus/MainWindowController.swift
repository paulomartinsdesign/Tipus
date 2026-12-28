import AppKit
import UniformTypeIdentifiers
import TipusCore

final class MainWindowController: NSWindowController {

    let session: FontSession
    var editor: EditorView!

    enum Mode { case font, edit }

    var rootView: NSView!
    var topBar: NSView!
    var sidebar: SidebarView!
    var overview: FontOverviewView!
    var inspector: InspectorView!
    var editContainer: EditContainerView!
    var centerHost: NSView!
    var sidebarSeparator: HairlineView!
    var inspectorSeparator: HairlineView!
    var sidebarWidth: NSLayoutConstraint!
    var inspectorWidth: NSLayoutConstraint!
    var sidebarSeparatorWidth: NSLayoutConstraint!
    var inspectorSeparatorWidth: NSLayoutConstraint!

    var fontTab: ToolbarTabButton!
    var editTab: ToolbarTabButton?
    var tabStack: NSStackView!
    var documentTitle: NSTextField!
    var documentFamily: NSTextField!
    var toolsStack: NSStackView!
    var viewModeControl: NSSegmentedControl!
    var sidebarToggle: HoverIconButton!
    var inspectorToggle: HoverIconButton!
    var infoButton: HoverIconButton!
    var metricsButton: HoverIconButton!
    var toolButtons: [EditorView.Tool: HoverIconButton] = [:]

    var mode: Mode = .font
    var fontViewMode: FontOverviewView.Mode = .grid
    var openedGlyphIndex: Int?
    /// Edit View tabs: each holds a text ("/h" for a single glyph, or a
    /// string such as the file's DisplayStrings); one is active.
    var editTexts: [String] = []
    var selectedEditText: Int?
    /// Texts of closed tabs, the last closed at the end (Reopen Last Closed Tab).
    var closedEditTexts: [String] = []
    var glyphSearchSheet: GlyphSearchSheet?
    var glyphPreview: NSPanel?
    var textPreview: TextPreviewWindowController?
    var lastFilter: LayerFilter?
    var lastFilterTitle: String?
    var lastScript: (code: String, title: String)?
    var scriptCancellation: ScriptCancellation?
    var runningScript: Bool { scriptCancellation != nil }
    var sampleStringsSheet: SampleStringsSheet?
    var filter = GlyphFilter()
    var sidebarVisible = true
    var inspectorVisible = true
    var lastStructureSignature = ""
    var recovery = RecoveryStore()
    var savedRevision: DocumentRevision?
    var fileURL: URL? {
        didSet { savedRevision = fileURL.map(DocumentRevision.init) }
    }
    var legacySourceURL: URL?
    var glyphs2Source: Glyphs2Source?
    var documentTabs = DocumentTabs()
    var fontInfoSheet: FontInfoSheet?
    var welcomeController: WelcomeWindowController?
    var newProjectSheet: NewProjectSheet?
    var kerningWindow: KerningWindowController?
    var featuresSheet: FeaturesSheet?

    init(session: FontSession) {
        self.session = session

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = ProductIdentity.name
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.backgroundColor = UI.toolbarBackground
        window.minSize = NSSize(width: 1060, height: 700)
        window.tabbingMode = .disallowed
        window.isMovableByWindowBackground = false
        window.setFrameAutosaveName("GlyphsStudio.MainWindow.v2")
        window.center()

        super.init(window: window)
        window.delegate = self
        buildInterface()
        NotificationCenter.default.addObserver(self, selector: #selector(reloadLayerPlugins),
                                               name: PluginManagerPanel.pluginsChanged, object: nil)
        selectDefaultGlyph()

        editor.pluginTool.onError = { [weak self] message in self?.showError(message) }
        editor.onToolChanged = { [weak self] _ in
            guard let self else { return }
            self.updateToolButtons()
            self.editContainer.update(font: self.session.font, session: self.session)
        }
        session.onChange = { [weak self] in self?.sessionChanged() }

        lastStructureSignature = structureSignature()
        refreshLists()
        updateChrome()

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.editor.fitToView()
            if self.mode == .font, !(self.window?.firstResponder is NSTextView) { self.window?.makeFirstResponder(self.overview) }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

// MARK: - Background views

final class RootBackgroundView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        UI.contentBackground.setFill()
        bounds.fill()
    }
}

final class WindowDragBar: NSView {
    override func draw(_ dirtyRect: NSRect) {
        UI.toolbarBackground.setFill()
        bounds.fill()
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        let startMouse = NSEvent.mouseLocation
        let startOrigin = window.frame.origin
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if next.type == .leftMouseUp { break }
            let current = NSEvent.mouseLocation
            window.setFrameOrigin(NSPoint(x: startOrigin.x + current.x - startMouse.x,
                                          y: startOrigin.y + current.y - startMouse.y))
        }
    }
}
