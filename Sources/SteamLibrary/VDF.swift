import Foundation

/// Дерево значений Valve KeyValues. Ключи хранятся в нижнем регистре: Steam пишет их вразнобой.
public indirect enum VDFNode: Sendable {
    case text(String)
    case number(UInt64)
    case object([String: VDFNode])

    public subscript(_ path: String...) -> VDFNode? {
        var node = self
        for key in path {
            guard case .object(let fields) = node, let next = fields[key.lowercased()] else { return nil }
            node = next
        }
        return node
    }

    public var fields: [String: VDFNode] {
        if case .object(let fields) = self { fields } else { [:] }
    }

    public var string: String? {
        switch self {
        case .text(let value): value
        case .number(let value): String(value)
        case .object: nil
        }
    }

    public var int: Int? {
        switch self {
        case .text(let value): Int(value)
        case .number(let value): Int(exactly: value)
        case .object: nil
        }
    }
}

public enum VDFError: Error {
    case truncated
    case unexpectedToken
    case unknownFormat
}

// MARK: - Текстовый формат

public enum VDFText {
    public static func parse(_ data: Data) throws -> VDFNode {
        var parser = Parser(bytes: [UInt8](data))
        return .object(try parser.object(nested: false))
    }

    private struct Parser {
        let bytes: [UInt8]
        var position = 0

        init(bytes: [UInt8]) { self.bytes = bytes }

        mutating func skipBlanks() {
            while position < bytes.count {
                if bytes[position] <= 0x20 {
                    position += 1
                } else if bytes[position] == UInt8(ascii: "/"), position + 1 < bytes.count,
                          bytes[position + 1] == UInt8(ascii: "/") {
                    while position < bytes.count, bytes[position] != 0x0A { position += 1 }
                } else {
                    return
                }
            }
        }

        mutating func quoted() throws -> String {
            guard position < bytes.count, bytes[position] == UInt8(ascii: "\"") else { throw VDFError.unexpectedToken }
            position += 1
            var result: [UInt8] = []
            while position < bytes.count, bytes[position] != UInt8(ascii: "\"") {
                if bytes[position] == UInt8(ascii: "\\"), position + 1 < bytes.count {
                    position += 1
                    switch bytes[position] {
                    case UInt8(ascii: "n"): result.append(0x0A)
                    case UInt8(ascii: "t"): result.append(0x09)
                    default: result.append(bytes[position])
                    }
                } else {
                    result.append(bytes[position])
                }
                position += 1
            }
            guard position < bytes.count else { throw VDFError.truncated }
            position += 1
            return String(decoding: result, as: UTF8.self)
        }

        mutating func object(nested: Bool) throws -> [String: VDFNode] {
            var fields: [String: VDFNode] = [:]
            while true {
                skipBlanks()
                guard position < bytes.count else {
                    if nested { throw VDFError.truncated }
                    return fields
                }
                if bytes[position] == UInt8(ascii: "}") {
                    guard nested else { throw VDFError.unexpectedToken }
                    position += 1
                    return fields
                }
                let key = try quoted().lowercased()
                skipBlanks()
                guard position < bytes.count else { throw VDFError.truncated }
                if bytes[position] == UInt8(ascii: "{") {
                    position += 1
                    fields[key] = .object(try object(nested: true))
                } else {
                    fields[key] = .text(try quoted())
                }
            }
        }
    }
}

// MARK: - Двоичный формат

struct BinaryReader {
    let bytes: [UInt8]
    var position: Int
    let end: Int

    init(_ bytes: [UInt8], from: Int = 0, to: Int? = nil) throws {
        let end = to ?? bytes.count
        guard from >= 0, from <= end, end <= bytes.count else { throw VDFError.truncated }
        self.bytes = bytes
        self.position = from
        self.end = end
    }

    mutating func skip(_ count: Int) throws {
        guard count >= 0, end - position >= count else { throw VDFError.truncated }
        position += count
    }

    mutating func byte() throws -> UInt8 {
        guard position < end else { throw VDFError.truncated }
        defer { position += 1 }
        return bytes[position]
    }

    mutating func uint32() throws -> UInt32 {
        guard end - position >= 4 else { throw VDFError.truncated }
        var value: UInt32 = 0
        for shift in 0..<4 { value |= UInt32(bytes[position + shift]) << UInt32(shift * 8) }
        position += 4
        return value
    }

    mutating func uint64() throws -> UInt64 {
        let low = try uint32()
        let high = try uint32()
        return UInt64(high) << 32 | UInt64(low)
    }

    mutating func cString() throws -> String {
        guard let stop = bytes[position..<end].firstIndex(of: 0) else { throw VDFError.truncated }
        defer { position = stop + 1 }
        return String(decoding: bytes[position..<stop], as: UTF8.self)
    }

    /// `strings` — таблица ключей. Если её нет, ключи записаны прямо в потоке.
    mutating func keyValues(strings: [String]?) throws -> [String: VDFNode] {
        var fields: [String: VDFNode] = [:]
        while true {
            let type = try byte()
            if type == 8 || type == 11 { return fields }
            let key: String
            if let strings {
                let index = Int(try uint32())
                guard index < strings.count else { throw VDFError.unexpectedToken }
                key = strings[index]
            } else {
                key = try cString().lowercased()
            }
            switch type {
            case 0: fields[key] = .object(try keyValues(strings: strings))
            case 1: fields[key] = .text(try cString())
            case 2, 3, 4, 6: fields[key] = .number(UInt64(try uint32()))
            case 7, 10: fields[key] = .number(try uint64())
            default: throw VDFError.unexpectedToken
            }
        }
    }
}
