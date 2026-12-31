import Foundation
@testable import WindowsEngine

/// Подпись Valve у установщика Steam. Настоящие файлы только читаем, портим копии.
@MainActor func checkValveSignature(_ check: (String, Bool) -> Void) {
    let home = EngineHome(), component = Component(name: "Steam", source: URL(filePath: "/"), file: "SteamSetup.exe", bytes: 0, sha256: nil)
    let copy = URL.temporaryDirectory.appending(path: "basalt-signature-\(UUID().uuidString).exe")
    defer { try? FileManager.default.removeItem(at: copy) }

    /// Шаг, на котором файл отвергнут. `nil`, если он принят. Сверяется с ответом самой загрузки.
    func flaw(_ data: Data) -> ValveSignature.Flaw? {
        var found: ValveSignature.Flaw?
        do throws(ValveSignature.Flaw) { try ValveSignature.verify(data) } catch { found = error }
        try? data.write(to: copy)
        if component.isIntact(copy) != (found == nil) { check("проверка файла и подписи отвечают одинаково", false) }
        return found
    }

    check("подпись: пустой файл отвергнут", flaw(Data()) == .program)
    check("подпись: случайные байты отвергнуты", (0..<200).allSatisfy { step in
        var noise = Data((0..<(step * 40)).map { _ in UInt8.random(in: 0...255) })
        // Половине даём верное начало, чтобы разбор зашёл дальше.
        if step % 2 == 0, noise.count > 0x200 {
            noise.replaceSubrange(0..<2, with: Data("MZ".utf8))
            noise.replaceSubrange(0x3C..<0x40, with: [0x80, 0, 0, 0])
            noise.replaceSubrange(0x80..<0x84, with: [0x50, 0x45, 0, 0])
            noise.replaceSubrange(0x98..<0x9A, with: [0x0B, step % 4 == 0 ? 1 : 2])
        }
        return flaw(noise) != nil
    })

    guard let real = try? Data(contentsOf: home.downloads.appending(path: "steam/SteamSetup.exe")) else { return print("ПРОПУСК подпись Valve: SteamSetup.exe не скачан") }
    check("подпись: настоящий SteamSetup.exe принят", flaw(real) == nil)

    func number(_ at: Int) -> Int { (0..<4).reduce(0) { $0 | Int(real[at + $1]) << (8 * $1) } }
    func put(_ data: inout Data, _ at: Int, _ value: Int) { data.replaceSubrange(at..<at + 4, with: (0..<4).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }) }
    func flipped(_ at: Int) -> Data {
        var data = real
        data[at] ^= 1
        return data
    }
    let optional = number(0x3C) + 24, entry = optional + (real[optional + 1] == 2 ? 112 : 96) + 32
    let table = number(entry), size = number(entry + 4)

    check("подпись: байт в коде", flaw(flipped(0x1000)) == .digest)
    check("подпись: последний байт перед подписью", flaw(flipped(table - 1)) == .digest)
    let name = real.range(of: Data("Valve Corp.".utf8), options: .backwards, in: table..<real.count)
    check("подпись: байт в имени Valve", name.map { flaw(flipped($0.lowerBound)) != nil } ?? false)
    check("подпись: байт в подписанных свойствах", real.range(of: Data([0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x09, 0x04]), in: table..<real.count)
        .map { flaw(flipped($0.upperBound + 10)) == .signature } ?? false)
    check("подпись: байт в отметке времени", flaw(flipped(real.lastIndex { $0 != 0 }!)) == .time)
    check("подпись: байт в добивке", real.last != 0 || flaw(flipped(real.count - 1)) == .table)

    var bare = real.prefix(table)
    put(&bare, entry, 0)
    put(&bare, entry + 4, 0)
    check("подпись: снята", flaw(bare) == .table)
    check("подпись: таблица отрезана", flaw(real.prefix(table)) == .table)
    check("подпись: хвост в конце файла", flaw(real + Data(repeating: 0x41, count: 512)) == .table && flaw(real + Data([0])) == .table)
    // Хвост внутри таблицы, с исправленными длинами: сама подпись при этом цела.
    var padded = real + Data(repeating: 0x41, count: 512)
    put(&padded, entry + 4, size + 512)
    put(&padded, table, number(table) + 512)
    check("подпись: хвост внутри таблицы", flaw(padded) == .table)
    check("подпись: вставка перед таблицей", {
        var data = real
        data.insert(contentsOf: Data(repeating: 0x41, count: 512), at: table)
        put(&data, entry, table + 512)
        return flaw(data) == .digest
    }())
    check("подпись: обрезанный файл", [1, 2, 0x3F, 0x40, optional, entry + 4, entry + 8, 4096, real.count / 2, table + 4, table + 9, real.count - 1]
        .allSatisfy { flaw(real.prefix($0)) != nil })

    // Подписан по-настоящему, с отметкой по RFC 3161: отвергнут только из-за имени.
    if let other = try? Data(contentsOf: home.steam.appending(path: "GfnRuntimeSdk.dll")) {
        check("подпись: другая компания (NVIDIA)", flaw(other) == .signer)
    } else { print("ПРОПУСК подпись другой компании: GfnRuntimeSdk.dll не найден") }
}
