import Foundation

/// Параметры запуска игры: строка человека и готовые подсказки.
public enum LaunchArguments {
    /// Делит строку, как Windows: пробелы внутри кавычек остаются. `%command%` нужен только самому Steam, его убираем.
    public static func split(_ text: String) -> [String] {
        var parts: [String] = [], part = "", isQuoted = false, isOpen = false
        for letter in text.prefix(500) where letter == " " || !letter.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
            if letter == "\"" { isQuoted.toggle(); isOpen = true } else if letter == " ", !isQuoted {
                if isOpen { parts.append(part) }
                (part, isOpen) = ("", false)
            } else { part.append(letter); isOpen = true }
        }
        if isOpen { parts.append(part) }
        return parts.filter { !$0.isEmpty && $0.lowercased() != "%command%" }
    }

    /// Подсказка из общего списка годится, только если это обычные ключи: ни путей, ни ссылок, ни кавычек.
    public static func isSafe(_ text: String) -> Bool {
        let parts = text.split(separator: " ")
        guard let first = parts.first, first.first == "-" || first.first == "+", text.count <= 80, parts.count <= 8 else { return false }
        return parts.allSatisfy { part in
            part.range(of: #"^([-+][A-Za-z][A-Za-z0-9_-]*(=[A-Za-z0-9_]+)?|[0-9]+|[A-Za-z0-9_]+)$"#, options: .regularExpression) != nil
        } && !parts.contains { ["exec", "connect", "script", "plugin", "insecure", "rcon", "rcon_password", "password", "log", "condebug"].contains($0.dropFirst().split(separator: "=").first.map { $0.lowercased() } ?? "") }
    }

    public static func contains(_ tip: String, in text: String) -> Bool { range(of: tip, in: split(text)) != nil }

    /// Включает подсказку или убирает её, не трогая остальное.
    public static func toggle(_ tip: String, in text: String) -> String {
        var parts = split(text)
        if let range = range(of: tip, in: parts) {
            parts.removeSubrange(range)
            return join(parts)
        }
        let old = text.trimmingCharacters(in: .whitespaces)
        return old.isEmpty ? tip : old + " " + tip
    }

    private static func join(_ parts: [String]) -> String { parts.map { $0.contains(" ") ? "\"\($0)\"" : $0 }.joined(separator: " ") }

    private static func range(of tip: String, in parts: [String]) -> Range<Int>? {
        let wanted = split(tip)
        guard !wanted.isEmpty, parts.count >= wanted.count else { return nil }
        return (0...parts.count - wanted.count).first { Array(parts[$0..<$0 + wanted.count]) == wanted }.map { $0..<$0 + wanted.count }
    }
}

/// На чём сделана игра: от этого зависит, какие параметры она поймёт. Узнаём по файлам рядом с ней.
public enum GameKind: String, Sendable {
    /// `oldUnity`: до 2017 года, без отдельной `UnityPlayer.dll`. Режимы окна у неё включаются иначе.
    case unity, oldUnity, source, goldSource, unreal

    public init?(folder: URL) {
        let files = FileManager.default, names = Set(((try? files.contentsOfDirectory(atPath: folder.path)) ?? []).map { $0.lowercased() })
        func has(_ path: String) -> Bool { files.fileExists(atPath: folder.appending(path: path).path) }
        if names.contains("unityplayer.dll") { self = .unity }
        else if UnityGame.isUnity(folder) { self = .oldUnity }
        else if has("bin/engine.dll") || has("bin/win64/engine.dll") { self = .source }
        else if names.contains("hw.dll"), names.contains("sw.dll") { self = .goldSource }
        else if names.contains("engine"), has("Engine/Binaries") { self = .unreal }
        else { return nil }
    }
}

/// Как игра занимает экран.
public enum WindowMode: String, Codable, CaseIterable, Sendable { case auto, full, borderless, window }

extension GameKind {
    static let allKinds: [GameKind] = [.unity, .oldUnity, .source, .goldSource, .unreal]
    var isUnity: Bool { self == .unity || self == .oldUnity }

    /// Что эта игра точно понимает. Остального не предлагаем: кнопка, которая ничего не делает, хуже её отсутствия.
    public var windowModes: [WindowMode] {
        switch self {
        case .unity, .oldUnity: [.auto, .full, .borderless, .window]
        case .source, .goldSource, .unreal: [.auto, .full, .window]
        }
    }

    /// `screen`: весь экран, `window`: размер окна. `isReset`: прошлый раз режим выбирал человек, и игра могла его запомнить.
    public func arguments(for mode: WindowMode, screen: (width: Int, height: Int), window: (width: Int, height: Int), isReset: Bool = false) -> [String] {
        func sized(_ size: (width: Int, height: Int)) -> [String] {
            switch self {
            case .unity, .oldUnity: ["-screen-width", "\(size.width)", "-screen-height", "\(size.height)"]
            case .source, .goldSource: ["-w", "\(size.width)", "-h", "\(size.height)"]
            case .unreal: ["-ResX=\(size.width)", "-ResY=\(size.height)"]
            }
        }
        switch (self, mode) {
        case (_, .auto): return isReset ? (isUnity ? ["-screen-fullscreen", "1"] : [self == .goldSource ? "-full" : "-fullscreen"]) + sized(screen) : []
        // Размер говорим всегда: игра помнит прошлый, и после окна осталась бы маленькой и на весь экран.
        case (.unity, .full): return ["-screen-fullscreen", "1"] + sized(screen) + ["-window-mode", "exclusive"]
        case (.unity, .borderless): return ["-screen-fullscreen", "1"] + sized(screen) + ["-window-mode", "borderless"]
        case (.oldUnity, .full): return ["-screen-fullscreen", "1"] + sized(screen)
        case (.oldUnity, .borderless): return ["-popupwindow", "-screen-fullscreen", "0"] + sized(screen)
        case (.unity, .window), (.oldUnity, .window): return ["-screen-fullscreen", "0"] + sized(window)
        case (.goldSource, .full): return ["-full"]
        case (_, .full), (_, .borderless): return ["-fullscreen"]
        case (_, .window): return ["-windowed"] + sized(window)
        }
    }
}

extension LaunchArguments {
    /// Человек сам написал про окно или размер: его слово важнее кнопок.
    public static func setsWindow(_ text: String) -> Bool {
        split(text).contains { part in
            let key = part.lowercased()
            return ["-w", "-h", "-sw", "-full", "-fullscreen", "-window", "-windowed", "-startwindowed", "-popupwindow", "-noborder"].contains(key) || ["-screen-", "-window-mode", "-resx", "-resy"].contains { key.hasPrefix($0) }
        }
    }
}
