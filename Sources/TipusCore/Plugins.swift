import Foundation

/// A script in the Scripts folder or a plugin bundle (`Name.gsplugin/` with
/// `plugin.json`: `{"name", "type": "general" | "filter" | "reporter" | "tool", "script", "menuTitle",
/// "version", "description", "author"}`).
public struct ScriptItem: Hashable, Sendable {
    public enum Kind: String, Sendable { case script, general, filter, reporter, tool }
    public var title: String
    public var kind: Kind
    public var script: URL
    /// Subfolders of the Scripts folder, for submenus.
    public var group: [String]
}

public enum PluginLoader {
    public static var supportFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(ProductIdentity.name)
    }

    /// Keep existing installations in place. A new directory wins per category.
    public static func directory(for kind: ExtensionDirectory, in base: URL = supportFolder) -> URL {
        let preferred = base.appendingPathComponent(kind.rawValue)
        let previous = base.deletingLastPathComponent().appendingPathComponent("GlyphsStudio")
            .appendingPathComponent(kind.rawValue)
        var directory: ObjCBool = false
        if !FileManager.default.fileExists(atPath: preferred.path),
           FileManager.default.fileExists(atPath: previous.path, isDirectory: &directory), directory.boolValue {
            return previous
        }
        return preferred
    }

    public enum ExtensionDirectory: String { case scripts = "Scripts", plugins = "Plugins" }

    /// `.py` files under `folder`, titled by their `#MenuTitle:` comment.
    public static func scripts(in folder: URL) -> [ScriptItem] {
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil,
                                                          options: [.skipsHiddenFiles]) else { return [] }
        let base = folder.standardizedFileURL.pathComponents.count
        return (walker.allObjects as? [URL] ?? []).filter { $0.pathExtension == "py" && !$0.path.contains(".gsplugin/") }
            .compactMap { url in
                guard let code = try? String(contentsOf: url, encoding: .utf8) else { return nil }
                let parts = url.standardizedFileURL.pathComponents
                return ScriptItem(title: ScriptRunner.menuTitle(of: code, fallback: url.deletingPathExtension().lastPathComponent),
                                  kind: .script, script: url, group: Array(parts[base..<(parts.count - 1)]))
            }
            .sorted { ($0.group.joined(separator: "/"), $0.title) < ($1.group.joined(separator: "/"), $1.title) }
    }

    /// Enabled plugin bundles directly in `folder`, as menu entries.
    /// `disabled`: bundle file names (`Name.gsplugin`) left out.
    public static func plugins(in folder: URL, disabled: Set<String> = []) -> [ScriptItem] {
        installed(in: folder).filter { !disabled.contains($0.bundle.lastPathComponent) }.map(\.item)
    }

    /// Every valid plugin bundle directly in `folder`, sorted by title.
    public static func installed(in folder: URL) -> [PluginInfo] {
        let bundles = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return bundles.filter { $0.pathExtension == "gsplugin" }.compactMap(PluginInfo.init(bundle:))
            .sorted { $0.item.title.localizedStandardCompare($1.item.title) == .orderedAscending }
    }

    public enum InstallError: Error, LocalizedError {
        case notAPlugin(String)

        public var errorDescription: String? {
            switch self {
            case .notAPlugin(let name):
                return "\(name) não é um plugin: falta o plugin.json ou o script que ele indica."
            }
        }
    }

    /// Copies a plugin bundle into `folder`, replacing an installed copy with
    /// the same name. Returns the installed bundle.
    @discardableResult
    public static func install(_ bundle: URL, into folder: URL) throws -> URL {
        guard PluginInfo(bundle: bundle) != nil else { throw InstallError.notAPlugin(bundle.lastPathComponent) }
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent(bundle.lastPathComponent)
        guard target.standardizedFileURL != bundle.standardizedFileURL else { return target }
        try StagedOutput.run(in: folder, names: [bundle.lastPathComponent]) { stage in
            let copy = stage.appendingPathComponent(bundle.lastPathComponent)
            try fm.copyItem(at: bundle, to: copy)
            guard PluginInfo(bundle: copy) != nil else { throw InstallError.notAPlugin(bundle.lastPathComponent) }
        }
        return target
    }
}

/// A plugin bundle and what its `plugin.json` says about it.
public struct PluginInfo: Hashable, Sendable {
    public var bundle: URL
    public var item: ScriptItem
    public var name: String
    public var version: String?
    public var summary: String?
    public var author: String?

    public init?(bundle: URL) {
        guard bundle.pathExtension == "gsplugin", !StagedOutput.linked(bundle),
              !StagedOutput.linked(bundle.appendingPathComponent("plugin.json")),
              let data = try? Data(contentsOf: bundle.appendingPathComponent("plugin.json")),
              let info = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let relative = info["script"] as? String ?? "plugin.py"
        var script = bundle
        for component in relative.components(separatedBy: "/") {
            guard StagedOutput.isLeaf(component) else { return nil }
            script.appendPathComponent(component)
            guard !StagedOutput.linked(script) else { return nil }
        }
        guard (try? script.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return nil }
        self.bundle = bundle
        name = info["name"] as? String ?? bundle.deletingPathExtension().lastPathComponent
        item = ScriptItem(title: info["menuTitle"] as? String ?? name,
                          kind: ScriptItem.Kind(rawValue: info["type"] as? String ?? "general") ?? .general,
                          script: script, group: [])
        version = (info["version"]).map { "\($0)" }
        summary = info["description"] as? String
        author = info["author"] as? String
    }
}
