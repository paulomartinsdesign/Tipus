import Foundation

/// A bare numeric token from an OpenStep plist, kept as written ("106", "-10",
/// "0.5"), so that numbers and quoted strings stay apart on save.
public struct PlistNumber: Hashable, Sendable {
    public var text: String
    public var doubleValue: Double? { Double(text) }

    /// True for tokens the parser reads as numbers.
    static func looksNumeric(_ token: String) -> Bool {
        token.range(of: #"^[-+]?([0-9]+\.?[0-9]*|\.[0-9]+)([eE][-+]?[0-9]+)?$"#, options: .regularExpression) != nil
    }
}

/// Parser for the OpenStep property lists Glyphs writes. Unlike
/// `PropertyListSerialization` it keeps bare numbers apart from quoted strings.
/// Results: [String: Any], [Any], String, PlistNumber and Data.
struct OpenStepParser {
    enum ParseError: Error { case unexpected(Int), unterminated(Int) }

    private let bytes: [UInt8]
    private var i = 0
    private var nesting = 0

    static func parse(_ data: Data) throws -> Any {
        var parser = OpenStepParser(bytes: Array(data))
        if parser.bytes.starts(with: [0xEF, 0xBB, 0xBF]) { parser.i = 3 } // UTF-8 BOM
        let value = try parser.value()
        parser.skipWhitespace()
        guard parser.i == parser.bytes.count else { throw ParseError.unexpected(parser.i) }
        return value
    }

    private init(bytes: [UInt8]) { self.bytes = bytes }

    private mutating func skipWhitespace() {
        while i < bytes.count {
            let c = bytes[i]
            if c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D {
                i += 1
            } else if c == 0x2F, i + 1 < bytes.count, bytes[i + 1] == 0x2F { // // comment
                while i < bytes.count && bytes[i] != 0x0A { i += 1 }
            } else {
                return
            }
        }
    }

    private mutating func expect(_ c: UInt8) throws {
        skipWhitespace()
        guard i < bytes.count, bytes[i] == c else { throw ParseError.unexpected(i) }
        i += 1
    }

    private mutating func value() throws -> Any {
        guard nesting < 128 else { throw ParseError.unexpected(i) }
        nesting += 1
        defer { nesting -= 1 }
        skipWhitespace()
        guard i < bytes.count else { throw ParseError.unterminated(i) }
        switch bytes[i] {
        case UInt8(ascii: "{"): return try dictionary()
        case UInt8(ascii: "("): return try array()
        case UInt8(ascii: "\""): return try quoted()
        case UInt8(ascii: "<"): return try hexData()
        default:
            let token = try bare()
            return PlistNumber.looksNumeric(token) ? PlistNumber(text: token) : token
        }
    }

    private mutating func dictionary() throws -> [String: Any] {
        try expect(UInt8(ascii: "{"))
        var dict: [String: Any] = [:]
        while true {
            skipWhitespace()
            guard i < bytes.count else { throw ParseError.unterminated(i) }
            if bytes[i] == UInt8(ascii: "}") { i += 1; return dict }
            let key = bytes[i] == UInt8(ascii: "\"") ? try quoted() : try bare()
            try expect(UInt8(ascii: "="))
            dict[key] = try value()
            try expect(UInt8(ascii: ";"))
        }
    }

    private mutating func array() throws -> [Any] {
        try expect(UInt8(ascii: "("))
        var items: [Any] = []
        while true {
            skipWhitespace()
            guard i < bytes.count else { throw ParseError.unterminated(i) }
            if bytes[i] == UInt8(ascii: ")") { i += 1; return items }
            items.append(try value())
            skipWhitespace()
            if i < bytes.count, bytes[i] == UInt8(ascii: ",") { i += 1 }
        }
    }

    private static let bareStops = Set("{}()=;,\"<> \t\r\n".utf8)

    private mutating func bare() throws -> String {
        let start = i
        while i < bytes.count && !Self.bareStops.contains(bytes[i]) { i += 1 }
        guard i > start else { throw ParseError.unexpected(i) }
        return String(decoding: bytes[start..<i], as: UTF8.self)
    }

    /// Quoted string with `\\`, `\"`, `\n`, `\t`, `\r`, octal `\012` and `\UXXXX` escapes.
    private mutating func quoted() throws -> String {
        i += 1
        var out: [UInt8] = []
        while i < bytes.count {
            let c = bytes[i]
            i += 1
            if c == UInt8(ascii: "\"") { return String(decoding: out, as: UTF8.self) }
            guard c == UInt8(ascii: "\\"), i < bytes.count else { out.append(c); continue }
            let e = bytes[i]
            i += 1
            switch e {
            case UInt8(ascii: "n"): out.append(0x0A)
            case UInt8(ascii: "t"): out.append(0x09)
            case UInt8(ascii: "r"): out.append(0x0D)
            case UInt8(ascii: "0")...UInt8(ascii: "7"):
                var code = Int(e - UInt8(ascii: "0"))
                for _ in 0..<2 where i < bytes.count && (UInt8(ascii: "0")...UInt8(ascii: "7")).contains(bytes[i]) {
                    code = code * 8 + Int(bytes[i] - UInt8(ascii: "0"))
                    i += 1
                }
                out.append(contentsOf: Array(String(UnicodeScalar(UInt8(code & 0xFF))).utf8))
            case UInt8(ascii: "U"), UInt8(ascii: "u"):
                var hex = ""
                while hex.count < 4, i < bytes.count, (bytes[i] as UInt8).isHexDigit {
                    hex.append(Character(UnicodeScalar(bytes[i])))
                    i += 1
                }
                guard hex.count == 4, var v = UInt32(hex, radix: 16) else { throw ParseError.unexpected(i) }
                if (0xD800...0xDBFF).contains(v) {
                    guard i + 6 <= bytes.count, bytes[i] == 92, bytes[i + 1] == 85 || bytes[i + 1] == 117,
                          let low = UInt32(String(decoding: bytes[(i+2)..<(i+6)], as: UTF8.self), radix: 16),
                          (0xDC00...0xDFFF).contains(low) else { throw ParseError.unexpected(i) }
                    v = 0x10000 + (v - 0xD800) * 1024 + (low - 0xDC00)
                    i += 6
                }
                guard let scalar = UnicodeScalar(v) else { throw ParseError.unexpected(i) }
                out.append(contentsOf: String(scalar).utf8)
            default: out.append(e)
            }
        }
        throw ParseError.unterminated(i)
    }

    private mutating func hexData() throws -> Data {
        i += 1
        var data = Data()
        var high: UInt8?
        while i < bytes.count {
            let c = bytes[i]
            i += 1
            if c == UInt8(ascii: ">") { return data }
            guard let nibble = c.hexValue else { continue }
            if let h = high { data.append(h << 4 | nibble); high = nil } else { high = nibble }
        }
        throw ParseError.unterminated(i)
    }
}

private extension UInt8 {
    var isHexDigit: Bool { hexValue != nil }
    var hexValue: UInt8? {
        switch self {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): return self - UInt8(ascii: "0")
        case UInt8(ascii: "a")...UInt8(ascii: "f"): return self - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A")...UInt8(ascii: "F"): return self - UInt8(ascii: "A") + 10
        default: return nil
        }
    }
}

// MARK: - Source-preserving edits

/// Visit only changed values. Keys absent from a patch retain their original
/// spelling, numeric types, whitespace, comments and order, even inside a
/// changed record. Used only on data already accepted by the reader.
indirect enum OpenStepPatch {
    case fields([String: OpenStepPatch])
    case items([Int: OpenStepPatch])
    /// Each output row refers to an existing record or an explicit new value.
    /// Changes are indexed by destination, independently of source order.
    case sequence(count: Int, sources: [Int?], changes: [Int: OpenStepPatch])
    case value(PlistValue?)
    case edit((PlistValue?) throws -> PlistValue?)

    static func difference(_ old: PlistValue?, _ new: PlistValue?) -> Self {
        switch (old, new) {
        case (.dict(let a), .dict(let b)):
            var fields: [String: Self] = [:]
            for key in Set(a.keys).union(b.keys) where a[key] != b[key] {
                fields[key] = difference(a[key], b[key])
            }
            return .fields(fields)
        case (.array(let a), .array(let b)) where a.count == b.count:
            var items: [Int: Self] = [:]
            for i in a.indices where a[i] != b[i] { items[i] = difference(a[i], b[i]) }
            return .items(items)
        default: return .value(new)
        }
    }

    fileprivate func inserted() throws -> PlistValue? {
        switch self {
        case .value(let v): return v
        case .edit(let fn): return try fn(nil)
        case .fields(let d): return .dict(try d.compactMapValues { try $0.inserted() })
        case .sequence(let count, let sources, let changes):
            guard count == 0 else { throw OpenStepParser.ParseError.unexpected(0) }
            return .array(try sources.indices.map { index in
                guard let value = try changes[index]?.inserted() else { throw OpenStepParser.ParseError.unexpected(0) }
                return value
            })
        case .items: throw OpenStepParser.ParseError.unexpected(0)
        }
    }
}

extension OpenStepParser {
    private struct Changes {
        var output = Data()
        var cursor = 0

        mutating func replace(_ range: Range<Int>, in bytes: [UInt8], with text: String) {
            output.append(contentsOf: bytes[cursor..<range.lowerBound])
            output.append(contentsOf: text.utf8)
            cursor = range.upperBound
        }
    }

    static func patch(_ data: Data, fields: [String: OpenStepPatch]) throws -> Data {
        guard !fields.isEmpty else { return data }
        var parser = OpenStepParser(bytes: Array(data))
        if parser.bytes.starts(with: [0xEF, 0xBB, 0xBF]) { parser.i = 3 }
        var changes = Changes()
        try parser.rewrite(.fields(fields), changes: &changes)
        changes.output.append(contentsOf: parser.bytes[changes.cursor...])
        return changes.output
    }

    /// Avoid allocating a second tree for the unmodified part of a large font.
    private mutating func skipOriginalValue() throws {
        skipWhitespace()
        guard i < bytes.count else { throw ParseError.unterminated(i) }
        var depth = 0
        repeat {
            guard i < bytes.count else { throw ParseError.unterminated(i) }
            switch bytes[i] {
            case 123, 40: depth += 1; i += 1
            case 125, 41: depth -= 1; i += 1
            case 34:
                i += 1
                while i < bytes.count, bytes[i] != 34 { i += bytes[i] == 92 ? 2 : 1 }
                guard i < bytes.count else { throw ParseError.unterminated(i) }
                i += 1
            case 60:
                while i < bytes.count, bytes[i] != 62 { i += 1 }
                guard i < bytes.count else { throw ParseError.unterminated(i) }
                i += 1
            case 47 where i + 1 < bytes.count && bytes[i + 1] == 47: skipWhitespace()
            case 9, 10, 13, 32, 44, 59, 61: i += 1
            default: _ = try bare()
            }
        } while depth > 0
    }

    private mutating func rewrite(_ patch: OpenStepPatch, changes: inout Changes) throws {
        skipWhitespace()
        let start = i
        switch patch {
        case .fields(let fields):
            try expect(123)
            var pending = fields
            while true {
                skipWhitespace()
                guard i < bytes.count else { throw ParseError.unterminated(i) }
                if bytes[i] == 125 { break }
                let entry = i
                let key = bytes[i] == 34 ? try quoted() : try bare()
                try expect(61)
                guard let change = pending.removeValue(forKey: key) else {
                    // An ambiguous repeated key must never update the wrong entry.
                    if fields[key] != nil { throw ParseError.unexpected(entry) }
                    try skipOriginalValue()
                    try expect(59)
                    continue
                }
                if case .value(nil) = change {
                    try skipOriginalValue()
                    try expect(59)
                    changes.replace(entry..<i, in: bytes, with: "")
                } else {
                    try rewrite(change, changes: &changes)
                    try expect(59)
                }
            }
            for key in pending.keys.sorted() {
                if let value = try pending[key]?.inserted() {
                    let text = OpenStepWriter.inline(key) + " = " + OpenStepWriter.inline(value.anyValue) + ";\n"
                    changes.replace(i..<i, in: bytes, with: text)
                }
            }
            i += 1
        case .items(let items):
            try expect(40)
            var count = 0
            while true {
                skipWhitespace()
                guard i < bytes.count else { throw ParseError.unterminated(i) }
                if bytes[i] == 41 { break }
                if let change = items[count] { try rewrite(change, changes: &changes) }
                else { try skipOriginalValue() }
                count += 1
                skipWhitespace()
                if i < bytes.count, bytes[i] == 44 { i += 1 }
            }
            guard items.keys.allSatisfy({ (0..<count).contains($0) }) else { throw ParseError.unexpected(i) }
            i += 1
        case .sequence(let count, let sources, let updates):
            // Capture byte intervals instead of decoding the unedited glyphs
            // (which can account for tens of MB). A leading comment travels
            // with its row. Reuse identical records byte for byte.
            try expect(40)
            var spans: [Range<Int>] = []
            var trailing = i
            while true {
                trailing = i
                skipWhitespace()
                guard i < bytes.count else { throw ParseError.unterminated(i) }
                if bytes[i] == 41 { break }
                try skipOriginalValue()
                skipWhitespace()
                spans.append(trailing..<i)
                if i < bytes.count, bytes[i] == 44 { i += 1 }
            }
            guard spans.count == count else { throw ParseError.unexpected(i) }
            let end = i
            changes.replace(start..<(start + 1), in: bytes, with: "(")
            for index in sources.indices {
                if index != 0 { changes.output.append(44) }
                if let origin = sources[index] {
                    guard spans.indices.contains(origin) else { throw ParseError.unexpected(start) }
                    let span = spans[origin]
                    changes.cursor = span.lowerBound
                    if let nested = updates[index] {
                        i = span.lowerBound
                        try rewrite(nested, changes: &changes)
                    }
                    guard changes.cursor <= span.upperBound else { throw ParseError.unexpected(start) }
                    changes.output.append(contentsOf: bytes[changes.cursor..<span.upperBound])
                } else {
                    guard let value = try updates[index]?.inserted() else { throw ParseError.unexpected(start) }
                    changes.output.append(contentsOf: ("\n" + OpenStepWriter.inline(value.anyValue)).utf8)
                }
            }
            changes.output.append(contentsOf: bytes[trailing...end])
            i = end + 1
            changes.cursor = i
        case .value(let replacement):
            guard let replacement else { throw ParseError.unexpected(i) }
            try skipOriginalValue()
            changes.replace(start..<i, in: bytes, with: OpenStepWriter.inline(replacement.anyValue))
        case .edit(let fn):
            guard let original = PlistValue(try value()), let replacement = try fn(original) else {
                throw ParseError.unexpected(start)
            }
            changes.replace(start..<i, in: bytes, with: OpenStepWriter.inline(replacement.anyValue))
        }
    }
}
