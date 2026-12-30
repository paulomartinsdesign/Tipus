import Foundation

/// WOFF 1.0 (W3C Recommendation): the sfnt's tables, each zlib-compressed when
/// that makes it smaller, behind a WOFF header and table directory.
public enum WOFFWriter {
    public enum WOFFError: Error, LocalizedError {
        case notAnSfnt
        public var errorDescription: String? { "The data is not a TrueType/OpenType font." }
    }

    public static func woff(fromSfnt sfnt: Data, metadata: Data? = nil) throws -> Data {
        let font = [UInt8](sfnt)
        guard font.count >= 12 else { throw WOFFError.notAnSfnt }
        func u16(_ at: Int) -> Int { Int(font[at]) << 8 | Int(font[at + 1]) }
        func u32(_ at: Int) -> UInt32 { font[at..<at + 4].reduce(0) { $0 << 8 | UInt32($1) } }
        let numTables = u16(4)
        guard font.count >= 12 + numTables * 16 else { throw WOFFError.notAnSfnt }

        struct Entry { var tag: UInt32; var checksum: UInt32; var data: Data; var stored: Data }
        var entries: [Entry] = []
        for i in 0..<numTables {
            let r = 12 + i * 16
            let offset = Int(u32(r + 8)), length = Int(u32(r + 12))
            guard offset + length <= font.count else { throw WOFFError.notAnSfnt }
            let table = Data(font[offset..<offset + length])
            let compressed = (try? zlib(table)) ?? table
            entries.append(Entry(tag: u32(r), checksum: u32(r + 4), data: table,
                                 stored: compressed.count < table.count ? compressed : table))
        }
        entries.sort { $0.tag < $1.tag }

        func padded(_ n: Int) -> Int { (n + 3) & ~3 }
        let totalSfntSize = 12 + 16 * numTables + entries.reduce(0) { $0 + padded($1.data.count) }
        var offset = 44 + 20 * numTables
        var directory = Data(), body = Data()
        for entry in entries {
            directory.u32(entry.tag)
            directory.u32(UInt32(offset))
            directory.u32(UInt32(entry.stored.count))
            directory.u32(UInt32(entry.data.count))
            directory.u32(entry.checksum)
            body.append(entry.stored)
            let pad = padded(entry.stored.count) - entry.stored.count
            body.append(Data(repeating: 0, count: pad))
            offset += entry.stored.count + pad
        }
        if let metadata, metadata.isEmpty { throw WOFFMetadata.Invalid("bloco XML vazio.") }
        let compressedMetadata = try metadata.map(zlib) ?? Data()
        guard let length = UInt32(exactly: offset + compressedMetadata.count),
              let originalLength = UInt32(exactly: metadata?.count ?? 0) else {
            throw WOFFMetadata.Invalid("o arquivo excede o limite do contêiner WOFF.")
        }
        var out = Data()
        out.append(contentsOf: Array("wOFF".utf8))
        out.u32(u32(0))                  // flavor: the sfnt version
        out.u32(length)
        out.u16(UInt16(numTables))
        out.u16(0)                       // reserved
        out.u32(UInt32(totalSfntSize))
        out.u16(1)                       // font version: major.minor, informational
        out.u16(0)
        out.u32(metadata == nil ? 0 : UInt32(offset))
        out.u32(UInt32(compressedMetadata.count))
        out.u32(originalLength)
        out.u32(0); out.u32(0)             // no private data
        return out + directory + body + compressedMetadata
    }

    /// zlib stream (RFC 1950): header, raw DEFLATE, Adler-32.
    static func zlib(_ data: Data) throws -> Data {
        guard !data.isEmpty else { return data }
        let deflated = try (data as NSData).compressed(using: .zlib) as Data
        var a: UInt32 = 1, b: UInt32 = 0
        for byte in data {
            a = (a + UInt32(byte)) % 65521
            b = (b + a) % 65521
        }
        var out = Data([0x78, 0x9C])
        out.append(deflated)
        out.u32(b << 16 | a)
        return out
    }
}

/// File flavors an export writes for each font: the plain sfnt, WOFF, WOFF2.
public enum WebFlavor: String, CaseIterable, Sendable {
    case plain, woff, woff2, eot

    public var title: String {
        switch self {
        case .plain: return "Sem compressão"
        case .woff: return "WOFF"
        case .woff2: return "WOFF2"
        case .eot: return "EOT"
        }
    }
}

extension FontExport {
    /// Writes the requested flavors of each exported font next to it: WOFF and
    /// EOT natively, WOFF2 through fontTools (needs the `brotli` module). The plain
    /// file is removed unless `.plain` is asked for.
    static func applyFlavors(_ flavors: Set<WebFlavor>, to files: [URL], metadata: [URL: Data], python: URL?,
                             notes: inout [String]) throws -> [URL] {
        guard flavors != [.plain], !flavors.isEmpty else { return files }
        var out: [URL] = []
        for file in files {
            try ExportControl.current?.check()
            if flavors.contains(.plain) { out.append(file) }
            if flavors.contains(.woff) {
                let url = file.deletingPathExtension().appendingPathExtension("woff")
                try WOFFWriter.woff(fromSfnt: Data(contentsOf: file), metadata: metadata[file]).write(to: url, options: .atomic)
                out.append(url)
            }
            if flavors.contains(.eot) {
                let url = file.deletingPathExtension().appendingPathExtension("eot")
                try EOTWriter.eot(fromSfnt: Data(contentsOf: file)).write(to: url)
                out.append(url)
            }
            if flavors.contains(.woff2) {
                let url = file.deletingPathExtension().appendingPathExtension("woff2")
                if let python {
                    let xml = file.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".xml")
                    defer { if metadata[file] != nil { try? FileManager.default.removeItem(at: xml) } }
                    var args = [file.path, url.path]
                    if let data = metadata[file] {
                        try data.write(to: xml)
                        args.append(xml.path)
                    }
                    let script = """
                    import sys
                    from pathlib import Path
                    from fontTools.ttLib import TTFont
                    from fontTools.ttLib.woff2 import WOFF2FlavorData
                    with TTFont(sys.argv[1]) as font:
                        font.flavor = "woff2"
                        if len(sys.argv) > 3:
                            font.flavorData = WOFF2FlavorData()
                            font.flavorData.metaData = Path(sys.argv[3]).read_bytes()
                        font.save(sys.argv[2])
                    """
                    let result = try FontmakeExporter.run(python, ["-c", script] + args, in: nil)
                    if result.status == 0 {
                        out.append(url)
                    } else {
                        notes.append("Falha ao gerar WOFF2 para \(file.lastPathComponent). Verifique o módulo brotli do fontTools "
                            + "(pip install brotli). \(result.log.split(separator: "\n").last ?? "")")
                    }
                } else {
                    notes.append("Para gerar o WOFF2 de \(file.lastPathComponent), use Python com fontTools e brotli.")
                }
            }
            if !flavors.contains(.plain) { try? FileManager.default.removeItem(at: file) }
        }
        return out
    }
}
