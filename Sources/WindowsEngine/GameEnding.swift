import Darwin
import Foundation

/// Чем кончилась игра: закрылась сама, упала или перестала отвечать.
extension WindowsSteam {
    public enum Ending: Equatable, Sendable {
        /// Закрылась по просьбе.
        case closed
        /// Не ответила, и её пришлось остановить.
        case forced
        /// Не получилось даже так.
        case stuck
    }

    /// Процессы игры: всё из её папки и то, что она открыла за время игры.
    private func processes(of folder: String, since: Date) -> [(pid_t, String)] {
        commands().filter { pid, command in
            let lower = command.lowercased()
            if lower.contains("\\steamapps\\common\\\(folder)\\") { return true }
            if Self.isRelative(lower), Self.gameFolder(in: Self.currentFolder(of: pid)) == folder { return true }
            // Другую игру, которую открыли тем временем, не трогаем.
            if lower.contains("\\steamapps\\common\\") || Self.isRelative(lower) && Self.gameFolder(in: Self.currentFolder(of: pid)) != nil { return false }
            return Self.belongsToGame(command) && Self.started(pid).map { $0 >= since } == true
        }
    }

    /// Сначала просим закрыться, как крестиком окна, и ждём. Не ответила за отведённое время: останавливаем.
    public func endGame(_ folder: String, since: Date, patience: Double = 15) async -> Ending {
        func isOpen() -> Bool { processes(of: folder, since: since).contains { !Self.isHelper($0.1) } }
        let names = Set(processes(of: folder, since: since).filter { !Self.isHelper($0.1) }.compactMap { Self.program(in: $0.1) })
        guard !names.isEmpty else { return .closed }
        let home = home, deadline = Date() + patience
        let request = Task.detached { _ = try? await home.run(["taskkill"] + names.sorted().flatMap { ["/IM", "\($0).exe"] }, seconds: patience) }
        while Date() < deadline {
            if !isOpen() { return .closed }
            try? await Task.sleep(for: .milliseconds(500))
        }
        request.cancel()
        // Могла закрыться в последний миг.
        if !isOpen() { return .closed }
        for signal in [SIGTERM, SIGKILL] {
            for (pid, _) in processes(of: folder, since: since) { kill(pid, signal) }
            for _ in 0..<6 where isOpen() { try? await Task.sleep(for: .milliseconds(500)) }
        }
        return isOpen() ? .stuck : .forced
    }

    // MARK: Код выхода

    /// С какими кодами закрылись программы игры. Их записывает сам Steam.
    public func exitCodes(of id: Int, since: Date) -> [Int] {
        let file = home.steam.appending(path: "logs/gameprocess_log.txt")
        guard let data = try? Data(contentsOf: file) else { return [] }
        return Self.exitCodes(in: String(decoding: data.suffix(60_000), as: UTF8.self), id: id, since: since)
    }

    static func exitCodes(in log: String, id: Int, since: Date) -> [Int] {
        // [2026-12-29 21:45:00] AppID 223710 no longer tracking PID 2956, exit code 0
        return log.split(whereSeparator: \.isNewline).compactMap { line in
            guard line.contains("] AppID \(id) no longer tracking"), let date = date(of: line), date >= since.addingTimeInterval(-1),
                  let code = line.range(of: "exit code ")?.upperBound else { return nil }
            return Int(line[code...].trimmingCharacters(in: .whitespaces))
        }
    }

    /// Так Windows отмечает падение: ошибка памяти, необработанное исключение, аварийная остановка. Обычная единица сюда не входит:
    /// многие игры возвращают её и при нормальном выходе.
    public static func isCrash(_ code: Int) -> Bool {
        let bits = UInt32(truncatingIfNeeded: code)
        // Закрыли вместе с консолью или вернули просто -1.
        if bits == 0xC000_013A || bits == .max { return false }
        return bits == 3 || [0x8, 0xC, 0xE].contains(bits >> 28)
    }

    // MARK: Кадры

    /// Сколько кадров показала идущая игра и какая программа их рисует. `nil`: она ещё ничего не показывала.
    public func framesShown(in folder: String) -> (frames: Int, pid: pid_t)? {
        let files = (try? FileManager.default.contentsOfDirectory(at: home.played, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { file in
            guard file.pathExtension == "txt", let pid = pid_t(file.deletingPathExtension().lastPathComponent), kill(pid, 0) == 0,
                  let data = try? Data(contentsOf: file), let session = PlayedSession(line: String(decoding: data, as: UTF8.self), ended: .now), session.folder == folder else { return nil }
            return (session.frames, pid)
        }.max { $0.0 < $1.0 }
    }

}

/// Замечает, что игра перед глазами, а картинка не меняется. Свёрнутая игра кадров не рисует, это не считается.
public struct HangWatch: Sendable {
    public static let patience: TimeInterval = 15
    private var frames: Int?
    private var since: Date?
    private var checked: Date?
    public private(set) var isHung = false

    public init() {}

    public mutating func add(frames new: Int?, isInFront: Bool, at now: Date) {
        // Mac спал или проверки надолго прервались: отсчёт начинаем заново.
        let isBroken = checked.map { now.timeIntervalSince($0) > 20 } ?? true
        checked = now
        guard let new else { return }
        if new != frames {
            (frames, since, isHung) = (new, now, false)
        } else if isHung { return } else if !isInFront || isBroken {
            since = now
        } else if let since, now.timeIntervalSince(since) >= Self.patience { isHung = true }
    }
}
