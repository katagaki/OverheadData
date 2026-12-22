import Foundation

/// Serialises line JSON the way the hand-authored files are formatted:
/// 4-space indent, but arrays of scalars stay on one line.
///
/// `JSONSerialization` cannot express that, and it also renders every number
/// as a Double, so the writer walks the tree itself.
enum JSONFormat {

    /// A JSON value, kept in the order the data should be written in.
    indirect enum Value {
        case string(String)
        case int(Int)
        case double(Double)
        case bool(Bool)
        case null
        /// Keys are written in the order given; the callers sort them.
        case object([(String, Value)])
        case array([Value])

        var isScalar: Bool {
            switch self {
            case .object, .array: return false
            default: return true
            }
        }
    }

    // MARK: - Writing

    static func pretty(_ value: Value, indent: Int = 4) -> String {
        var out = ""
        out.reserveCapacity(4096)
        var pads = [""]
        writePretty(value, indent: indent, level: 0, pads: &pads, into: &out)
        return out
    }

    /// One line, no spaces — how catalog.json is published.
    static func compact(_ value: Value) -> String {
        var out = ""
        out.reserveCapacity(4096)
        writeCompact(value, into: &out)
        return out
    }

    private static func padString(_ level: Int, indent: Int, pads: inout [String]) -> String {
        while pads.count <= level {
            pads.append(String(repeating: " ", count: indent * pads.count))
        }
        return pads[level]
    }

    private static func writeCompact(_ value: Value, into out: inout String) {
        switch value {
        case .object(let pairs):
            out.append("{")
            var first = true
            for (k, v) in pairs {
                if !first { out.append(",") }
                first = false
                appendQuoted(k, into: &out)
                out.append(":")
                writeCompact(v, into: &out)
            }
            out.append("}")
        case .array(let items):
            out.append("[")
            var first = true
            for item in items {
                if !first { out.append(",") }
                first = false
                writeCompact(item, into: &out)
            }
            out.append("]")
        default:
            appendScalar(value, into: &out)
        }
    }

    private static func writePretty(_ value: Value, indent: Int, level: Int, pads: inout [String], into out: inout String) {
        switch value {
        case .object(let pairs):
            if pairs.isEmpty { out.append("{}"); return }
            let inner = padString(level + 1, indent: indent, pads: &pads)
            out.append("{\n")
            for (i, pair) in pairs.enumerated() {
                if i > 0 { out.append(",\n") }
                out.append(inner)
                appendQuoted(pair.0, into: &out)
                out.append(": ")
                writePretty(pair.1, indent: indent, level: level + 1, pads: &pads, into: &out)
            }
            out.append("\n")
            out.append(padString(level, indent: indent, pads: &pads))
            out.append("}")
        case .array(let items):
            if items.isEmpty { out.append("[]"); return }
            if items.allSatisfy(\.isScalar) {
                out.append("[")
                for (i, item) in items.enumerated() {
                    if i > 0 { out.append(", ") }
                    appendScalar(item, into: &out)
                }
                out.append("]")
                return
            }
            let inner = padString(level + 1, indent: indent, pads: &pads)
            out.append("[\n")
            for (i, item) in items.enumerated() {
                if i > 0 { out.append(",\n") }
                out.append(inner)
                writePretty(item, indent: indent, level: level + 1, pads: &pads, into: &out)
            }
            out.append("\n")
            out.append(padString(level, indent: indent, pads: &pads))
            out.append("]")
        default:
            appendScalar(value, into: &out)
        }
    }

    private static func appendScalar(_ value: Value, into out: inout String) {
        switch value {
        case .string(let s): appendQuoted(s, into: &out)
        case .int(let i): out.append(String(i))
        case .double(let d):
            // Whole doubles are written without the ".0" the data never had.
            if d == d.rounded(), abs(d) < 1e15 {
                out.append(String(Int(d)))
            } else {
                out.append(String(d))
            }
        case .bool(let b): out.append(b ? "true" : "false")
        case .null: out.append("null")
        case .object, .array: break
        }
    }

    /// Non-ASCII stays as itself, the way the data files are written.
    private static func appendQuoted(_ s: String, into out: inout String) {
        out.append("\"")
        if !s.utf8.contains(where: { $0 < 0x20 || $0 == 0x22 || $0 == 0x5C }) {
            out.append(s)
            out.append("\"")
            return
        }
        for c in s.unicodeScalars {
            switch c {
            case "\"": out.append("\\\"")
            case "\\": out.append("\\\\")
            case "\n": out.append("\\n")
            case "\r": out.append("\\r")
            case "\t": out.append("\\t")
            default:
                if c.value < 0x20 {
                    out.append(String(format: "\\u%04x", c.value))
                } else {
                    out.unicodeScalars.append(c)
                }
            }
        }
        out.append("\"")
    }

    // MARK: - Reading

    /// Parses with `JSONSerialization`, then restores integers and sorts keys,
    /// so a file round-trips byte-for-byte.
    static func read(_ data: Data, sortKeys: Bool = true) throws -> Value {
        let any = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        return convert(any, sortKeys: sortKeys)
    }

    static func convert(_ any: Any, sortKeys: Bool = true) -> Value {
        switch any {
        case let dict as [String: Any]:
            let keys = sortKeys ? dict.keys.sorted() : Array(dict.keys)
            return .object(keys.map { ($0, convert(dict[$0]!, sortKeys: sortKeys)) })
        case let array as [Any]:
            return .array(array.map { convert($0, sortKeys: sortKeys) })
        case let string as String:
            return .string(string)
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return .bool(number.boolValue) }
            let double = number.doubleValue
            if double == double.rounded(), abs(double) < 1e15,
               String(cString: number.objCType) != "d" {
                return .int(number.intValue)
            }
            return double == double.rounded() && abs(double) < 1e15
                ? .int(number.intValue)
                : .double(double)
        case is NSNull:
            return .null
        default:
            return .null
        }
    }
}
