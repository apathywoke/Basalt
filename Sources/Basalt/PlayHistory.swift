import AppKit
import Observation
import WindowsEngine

/// Что показала игра на этом Mac. Числа настоящие, а не оценка по требованиям.
@MainActor @Observable
final class PlayHistory {
    struct Record: Codable, Equatable {
        var fps: Int?
        var slowShare = 0.0
        var seconds: Int
        var ended: Date
    }

    struct Summary: Equatable {
        let game: Int
        let record: Record
        var note: Advisor.Note?
    }

    private(set) var records: [Int: Record] = [:]
    /// Итог, который ещё не закрыли.
    var latest: Summary?

    /// Последние запуски каждой игры, новые первыми, и совет после последнего.
    struct Log: Codable, Equatable {
        var sessions: [Int: [Record]] = [:]
        var notes: [Int: Advisor.Note] = [:]
    }

    static let remembered = 20
    private(set) var log = Log()
    private let file: URL
    private var logFile: URL { file.deletingLastPathComponent().appending(path: "sessions.json") }

    func sessions(of game: Int) -> [Record] { log.sessions[game] ?? records[game].map { [$0] } ?? [] }

    /// Совет приняли или прочитали: больше не показываем.
    func clearNote(_ game: Int) {
        guard log.notes[game] != nil else { return }
        log.notes[game] = nil
        saveLog()
    }

    private func saveLog() {
        do { try JSONEncoder().encode(log).write(to: logFile, options: .atomic) } catch { Journal.shared.fail("игра", "запуски не сохранились", error) }
    }

    init(file: URL) {
        self.file = file
        if let data = try? Data(contentsOf: file.deletingLastPathComponent().appending(path: "sessions.json")), let saved = try? JSONDecoder().decode(Log.self, from: data) { log = saved }
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode([Int: Record].self, from: data) { records = saved }
    }

    /// Настоящий FPS с прошлого раза.
    func fps(of game: Int) -> Int? { records[game]?.fps }

    func add(_ game: Int, seconds: Int, fps: Int? = nil, slowShare: Double = 0, note: Advisor.Note? = nil, ended: Date = Date(), now: Date = Date()) {
        // Короткий запуск ничего не говорит ни об игре, ни о скорости.
        guard seconds >= 60 else { return }
        let record = Record(fps: fps, slowShare: slowShare, seconds: seconds, ended: ended)
        log.sessions[game] = Array(([record] + sessions(of: game)).sorted { $0.ended > $1.ended }.prefix(Self.remembered))
        log.notes[game] = note
        // Прошлое измерение лучше, чем никакого.
        records[game] = Record(fps: fps ?? records[game]?.fps, slowShare: fps == nil ? records[game]?.slowShare ?? 0 : slowShare, seconds: seconds, ended: ended)
        if now.timeIntervalSince(ended) < 1800 { latest = Summary(game: game, record: record, note: note) }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        do { try JSONEncoder().encode(records).write(to: file, options: .atomic) } catch { Journal.shared.fail("игра", "итог не сохранился", error) }
        saveLog()
    }
}

/// Следит за играми для Mac: macOS сама сообщает, когда программа открылась и закрылась.
@MainActor
final class MacGames {
    private var open: [String: (since: Date, pids: Set<pid_t>)] = [:]
    private var tokens: [NSObjectProtocol] = []

    /// Обе функции получают папку игры в `steamapps/common`.
    func watch(started: @escaping @MainActor (String) -> Void, ended: @escaping @MainActor (String, Int) -> Void) {
        guard tokens.isEmpty else { return }
        for app in NSWorkspace.shared.runningApplications { launched(app) }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            tokens.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                let isStart = name == NSWorkspace.didLaunchApplicationNotification
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if isStart { if let folder = self.launched(app) { started(folder) } } else if let (folder, seconds) = self.closed(app) { ended(folder, seconds) }
                }
            })
        }
    }

    static func folder(of path: String?) -> String? {
        guard let path, let range = path.range(of: "/steamapps/common/", options: .caseInsensitive) else { return nil }
        return path[range.upperBound...].split(separator: "/").first.map(String.init)
    }

    @discardableResult
    private func launched(_ app: NSRunningApplication) -> String? {
        guard let folder = Self.folder(of: app.bundleURL?.path ?? app.executableURL?.path) else { return nil }
        open[folder, default: (app.launchDate ?? Date(), [])].pids.insert(app.processIdentifier)
        return folder
    }

    /// Игра закончилась, когда закрылась последняя программа из её папки.
    private func closed(_ app: NSRunningApplication) -> (String, Int)? {
        for (folder, game) in open where game.pids.contains(app.processIdentifier) {
            open[folder]?.pids.remove(app.processIdentifier)
            guard open[folder]?.pids.isEmpty == true else { return nil }
            open[folder] = nil
            return (folder, Int(Date().timeIntervalSince(game.since)))
        }
        return nil
    }
}
