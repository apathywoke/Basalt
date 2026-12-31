import CoreGraphics
import Foundation

/// Видно ли окно Steam, в котором можно войти. В первый запуск после установки его встроенный браузер бывает медленным: Steam
/// считает, что он завис, перезапускает его, и окно может не появиться совсем, хотя сам Steam работает.
public enum SteamWindow: Equatable, Sendable {
    /// Steam ещё обновляется или только открылся.
    case preparing
    /// Браузер запущен, а окна всё нет. `restarted`: Steam уже счёл его зависшим и запустил заново.
    case loading(since: Date, restarted: Date? = nil)
    case shown

    /// Окна ждали достаточно. После перезапуска браузера оно либо появляется за несколько секунд, либо не появляется совсем.
    public func isStuck(at now: Date, patience: TimeInterval) -> Bool {
        guard case .loading(let since, let restarted) = self else { return false }
        return now.timeIntervalSince(since) >= patience || restarted.map { now.timeIntervalSince($0) >= patience / 2 } == true
    }
}

extension WindowsSteam {
    /// `since`: когда открыли нынешний Steam. Записи прошлых запусков не считаются.
    func window(since: Date) -> SteamWindow {
        let logs = home.steam.appending(path: "logs")
        return Self.window(pages: Self.tail(of: logs.appending(path: "steamui_html.txt")), login: Self.tail(of: logs.appending(path: "steamui_login.txt")), since: since)
    }

    private static func tail(of file: URL) -> String {
        guard let handle = try? FileHandle(forReadingFrom: file), let end = try? handle.seekToEnd() else { return "" }
        defer { try? handle.close() }
        try? handle.seek(toOffset: end > 30_000 ? end - 30_000 : 0)
        return (try? handle.readToEnd()).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    /// Новый Steam может вести журнал иначе. Поэтому перед тем как решить, что окна нет, смотрим на сам экран: иначе закрыли бы его под руками.
    /// Считаем только окна встроенного браузера: вход показывает он, а заставку при запуске рисует сам steam.exe.
    static func isOnScreen(_ programs: [(pid_t, String)]) -> Bool {
        let pids = Set(programs.filter { program(in: $0.1) == "steamwebhelper" }.map(\.0))
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.contains { window in
            guard let owner = window[kCGWindowOwnerPID as String] as? pid_t, pids.contains(owner), window[kCGWindowLayer as String] as? Int == 0,
                  window[kCGWindowAlpha as String] as? Double ?? 1 > 0, let frame = (window[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) }) else { return false }
            return frame.width >= 300 && frame.height >= 200
        }
    }

    /// Для проверок: видно ли сейчас хоть одно окно этого Steam.
    public func hasWindowOnScreen() -> Bool { Self.isOnScreen(commands()) }

    static func window(pages: String, login: String, since: Date) -> SteamWindow {
        // В журналах Steam время с точностью до секунды.
        let start = since.addingTimeInterval(-1)
        func dates(_ text: String, _ mark: String) -> [Date] {
            text.split(whereSeparator: \.isNewline).filter { $0.contains(mark) }.compactMap(date).filter { $0 >= start }
        }
        let started = dates(pages, "] Started webhelper process")
        guard let last = started.last else { return .preparing }
        let shown = (dates(pages, "] PopupHTMLWindow") + dates(login, "SetLoginState")).max()
        // Браузер перезапустили: окно, которое было до этого, пропало вместе с ним.
        if let shown, shown >= last { return .shown }
        let first = shown.flatMap { seen in started.first { $0 > seen } } ?? started[0]
        // Без окна браузер запускали не раз, или окно было, но пропало при перезапуске.
        return .loading(since: first, restarted: last > first || shown != nil ? last : nil)
    }

    /// [2026-12-31 15:22:40] …
    static func date(of line: Substring) -> Date? {
        guard line.hasPrefix("["), let end = line.firstIndex(of: "]") else { return nil }
        return clock.date(from: String(line[line.index(after: line.startIndex)..<end]))
    }

    private static let clock: DateFormatter = {
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return clock
    }()
}
