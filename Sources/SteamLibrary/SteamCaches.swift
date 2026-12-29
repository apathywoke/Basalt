import Foundation

/// Кеш описаний: `appcache/appinfo/appinfo_XX.vdf`, 256 частей.
///
/// Заголовок 44 байта: magic, universe, номер части, число частей, число записей,
/// размер таблицы записей, число строк, размер таблицы строк, размер данных, хеш.
/// Запись 80 байт: appid, смещение, размер, … Перед данными каждой записи 20 байт хеша.
enum AppInfoCache {
    static let magic: UInt32 = 0x0756_442A

    static func load(from directory: URL) -> [Int: VDFNode] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        var apps: [Int: VDFNode] = [:]
        for file in files where file.pathExtension == "vdf" {
            guard let data = try? Data(contentsOf: file), let part = try? parse([UInt8](data)) else { continue }
            apps.merge(part) { _, new in new }
        }
        return apps
    }

    static func parse(_ bytes: [UInt8]) throws -> [Int: VDFNode] {
        var header = try BinaryReader(bytes)
        guard try header.uint32() == magic else { throw VDFError.unknownFormat }
        try header.skip(12)
        let count = Int(try header.uint32())
        let entriesSize = Int(try header.uint32())
        try header.skip(4)
        let stringsSize = Int(try header.uint32())

        let stringsStart = 44 + entriesSize
        let payload = stringsStart + stringsSize
        guard payload <= bytes.count else { throw VDFError.truncated }
        let strings = bytes[stringsStart..<payload]
            .split(separator: 0, omittingEmptySubsequences: false)
            .map { String(decoding: $0, as: UTF8.self).lowercased() }

        var apps: [Int: VDFNode] = [:]
        for index in 0..<count {
            var entry = try BinaryReader(bytes, from: 44 + index * 80, to: stringsStart)
            let id = Int(try entry.uint32())
            let offset = Int(try entry.uint32())
            let size = Int(try entry.uint32())
            // Встречаются пустые записи: пропускаем их, остальная часть файла годна.
            guard size > 20,
                  var body = try? BinaryReader(bytes, from: payload + offset + 20, to: payload + offset + size),
                  let fields = try? body.keyValues(strings: strings) else { continue }
            let node = VDFNode.object(fields)
            apps[id] = node["appinfo"] ?? node
        }
        return apps
    }
}

/// Пакеты, известные клиенту: `appcache/packageinfo.vdf`. Из них видно, какие игры доступны аккаунту.
enum PackageCache {
    static let magic: UInt32 = 0x0656_5528

    static func appIDs(in file: URL) throws -> Set<Int> {
        var reader = try BinaryReader([UInt8](Data(contentsOf: file)))
        guard try reader.uint32() == magic else { throw VDFError.unknownFormat }
        try reader.skip(4)
        var result: Set<Int> = []
        while true {
            let id = try reader.uint32()
            if id == .max { return result }
            try reader.skip(20 + 4 + 8)
            let node = VDFNode.object(try reader.keyValues(strings: nil))
            // Пакет 0 Steam выдаёт всем: там служебные приложения.
            guard id != 0 else { continue }
            let package = node[String(id)] ?? node
            for app in (package["appids"]?.fields ?? [:]).values {
                if let app = app.int { result.insert(app) }
            }
        }
    }
}
