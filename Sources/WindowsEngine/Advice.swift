import Foundation

/// Что поменять после игры. Советуем, только если причина видна из замеров, и не больше одного за раз.
public enum Advice: String, Codable, CaseIterable, Sendable {
    /// Mac перегрелся: меньше кадров, меньше тепла.
    case cooler
    /// Не хватило памяти: помогут закрытые программы, а не настройки.
    case memory
    /// Не успевает видеокарта: картинка поменьше.
    case smaller
    /// Кадры скачут, а 30 игра держит всегда.
    case steady

    /// Предел в 30 кадров предлагают два совета.
    public var limitsFrames: Bool { self == .cooler || self == .steady }
}

/// Коротко об игре: этого хватает и для совета, и чтобы потом сказать, помог ли он.
public struct PlayFacts: Codable, Equatable, Sendable {
    /// Обычный FPS и FPS в худшей пятой части игры. Первые полминуты, загрузка, не в счёт.
    public let middle: Int, low: Int, high: Int
    public let isHot: Bool, lacksMemory: Bool
    let graphics: Int?, thread: Int, limit: Int?

    /// `nil`: игра шла меньше полутора минут, судить рано.
    public init?(_ trace: FrameTrace) {
        let playing = trace.samples.filter { $0.second > 30 && $0.fps != nil }, speeds = playing.compactMap(\.fps).sorted()
        guard speeds.count >= 6 else { return nil }
        (low, middle, high) = (speeds[speeds.count / 5], speeds[speeds.count / 2], speeds[speeds.count * 4 / 5])
        isHot = playing.filter { $0.heat >= 2 }.count >= 3
        let starved = zip(playing, playing.dropFirst()).filter { $1.pressure >= 4 || $1.swap - $0.swap >= 64 }.count
        lacksMemory = starved >= 3 && starved * 4 >= playing.count
        graphics = FrameTrace.middle(playing.compactMap(\.graphics))
        thread = FrameTrace.middle(playing.map(\.thread)) ?? 0
        limit = trace.limit
    }

    /// `canShrink`: картинку можно сделать ещё меньше. `canLimit`: предел кадров на эту игру действует.
    public func advice(canShrink: Bool, canLimit: Bool) -> Advice? {
        let canLimit = canLimit && (limit ?? .max) > 30
        if isHot, canLimit { return .cooler }
        if lacksMemory { return .memory }
        // Упёрлась в предел, который выбрал человек: всё идёт как задумано.
        if let limit, middle >= limit - 3 { return nil }
        if canShrink, let graphics, graphics >= 85, thread < 90, middle < 50 { return .smaller }
        if canLimit, low >= 28, low < 45, high - low >= 12 { return .steady }
        return nil
    }

    /// Помог ли совет. `before`: та же игра до него.
    public func proves(_ advice: Advice, before: PlayFacts) -> Bool {
        switch advice {
        case .smaller: middle * 10 >= before.middle * 11
        case .steady: low >= 27 && high - low < 12
        case .cooler: !isHot
        case .memory: !lacksMemory
        }
    }
}
