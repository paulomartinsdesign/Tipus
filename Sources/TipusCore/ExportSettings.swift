import Foundation

/// What an export is set up to do, chosen before the destination (as in
/// Glyphs' export dialog): format, backend, Python and an optional fixed
/// destination folder that skips the folder prompt.
public struct ExportSettings: Equatable, Sendable {
    public var format: ExportFormat
    /// nil: fontmake when available, else the native TrueType writer.
    public var backend: ExportBackend?
    /// A Python with fontmake, or nil to search for one.
    public var python: String?
    /// When set, exports go straight there.
    public var destination: URL?
    /// Files written per font (plain, WOFF, WOFF2).
    public var flavors: Set<WebFlavor>
    /// Remove Overlap and Autohint.
    public var options: ExportOptions

    public init(format: ExportFormat = .ttf, backend: ExportBackend? = nil, python: String? = nil, destination: URL? = nil,
                flavors: Set<WebFlavor> = [.plain], options: ExportOptions = ExportOptions()) {
        self.options = options
        self.format = format
        self.backend = backend
        self.python = python
        self.destination = destination
        self.flavors = flavors
    }

    /// Why these settings cannot export, before anything runs (nil when they can).
    public var problem: String? {
        if backend == .native && format == .variable { return FontExportError.nativeOnlyTTF(format).localizedDescription }
        if flavors.isEmpty { return "Escolha ao menos um tipo de arquivo (sem compressão, WOFF ou WOFF2)." }
        if let destination {
            var isDirectory: ObjCBool = false
            if !FileManager.default.fileExists(atPath: destination.path, isDirectory: &isDirectory) || !isDirectory.boolValue {
                return "A pasta de destino \(destination.path) não existe mais. Escolha outra ou desmarque o destino fixo."
            }
        }
        return nil
    }

    /// Settings as stored in preferences (keys and plain values).
    public var stored: [String: String] {
        var d = ["format": format.rawValue, "backend": backend?.rawValue ?? "auto"]
        if let python { d["python"] = python }
        if let destination { d["destination"] = destination.path }
        d["flavors"] = WebFlavor.allCases.filter(flavors.contains).map(\.rawValue).joined(separator: ",")
        d["removeOverlap"] = options.removeOverlap ? "1" : "0"
        d["autohint"] = options.autohint ? "1" : "0"
        return d
    }

    public init(stored d: [String: String]) {
        format = d["format"].flatMap(ExportFormat.init(rawValue:)) ?? .ttf
        backend = d["backend"].flatMap(ExportBackend.init(rawValue:))
        python = d["python"].flatMap { $0.isEmpty ? nil : $0 }
        destination = d["destination"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
        let stored = Set((d["flavors"] ?? "").split(separator: ",").compactMap { WebFlavor(rawValue: String($0)) })
        flavors = stored.isEmpty ? [.plain] : stored
        options = ExportOptions(removeOverlap: d["removeOverlap"] != "0", autohint: d["autohint"] == "1")
    }
}
