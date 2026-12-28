import Foundation

/// A property-list value kept as read, for keys Tipus does not model,
/// so that saving a file writes them back unchanged.
public indirect enum PlistValue: Hashable, Sendable {
    case string(String)
    /// A bare number, as written in the file.
    case number(String)
    case data(Data)
    case array([PlistValue])
    case dict([String: PlistValue])

    /// Converts a value from `OpenStepParser` (or a number the writer produced).
    public init?(_ any: Any) {
        switch any {
        case let s as String: self = .string(s)
        case let n as PlistNumber: self = .number(n.text)
        case let d as Data: self = .data(d)
        case let n as NSNumber: self = .number(n.stringValue)
        case let a as [Any]: self = .array(a.compactMap(PlistValue.init))
        case let d as [String: Any]: self = .dict(d.compactMapValues(PlistValue.init))
        default: return nil
        }
    }

    /// The value for `OpenStepWriter`.
    public var anyValue: Any {
        switch self {
        case .string(let s): return s
        case .number(let n): return PlistNumber(text: n)
        case .data(let d): return d
        case .array(let a): return a.map(\.anyValue)
        case .dict(let d): return d.mapValues(\.anyValue)
        }
    }

    public var string: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    /// The text of a string or a number.
    public var text: String? {
        switch self {
        case .string(let s), .number(let s): return s
        default: return nil
        }
    }

    public var array: [PlistValue]? {
        if case .array(let a) = self { return a }
        return nil
    }

    public var dict: [String: PlistValue]? {
        if case .dict(let d) = self { return d }
        return nil
    }

    /// Unknown keys of a plist dictionary: everything except `modeled`.
    static func extras(_ dict: [String: Any], except modeled: Set<String>) -> [String: PlistValue] {
        dict.filter { !modeled.contains($0.key) }.compactMapValues(PlistValue.init)
    }
}

extension PlistValue: Codable {
    private enum DataKey: String, CodingKey { case data = "$data", number = "$number" }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let s = try? container.decode(String.self) {
            self = .string(s)
        } else if let a = try? container.decode([PlistValue].self) {
            self = .array(a)
        } else if let keyed = try? decoder.container(keyedBy: DataKey.self),
                  let base64 = try? keyed.decode(String.self, forKey: .data),
                  let d = Data(base64Encoded: base64) {
            self = .data(d)
        } else if let keyed = try? decoder.container(keyedBy: DataKey.self),
                  let n = try? keyed.decode(String.self, forKey: .number) {
            self = .number(n)
        } else {
            self = .dict(try container.decode([String: PlistValue].self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        switch self {
        case .string(let s):
            var c = encoder.singleValueContainer(); try c.encode(s)
        case .array(let a):
            var c = encoder.singleValueContainer(); try c.encode(a)
        case .dict(let d):
            var c = encoder.singleValueContainer(); try c.encode(d)
        case .data(let d):
            var c = encoder.container(keyedBy: DataKey.self); try c.encode(d.base64EncodedString(), forKey: .data)
        case .number(let n):
            var c = encoder.container(keyedBy: DataKey.self); try c.encode(n, forKey: .number)
        }
    }
}

/// Unknown keys of one file object, written back on save.
public typealias PlistExtras = [String: PlistValue]

extension Dictionary where Key == String, Value == Any {
    /// `self` with `extras` added underneath: modeled values win.
    func merging(extras: PlistExtras) -> [String: Any] {
        merging(extras.mapValues(\.anyValue)) { modeled, _ in modeled }
    }
}
