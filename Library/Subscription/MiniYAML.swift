import Foundation

/// A deliberately small YAML subset parser for Clash subscriptions.
/// Supports block maps/lists, quoted scalars, inline arrays/maps and comments.
enum MiniYAML {
    private struct Line {
        let indent: Int
        let text: String
    }

    private final class Parser {
        private let lines: [Line]
        private var index = 0

        init(_ content: String) {
            var parsed: [Line] = []
            for rawLine in content.components(separatedBy: .newlines) {
                let line = rawLine.replacingOccurrences(of: "\t", with: "  ")
                let stripped = Self.stripComment(line)
                let trimmed = stripped.trimmingCharacters(in: .whitespaces)
                guard !trimmed.isEmpty, trimmed != "---", trimmed != "..." else {
                    continue
                }
                let indent = stripped.prefix { $0 == " " }.count
                parsed.append(Line(indent: indent, text: trimmed))
            }
            lines = parsed
        }

        func parse() throws -> Any {
            guard let first = lines.first else {
                return [String: Any]()
            }
            return try parseBlock(indent: first.indent)
        }

        private var current: Line? {
            index < lines.count ? lines[index] : nil
        }

        private func parseBlock(indent: Int) throws -> Any {
            guard let line = current else {
                return [String: Any]()
            }
            if line.indent != indent {
                throw NSError(domain: "MiniYAML", code: 1, userInfo: [NSLocalizedDescriptionKey: "Unexpected indentation at line \(index + 1)"])
            }
            if line.text.hasPrefix("- ") || line.text == "-" {
                return try parseList(indent: indent)
            }
            return try parseMap(indent: indent)
        }

        private func parseMap(indent: Int) throws -> [String: Any] {
            var result: [String: Any] = [:]
            while let line = current, line.indent == indent, !line.text.hasPrefix("- ") {
                index += 1
                guard let pair = Self.splitKeyValue(line.text) else {
                    throw NSError(domain: "MiniYAML", code: 2, userInfo: [NSLocalizedDescriptionKey: "Expected key: value at line \(index)"])
                }
                let key = pair.0
                let value = pair.1
                if !value.isEmpty {
                    result[key] = Self.parseScalar(value)
                } else if let next = current, next.indent > indent {
                    result[key] = try parseBlock(indent: next.indent)
                } else {
                    result[key] = ""
                }
            }
            return result
        }

        private func parseList(indent: Int) throws -> [Any] {
            var result: [Any] = []
            while let line = current, line.indent == indent, line.text.hasPrefix("-") {
                index += 1
                var rest = String(line.text.dropFirst())
                rest = rest.trimmingCharacters(in: .whitespaces)
                if rest.isEmpty {
                    if let next = current, next.indent > indent {
                        result.append(try parseBlock(indent: next.indent))
                    } else {
                        result.append("")
                    }
                    continue
                }
                if let pair = Self.splitKeyValue(rest) {
                    var item: [String: Any] = [:]
                    let key = pair.0
                    let value = pair.1
                    if !value.isEmpty {
                        item[key] = Self.parseScalar(value)
                    } else if let next = current, next.indent > indent {
                        item[key] = try parseBlock(indent: next.indent)
                    } else {
                        item[key] = ""
                    }
                    if let next = current, next.indent > indent {
                        item.merge(try parseMap(indent: next.indent)) { _, new in new }
                    }
                    result.append(item)
                } else {
                    result.append(Self.parseScalar(rest))
                }
            }
            return result
        }

        private static func stripComment(_ line: String) -> String {
            var inSingle = false
            var inDouble = false
            var index = line.startIndex
            while index < line.endIndex {
                let character = line[index]
                if character == "'" && !inDouble {
                    inSingle.toggle()
                } else if character == "\"" && !inSingle {
                    inDouble.toggle()
                } else if character == "#" && !inSingle && !inDouble {
                    if index == line.startIndex || line[line.index(before: index)] == " " {
                        return String(line[..<index])
                    }
                }
                index = line.index(after: index)
            }
            return line
        }

        private static func splitKeyValue(_ text: String) -> (String, String)? {
            var inSingle = false
            var inDouble = false
            var depth = 0
            var index = text.startIndex
            while index < text.endIndex {
                let character = text[index]
                if character == "'" && !inDouble {
                    inSingle.toggle()
                } else if character == "\"" && !inSingle {
                    inDouble.toggle()
                } else if !inSingle && !inDouble {
                    if character == "[" || character == "{" {
                        depth += 1
                    } else if character == "]" || character == "}" {
                        depth -= 1
                    } else if character == ":" && depth == 0 {
                        let key = String(text[..<index]).trimmingCharacters(in: .whitespaces)
                        let value = String(text[text.index(after: index)...]).trimmingCharacters(in: .whitespaces)
                        if key.isEmpty {
                            return nil
                        }
                        return (unquote(key), value)
                    }
                }
                index = text.index(after: index)
            }
            return nil
        }

        static func parseScalar(_ raw: String) -> Any {
            var value = raw.trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("["), value.hasSuffix("]") {
                let inner = String(value.dropFirst().dropLast())
                return splitInline(inner).map(parseScalar)
            }
            if value.hasPrefix("{"), value.hasSuffix("}") {
                let inner = String(value.dropFirst().dropLast())
                var map: [String: Any] = [:]
                for item in splitInline(inner) {
                    if let pair = splitKeyValue(item) {
                        map[pair.0] = parseScalar(pair.1)
                    }
                }
                return map
            }
            value = unquote(value)
            switch value.lowercased() {
            case "true", "yes", "on":
                return true
            case "false", "no", "off":
                return false
            case "null", "~":
                return NSNull()
            default:
                break
            }
            if let int = Int(value) {
                return int
            }
            if let double = Double(value) {
                return double
            }
            return value
        }

        private static func splitInline(_ text: String) -> [String] {
            var result: [String] = []
            var inSingle = false
            var inDouble = false
            var depth = 0
            var start = text.startIndex
            var index = text.startIndex
            while index < text.endIndex {
                let character = text[index]
                if character == "'" && !inDouble {
                    inSingle.toggle()
                } else if character == "\"" && !inSingle {
                    inDouble.toggle()
                } else if !inSingle && !inDouble {
                    if character == "[" || character == "{" {
                        depth += 1
                    } else if character == "]" || character == "}" {
                        depth -= 1
                    } else if character == "," && depth == 0 {
                        result.append(String(text[start..<index]).trimmingCharacters(in: .whitespaces))
                        start = text.index(after: index)
                    }
                }
                index = text.index(after: index)
            }
            let last = String(text[start...]).trimmingCharacters(in: .whitespaces)
            if !last.isEmpty {
                result.append(last)
            }
            return result
        }

        private static func unquote(_ value: String) -> String {
            guard value.count >= 2 else { return value }
            if (value.hasPrefix("\"") && value.hasSuffix("\"")) || (value.hasPrefix("'") && value.hasSuffix("'")) {
                let inner = String(value.dropFirst().dropLast())
                if value.hasPrefix("\"") {
                    return inner
                        .replacingOccurrences(of: "\\\"", with: "\"")
                        .replacingOccurrences(of: "\\n", with: "\n")
                        .replacingOccurrences(of: "\\\\", with: "\\")
                }
                return inner.replacingOccurrences(of: "''", with: "'")
            }
            return value
        }
    }

    static func parse(_ content: String) throws -> Any {
        try Parser(content).parse()
    }
}
