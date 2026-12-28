import Foundation

/// Public name shared by the editor, scripting bridge, PDF export and Quick Look.
/// Preserve the old preference domain. A copy is imported once on upgrade.
public enum ProductIdentity {
    public static let name = "Tipus"
    public static let identifier = "org.tipus.editor"

    /// Older automation continues to work when a Tipus-specific setting is absent.
    public static func environment(_ source: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        let oldPrefix = "GLYPHSSTUDIO_"
        var result = source
        for (key, value) in source where key.hasPrefix(oldPrefix) {
            let modern = "TIPUS_" + key.dropFirst(oldPrefix.count)
            if result[modern] == nil { result[modern] = value }
        }
        return result
    }

    public static func migratePreferences(_ defaults: UserDefaults = .standard,
                                          from legacy: String = "com.glyphsclone.studio",
                                          to domain: String = identifier) {
        guard domain != legacy, let old = defaults.persistentDomain(forName: legacy) else { return }
        var current = defaults.persistentDomain(forName: domain) ?? [:]
        let migrated = "TipusMigratedPreferencesV1"
        guard current[migrated] == nil else { return }
        current.merge(old) { value, _ in value }
        current[migrated] = true
        defaults.setPersistentDomain(current, forName: domain)
    }

    public static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }
}
