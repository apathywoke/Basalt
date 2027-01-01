import Foundation

/// Десять секунд игры: сколько было кадров и чем в это время был занят Mac. Пишет Engine/metalbridge.c с ключом `trace`.
public struct FrameSample: Codable, Equatable, Sendable {
    /// Секунда от начала игры.
    public let second: Int
    /// Кадров в секунду. `nil`: игра ничего не показывала.
    public let fps: Int?
    /// Самый долгий кадр, миллисекунд.
    public let gap: Int
    /// Процессор: игра и её самый занятый поток в процентах одного ядра, весь Mac в процентах всех ядер.
    public let game: Int, thread: Int, mac: Int
    /// Память игры и файл подкачки, МБ. Нехватка памяти: 1, 2 или 4.
    public let memory: Int, swap: Int, pressure: Int
    /// Нагрев от 0 до 3.
    public let heat: Int
    public let savesPower: Bool
    /// Занятость видеокарты в процентах, среднее за отрезок.
    public let graphics: Int?

    init?(line: Substring) {
        let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map { Int($0) }
        guard fields.count == 12 || fields.count == 13, !fields.contains(nil) else { return nil }
        let f = fields.map { $0! }
        fps = f[2] >= 1000 ? Int((Double(f[1]) * 1000 / Double(f[2])).rounded()) : nil
        (second, gap, game, thread, mac, memory, swap, pressure, heat, savesPower) = (f[0], f[3], f[4], f[5], f[6], f[7], f[8], f[9], f[10], f[11] != 0)
        graphics = f.count > 12 && f[12] >= 0 ? f[12] : nil
    }
}

/// Что тормозило игру. Это вероятная причина: судим по тому, что совпало с падением кадров.
public enum SlowReason: String, Codable, CaseIterable, Sendable {
    case start, heat, memory, power, others, processor, limited, graphics

    /// Для журнала, поэтому без перевода.
    var note: String {
        switch self {
        case .start: "начало игры, загрузка"
        case .heat: "Mac перегрелся"
        case .memory: "не хватило памяти"
        case .power: "режим экономии энергии"
        case .others: "процессор занят другими программами"
        case .processor: "игре не хватило одного ядра процессора"
        case .limited: "похоже, кадры ограничивает сама игра"
        case .graphics: "видеокарта или сама игра"
        }
    }
}

public struct FrameTrace: Equatable, Sendable {
    public let samples: [FrameSample]
    /// Предел, который выбрал сам человек: ровные 30 кадров тогда не беда.
    public var limit: Int?

    /// Каждое замирание дольше четверти секунды и его причина.
    public let freezes: [Freeze]

    /// Какого размера картинка уходила на экран под конец игры, например 1710×1112. У игр на DirectX 9 не знаем.
    public let picture: String?

    public init(text: String) {
        let lines = text.split(whereSeparator: \.isNewline)
        samples = lines.compactMap(FrameSample.init)
        freezes = lines.compactMap(Freeze.init)
        picture = lines.last { $0.hasPrefix("size\t") }.map { $0.split(separator: "\t").dropFirst().joined(separator: "×") }
    }

    /// Обычная скорость этой игры: такая или лучше была пятую часть времени.
    public var usual: Int? {
        let speeds = samples.compactMap(\.fps).sorted()
        return speeds.count < 3 ? nil : speeds[speeds.count * 4 / 5]
    }

    /// Рывки: кадр держался дольше четверти секунды. Первые полминуты не в счёт, там игра загружается.
    public var hitches: Int { samples.filter { $0.second > 30 && $0.fps != nil && $0.gap > 250 }.count }

    /// Сколько отрезков по 10 секунд просело и почему.
    public var reasons: [SlowReason: Int] {
        guard let usual else { return [:] }
        var result: [SlowReason: Int] = [:]
        let steady = isLimited
        for (index, sample) in samples.enumerated() {
            guard let fps = sample.fps else { continue }
            if steady, abs(fps - usual) <= 4 { result[.limited, default: 0] += 1; continue }
            guard fps < 25 || Double(fps) < Double(usual) * 0.75 else { continue }
            result[reason(sample, after: index > 0 ? samples[index - 1] : nil), default: 0] += 1
        }
        return result
    }

    /// Кадров мало, но держатся ровно, а процессор свободен: так выглядит предел внутри самой игры.
    private var isLimited: Bool {
        let playing = samples.filter { $0.second > 30 && $0.fps != nil }, speeds = playing.compactMap(\.fps).sorted()
        guard speeds.count >= 6, let usual, usual < 50, limit.map({ abs($0 - usual) > 4 }) ?? true else { return false }
        let busy = playing.map(\.thread).sorted()[playing.count / 2]
        return speeds[speeds.count * 9 / 10] - speeds[speeds.count / 5] <= 4 && busy < 80
    }

    private func reason(_ sample: FrameSample, after previous: FrameSample?) -> SlowReason {
        if sample.second <= 30 { return .start }
        if sample.heat >= 2 { return .heat }
        if sample.pressure >= 4 || previous.map({ sample.swap - $0.swap >= 64 }) == true { return .memory }
        if sample.savesPower { return .power }
        let cores = max(ProcessInfo.processInfo.processorCount, 1)
        if sample.mac - sample.game / cores >= 45 { return .others }
        return sample.thread >= 85 ? .processor : .graphics
    }

    /// Строка для журнала.
    public var note: String? {
        guard let usual else { return nil }
        let sorted = reasons.sorted { $0.value == $1.value ? $0.key.rawValue < $1.key.rawValue : $0.value > $1.value }
        let reasons: [String] = sorted.map { "\($0.key.note) \($0.value)" }
        let playing = samples.filter { $0.fps != nil }
        func most(_ path: KeyPath<FrameSample, Int>) -> Int { samples.map { $0[keyPath: path] }.max() ?? 0 }
        func middle(_ path: KeyPath<FrameSample, Int>) -> Int { playing.map { $0[keyPath: path] }.sorted()[playing.count / 2] }
        let slow = self.reasons.values.reduce(0, +), why = reasons.isEmpty ? "" : " (" + reasons.joined(separator: ", ") + ")"
        let parts: [String] = [
            "обычно \(usual) FPS",
            "просело отрезков по 10 с: \(slow) из \(playing.count)\(why)",
            "рывков \(hitches)",
            picture.map { "картинка \($0)" } ?? "картинка ?",
            "нагрев до \(most(\.heat)) из 3",
            "процессор: игра \(middle(\.game))%, поток \(middle(\.thread))%, Mac \(middle(\.mac))%",
            "видеокарта \(Self.middle(playing.compactMap(\.graphics)).map { "\($0)%" } ?? "?")",
            "память игры до \(most(\.memory)) МБ, подкачка до \(most(\.swap)) МБ",
        ]
        return parts.joined(separator: "; ")
    }

    static func middle(_ values: [Int]) -> Int? { values.isEmpty ? nil : values.sorted()[values.count / 2] }

    /// Для сводки: длинную игру сжимаем, оставляя самые медленные отрезки.
    public func shortened(to limit: Int = 90) -> [FrameSample] {
        guard samples.count > limit else { return samples }
        let size = Double(samples.count) / Double(limit)
        return (0..<limit).compactMap { (part: Int) -> FrameSample? in
            let first = Int(Double(part) * size), last = min(Int(Double(part + 1) * size), samples.count)
            return samples[first..<last].min { (a: FrameSample, b: FrameSample) -> Bool in (a.fps ?? .max) < (b.fps ?? .max) }
        }
    }
}
