import Foundation

/// The optional XML payload is distinct from the OpenType name and meta tables.
enum WOFFMetadata {
    static let parameter = "My Glyphs WOFF Metadata"

    struct Invalid: LocalizedError {
        let reason: String
        init(_ reason: String) { self.reason = reason }
        var errorDescription: String? { "Metadados WOFF: " + reason }
    }

    static func payloads(font: FontDocument, files: [URL], format: ExportFormat, backend: ExportBackend) throws -> [URL: Data] {
        // An explicit font-level XML document is shared by all its exports.
        if let raw = FontDocument.parameter(font.extra, parameter) {
            guard let text = raw.text else { throw Invalid("o parâmetro deve conter texto XML.") }
            let data = Data(text.utf8)
            try validate(data)
            return Dictionary(uniqueKeysWithValues: Set(files).map { ($0, data) })
        }
        func metadata(_ master: FontMaster) throws -> Data? {
            let info = UFOStash.get(master.extra, UFOStash.fontInfo) as? [String: Any] ?? [:]
            return try fromUFO(info)
        }
        if format == .variable || font.instances.contains(where: \.active) {
            guard let origin = font.originMaster, let data = try metadata(origin) else { return [:] }
            return Dictionary(uniqueKeysWithValues: Set(files).map { ($0, data) })
        }
        let sources = try font.masters.map(metadata)
        guard sources.contains(where: { $0 != nil }) else { return [:] }
        if Set(sources).count == 1, let data = sources[0] {
            return Dictionary(uniqueKeysWithValues: Set(files).map { ($0, data) })
        }
        var result: [URL: Data] = [:]
        if backend == .native, files.count == sources.count {
            for (file, data) in zip(files, sources) { result[file] = data }
        } else {
            let names = font.masters.map { master in
                let info = ExportInfo(font: font, master: master)
                return ExportInfo.postScriptName(family: info.familyName, style: info.styleName)
            }
            for file in files {
                let matches = names.indices.filter { names[$0] == file.deletingPathExtension().lastPathComponent }
                guard matches.count == 1 else { throw Invalid("não foi possível identificar o master de " + file.lastPathComponent) }
                result[file] = sources[matches[0]]
            }
        }
        return result
    }

    // Validate the envelope while retaining the original bytes, including whitespace and translations.
    static func validate(_ data: Data) throws {
        guard String(data: data, encoding: .utf8) != nil else { throw Invalid("o XML deve usar UTF-8.") }
        let parser = XMLParser(data: data)
        parser.externalEntityResolvingPolicy = .never
        guard parser.parse(), parser.parserError == nil else { throw Invalid("XML malformado.") }
        let document = try XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever, .nodePreserveWhitespace])
        guard document.rootElement()?.name == "metadata", document.rootElement()?.attribute(forName: "version")?.stringValue == "1.0"
        else { throw Invalid("a raiz esperada é <metadata version=\"1.0\">.") }
    }

    private typealias Record = [String: Any]

    private static func fromUFO(_ info: [String: Any]) throws -> Data? {
        let root = XMLElement(name: "metadata")
        root.addAttribute(XMLNode.attribute(withName: "version", stringValue: "1.0") as! XMLNode)
        func element(_ name: String, _ record: Record, attributes: [String], required: [String] = []) throws -> XMLElement {
            let node = XMLElement(name: name)
            for key in attributes {
                if let value = record[key] as? String {
                    let attribute = key == "language" ? "xml:lang" : key
                    node.addAttribute(XMLNode.attribute(withName: attribute, stringValue: value) as! XMLNode)
                } else if required.contains(key) || record[key] != nil {
                    throw Invalid("atributo inválido em \(name): \(key).")
                }
            }
            return node
        }
        func records(_ record: Record, _ key: String, optional: Bool = false) throws -> [Record] {
            if optional && record[key] == nil { return [] }
            guard let values = record[key] as? [Record], optional || !values.isEmpty else {
                throw Invalid("lista inválida em " + key + ".")
            }
            return values
        }
        func addText(_ records: [Record], named tag: String, to parent: XMLElement) throws {
            for item in records {
                let child = try element(tag, item, attributes: ["language", "dir", "class"])
                guard let text = item["text"] as? String else { throw Invalid("falta o texto de " + tag + ".") }
                // UFO text can contain WOFF inline markup. Preserve markup as XML and plain text as characters.
                if tag == "text", text.range(of: #"<(?:div|span)(?=[\s/>])"#, options: .regularExpression) != nil {
                    let wrapped = Data(("<text>" + text + "</text>").utf8)
                    let parser = XMLParser(data: wrapped)
                    parser.externalEntityResolvingPolicy = .never
                    guard parser.parse(), parser.parserError == nil else { throw Invalid("marcação inválida em text.") }
                    let fragment = try XMLDocument(data: wrapped, options: [.nodeLoadExternalEntitiesNever, .nodePreserveWhitespace])
                    for node in fragment.rootElement()?.children ?? [] {
                        node.detach()
                        child.addChild(node)
                    }
                } else { child.stringValue = text }
                parent.addChild(child)
            }
        }
        for (suffix, tag) in [("UniqueID","uniqueid"), ("Vendor","vendor"), ("Credits","credits"),
                              ("Description","description"), ("License","license"), ("Copyright","copyright"),
                              ("Trademark","trademark"), ("Licensee","licensee")] {
            guard let value = info["woffMetadata" + suffix] else { continue }
            guard let item = value as? Record else { throw Invalid("registro inválido em " + tag + ".") }
            let node: XMLElement
            switch tag {
            case "uniqueid": node = try element(tag, item, attributes: ["id"], required: ["id"])
            case "vendor", "licensee":
                node = try element(tag, item, attributes: ["name", "url", "dir", "class"], required: ["name"])
            case "credits":
                node = XMLElement(name: tag)
                for credit in try records(item, "credits") {
                    node.addChild(try element("credit", credit, attributes: ["name", "url", "role", "dir", "class"], required: ["name"]))
                }
            default:
                node = try element(tag, item, attributes: ["url", "id"])
                try addText(records(item, "text", optional: tag == "license"), named: "text", to: node)
            }
            root.addChild(node)
        }
        if info["woffMetadataExtensions"] != nil {
            for record in try records(info, "woffMetadataExtensions") {
                let ext = try element("extension", record, attributes: ["id"])
                try addText(records(record, "names", optional: true), named: "name", to: ext)
                for item in try records(record, "items") {
                    let node = try element("item", item, attributes: ["id"])
                    try addText(records(item, "names"), named: "name", to: node)
                    try addText(records(item, "values"), named: "value", to: node)
                    ext.addChild(node)
                }
                root.addChild(ext)
            }
        }
        guard root.childCount > 0 else { return nil }
        let document = XMLDocument(rootElement: root)
        document.version = "1.0"
        document.characterEncoding = "UTF-8"
        return document.xmlData
    }
}
