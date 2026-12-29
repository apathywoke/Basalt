import CryptoKit
import Foundation

/// Обходит баг Rosetta 2, из-за которого 32-битные игры случайно виснут или падают (WineHQ 60034 и 60494).
///
/// Wine переходит между 32- и 64-битным кодом дальними прыжками, и Rosetta иногда попадает по верному адресу в
/// неверном режиме. Прыжки заменяются дальним вызовом и дальним возвратом. Способ взят у CodeWeavers
/// (CrossOver, «CW HACK 20760», LGPL-2.1+). Подробности и та же правка на Python: Engine/patch-wow64cpu.py.
enum Wow64Patch {
    static let original = "23ba095a19e66d24f119305c1ed2a72ad2fc598c440e828efb0a1a85ea0981b3"
    static let patched = "1d42f9303bae11c252506f3699c67bb9059fd6263105afe334d3ac97514186bd"

    static func apply(to file: URL) throws {
        var data = try Data(contentsOf: file)
        if data.sha256 == patched { return }
        guard data.sha256 == original else { throw EngineProblem.unexpectedFile(file.lastPathComponent) }

        func relative(_ target: Int, after: Int) -> [UInt8] {
            withUnsafeBytes(of: Int32(target - after).littleEndian, Array.init)
        }
        func put(_ at: Int, _ bytes: [UInt8]) { data.replaceSubrange(at..<at + bytes.count, with: bytes) }

        let systemCall = 0x110C, unixCall = 0x1210, stubs = 0x1DA0, leave = stubs + 16
        // Вход: убрать со стека адрес, который положил дальний вызов, и перейти на прежнее место.
        put(stubs, [0x83, 0xC4, 0x08, 0xE9] + relative(systemCall, after: stubs + 8))
        put(stubs + 8, [0x83, 0xC4, 0x08, 0xE9] + relative(unixCall, after: stubs + 16))
        // Выход: xchg %r14,%rsp; sub $16,%rsp; положить сегмент и адрес; lretq.
        put(leave, [0x49, 0x87, 0xE6, 0x48, 0x83, 0xEC, 0x10, 0x41, 0x8B, 0x56, 0x04, 0x48, 0x89, 0x54, 0x24, 0x08,
                    0x41, 0x8B, 0x16, 0x48, 0x89, 0x14, 0x24, 0x48, 0xCB])
        for at in [0x11A9, 0x1292] { put(at, [0xE9] + relative(leave, after: at + 5) + [0x90]) }
        put(0x1406, [0x1D])
        put(0x1428, [0x1D])
        put(0x1411, relative(stubs, after: 0x1415))
        put(0x1433, relative(stubs + 8, after: 0x1437))
        // Заглушки лежат в хвосте секции .text, поэтому её размер надо увеличить.
        let header = Int(data[0x3C]) | Int(data[0x3D]) << 8
        let section = header + 24 + (Int(data[header + 20]) | Int(data[header + 21]) << 8)
        put(section + 8, [0x00, 0x10, 0x00, 0x00])

        guard data.sha256 == patched else { throw EngineProblem.unexpectedFile(file.lastPathComponent) }
        try data.write(to: file, options: .atomic)
    }
}

extension Data {
    var sha256: String { SHA256.hash(data: self).map { String(format: "%02x", $0) }.joined() }
}
