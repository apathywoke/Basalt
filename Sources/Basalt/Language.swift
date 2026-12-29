import Foundation
import Observation

/// Язык интерфейса. Русские тексты в коде служат ключами, переводы лежат в Translations.swift.
enum AppLanguage: String, Codable, CaseIterable {
    case system, russian, english, german

    /// Каждый язык назван на нём самом, чтобы свой можно было найти в любом интерфейсе.
    var title: String {
        switch self {
        case .system: tr("Как в системе")
        case .russian: "Русский"
        case .english: "English"
        case .german: "Deutsch"
        }
    }

    /// Язык, на котором показывать тексты. Для системного берём первый знакомый из списка языков Mac.
    func resolved(preferred: [String] = systemLanguages) -> AppLanguage {
        guard self == .system else { return self }
        for name in preferred {
            switch name.prefix(2) {
            case "ru": return .russian
            case "en": return .english
            case "de": return .german
            default: continue
            }
        }
        return .english
    }

    /// Языки самого Mac, без того, что Basalt записал для своего меню.
    static var systemLanguages: [String] {
        UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleLanguages"] as? [String] ?? Locale.preferredLanguages
    }

    /// Код для меню macOS и папок `.lproj`. У системного языка своего кода нет.
    var code: String? {
        switch self {
        case .system: nil
        case .russian: "ru"
        case .english: "en"
        case .german: "de"
        }
    }
}

/// Текущий язык. Экраны, которые показывают тексты, перерисовываются сами, когда он меняется.
@Observable
final class Translator: @unchecked Sendable {
    static let shared = Translator()

    /// Меняется только из главного потока.
    private(set) var language = AppLanguage.russian

    func use(_ language: AppLanguage) {
        let new = language.resolved()
        if new != self.language { self.language = new }
    }

    var locale: Locale {
        switch language {
        case .english: Locale(identifier: "en_GB")
        case .german: Locale(identifier: "de_DE")
        default: Locale(identifier: "ru_RU")
        }
    }

    func text(_ key: String) -> String {
        switch language {
        case .english: Translations.table[key]?.english ?? key
        case .german: Translations.table[key]?.german ?? key
        default: key
        }
    }
}

/// Литерал с подстановками: «Удалить «\(name)»?» превращается в ключ «Удалить «{1}»?» и отдельное значение.
struct Phrase: ExpressibleByStringInterpolation {
    struct StringInterpolation: StringInterpolationProtocol {
        var key = "", values: [String] = []
        init(literalCapacity: Int, interpolationCount: Int) {}
        mutating func appendLiteral(_ literal: String) { key += literal }
        mutating func appendInterpolation(_ value: some CustomStringConvertible) {
            values.append(value.description)
            key += "{\(values.count)}"
        }
    }

    let key: String, values: [String]
    init(stringLiteral value: String) { (key, values) = (value, []) }
    init(stringInterpolation: StringInterpolation) { (key, values) = (stringInterpolation.key, stringInterpolation.values) }
}

/// Текст на выбранном языке.
func tr(_ phrase: Phrase) -> String {
    var text = Translator.shared.text(phrase.key)
    // С конца, чтобы подставленное значение само не приняли за место подстановки.
    let places = phrase.values.enumerated().compactMap { index, value in text.range(of: "{\(index + 1)}").map { ($0, value) } }
    for (range, value) in places.sorted(by: { $0.0.lowerBound > $1.0.lowerBound }) { text.replaceSubrange(range, with: value) }
    return text
}

/// То же для текста, который пришёл готовой строкой.
func tr(ready key: String) -> String { Translator.shared.text(key) }
