import Foundation

/// Что разработчик просит от видеокарты. Берётся с открытой страницы игры в магазине Steam, без аккаунта.
public struct Requirements: Codable, Equatable, Sendable {
    public var minimum: String?
    public var recommended: String?
    /// Версия DirectX из минимальных требований.
    public var directX: Int?
    public var fetched: Date

    public init(minimum: String? = nil, recommended: String? = nil, directX: Int? = nil, fetched: Date = Date()) {
        (self.minimum, self.recommended, self.directX, self.fetched) = (minimum, recommended, directX, fetched)
    }

    public enum Failure: Error {
        /// Магазин просит подождать или недоступен.
        case unavailable
    }

    public static func fetch(_ id: Int) async throws -> Requirements {
        let url = URL(string: "https://store.steampowered.com/api/appdetails?appids=\(id)&filters=basic&l=english")!
        let (data, response) = try await session.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200, let result = parse(data, id: id) else { throw Failure.unavailable }
        return result
    }

    /// Без куки и кеша: магазин видит только номер игры.
    private static let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.httpShouldSetCookies = false
        settings.timeoutIntervalForRequest = 15
        return URLSession(configuration: settings)
    }()

    /// `nil`, если ответ не похож на ответ магазина. Игру, которой в магазине уже нет, считаем игрой без требований.
    public static func parse(_ data: Data, id: Int) -> Requirements? {
        guard let answer = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let entry = answer[String(id)] as? [String: Any], let found = entry["success"] as? Bool else { return nil }
        // Пустые требования магазин отдаёт массивом, а не словарём.
        guard found, let texts = (entry["data"] as? [String: Any])?["pc_requirements"] as? [String: String] else { return Requirements() }
        let minimum = plain(texts["minimum"]), recommended = plain(texts["recommended"])
        return Requirements(minimum: graphics(minimum), recommended: graphics(recommended), directX: directX(minimum))
    }

    private static func plain(_ html: String?) -> [String] {
        var text = html ?? ""
        for (pattern, value) in [("<br\\s*/?>|</li>|</p>", "\n"), ("<[^>]+>", ""), ("&nbsp;", " "), ("&(reg|trade|copy);", ""), ("&amp;", "&"), ("&quot;", "\"")] {
            text = text.replacingOccurrences(of: pattern, with: value, options: .regularExpression)
        }
        return text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private static func graphics(_ lines: [String]) -> String? {
        let labelled = lines.first { $0.range(of: "^(graphics|video ?card|video)\\s*:", options: [.regularExpression, .caseInsensitive]) != nil }
        let line = labelled ?? lines.first { $0.range(of: "video card|graphics|geforce|radeon", options: [.regularExpression, .caseInsensitive]) != nil }
        guard var line else { return nil }
        while let label = line.range(of: "^(minimum|recommended|graphics|video ?card|video)\\s*:\\s*", options: [.regularExpression, .caseInsensitive]) {
            line.removeSubrange(label)
        }
        return line.isEmpty ? nil : String(line.prefix(300))
    }

    private static func directX(_ lines: [String]) -> Int? {
        for line in lines {
            guard let range = line.range(of: "directx[^0-9]{0,24}[0-9]+", options: [.regularExpression, .caseInsensitive]),
                  let version = Int(line[range].reversed().prefix { $0.isNumber }.reversed().map(String.init).joined()) else { continue }
            if (7...12).contains(version) { return version }
        }
        return nil
    }
}
