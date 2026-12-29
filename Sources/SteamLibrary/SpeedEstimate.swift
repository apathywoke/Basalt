import Foundation

/// Чего игра требует от видеокарты, одним числом.
public struct GraphicsNeed: Equatable, Sendable {
    public enum Basis: Sendable { case recommended, minimum, rough }

    public let index: Double
    public let basis: Basis
    /// Строка из магазина, по которой посчитано.
    public let source: String

    public init?(_ requirements: Requirements) {
        // Карту с поддержкой DirectX 11 слабее этой не бывает, а сетевые игры забывают обновлять требования.
        let floor: Double = switch requirements.directX { case 12: 35; case 11: 18; case 10: 6; default: 0 }
        let texts: [(String?, Basis)] = [(requirements.recommended, .recommended), (requirements.minimum, .minimum)]
        for (text, basis) in texts {
            guard let text, let index = GraphicsCards.index(in: text) else { continue }
            (self.index, self.basis, source) = (max(index, floor), basis, text)
            return
        }
        for (text, _) in texts {
            guard let text, let index = GraphicsCards.index(memoryIn: text) else { continue }
            (self.index, basis, source) = (max(index, floor), .rough, text)
            return
        }
        guard floor > 6 else { return nil }
        (index, basis, source) = (floor, .rough, "DirectX \(requirements.directX ?? 11)")
    }
}

/// Видеоядра Mac в тех же единицах, что и `GraphicsCards`.
public struct MacGraphics: Equatable, Sendable {
    public let index: Double

    /// `chip` вида «Apple M2 Pro».
    public init(chip: String, cores: Int) {
        let generation = chip.split(separator: " ").compactMap { word in word.first == "M" ? Int(word.dropFirst()) : nil }.first ?? 1
        let perCore: Double = switch generation { case ...1: 8.3; case 2: 9.3; case 3: 10.5; case 4: 12.5; default: 16 }
        index = perCore * pow(Double(max(cores, 1)), 0.99)
    }
}

/// Примерный FPS на средних настройках. Это оценка: разброс в полтора-два раза обычен.
public enum SpeedEstimate {
    public static func fps(_ need: GraphicsNeed, mac: MacGraphics, isNative: Bool, screen: (width: Double, height: Double)) -> Int {
        // Windows-игра теряет часть скорости на переводе команд процессора и видеокарты.
        let power = mac.index * (isNative ? 0.9 : 0.65)
        // Рекомендуемая карта даёт около 60 на высоких в Full HD, минимальная около 30 на низких.
        let base = need.basis == .recommended ? 72.0 : 40.0
        let pixels = pow(1920 * 1080 / max(screen.width * screen.height, 1), 0.8)
        let value = base * pow(power / need.index, 0.75) * pixels
        return Int((value / 5).rounded()) * 5
    }

    /// Выше этого точность не важна: экраны Mac показывают 60 или 120 кадров.
    public static let ceiling = 120
}
