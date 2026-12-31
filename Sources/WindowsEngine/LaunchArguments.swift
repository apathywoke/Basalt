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
    case unity, source, goldSource, unreal

    public init?(folder: URL) {
        let files = FileManager.default, names = Set(((try? files.contentsOfDirectory(atPath: folder.path)) ?? []).map { $0.lowercased() })
        func has(_ path: String) -> Bool { files.fileExists(atPath: folder.appending(path: path).path) }
        if names.contains("unityplayer.dll") || UnityGame(folder: folder) != nil { self = .unity }
        else if has("bin/engine.dll") || has("bin/win64/engine.dll") { self = .source }
        else if names.contains("hw.dll"), names.contains("sw.dll") { self = .goldSource }
        else if names.contains("engine"), has("Engine/Binaries") { self = .unreal }
        else { return nil }
    }
}
