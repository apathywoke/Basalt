import Foundation

/// Замирание: картинка стояла дольше четверти секунды. Что в это время происходило, измеряет Engine/metalbridge.c.
public struct Freeze: Codable, Equatable, Sendable {
    public enum Cause: String, Codable, CaseIterable, Sendable {
        case graphics, disk, memory, game, unknown

        var note: String {
            switch self {
            case .graphics: "подготовка графики"
            case .disk: "чтение с диска"
            case .memory: "нехватка памяти"
            case .game: "игра считала сама"
            case .unknown: "игра чего-то ждала"
            }
        }
    }

    /// Конец отрезка в 10 секунд, в котором это случилось.
    public let second: Int
    /// Миллисекунды: сколько стояла картинка, сколько работал процессор и сколько готовились шейдеры.
    public let length: Int, processor: Int, graphics: Int
    public let shaders: Int
    /// Мегабайты: прочитано с диска, распаковано macOS, возвращено из файла подкачки, прибавила память игры.
    public let read: Int, unpacked: Int, returned: Int, grown: Int

    init?(line: Substring) {
        let parts = line.split(separator: "\t"), f = parts.dropFirst().compactMap { Int($0) }
        guard parts.first == "freeze", parts.count == 10, f.count == 9, f[1] > 0 else { return nil }
        (second, length, processor, graphics, shaders, read, unpacked, returned, grown) = (f[0], f[1], f[2], f[3], f[4], f[5], f[6], f[7], f[8])
    }

    /// Вероятная причина. Мегабайты переводим во время грубо: диск этого Mac отдаёт около 1,5 ГБ/с, память распаковывается и
    /// возвращается примерно по 1 ГБ/с. Причиной считаем то, что заняло хотя бы треть замирания.
    public var cause: Cause {
        let times: [(Cause, Int)] = [(.graphics, graphics), (.memory, unpacked + returned), (.disk, read * 2 / 3)]
        if let worst = times.max(by: { $0.1 < $1.1 }), worst.1 * 3 >= length { return worst.0 }
        return processor * 10 >= length * 6 ? .game : .unknown
    }

    var note: String {
        "\(length) мс на \(second)-й с: \(cause.note) (процессор \(processor) мс, графика \(graphics) мс и \(shaders) шт., диск \(read) МБ, распаковано \(unpacked) МБ, из подкачки \(returned) МБ, память игры \(grown > 0 ? "+" : "")\(grown) МБ)"
    }
}

extension FrameTrace {
    /// Строка для журнала: сколько времени ушло на замирания по причинам и самые долгие из них.
    public var freezeNote: String? {
        guard !freezes.isEmpty else { return nil }
        var times: [Freeze.Cause: Int] = [:]
        for freeze in freezes { times[freeze.cause, default: 0] += freeze.length }
        let causes: [String] = Freeze.Cause.allCases.filter { times[$0] != nil }.sorted { times[$0]! > times[$1]! }.map { "\($0.note) \(times[$0]!) мс" }
        let longest: [String] = freezes.sorted { $0.length > $1.length }.prefix(8).map(\.note)
        return "замираний \(freezes.count): \(causes.joined(separator: ", ")). Самые долгие: \(longest.joined(separator: "; "))"
    }
}
