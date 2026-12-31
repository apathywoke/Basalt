import Foundation

/// Одна сыгранная игра. Записывает её Engine/metalbridge.c, пока игра идёт.
public struct PlayedSession: Equatable, Sendable {
    /// Папка игры в `steamapps/common`, маленькими буквами.
    public let folder: String
    public let ended: Date
    public let seconds: Int
    /// Среднее число кадров за то время, когда игра что-то показывала.
    public let fps: Int?
    /// Доля времени, когда кадров было меньше 25.
    public let slowShare: Double
    let frames: Int
    /// Что происходило с Mac во время игры.
    public var trace = FrameTrace(text: "")

    /// Поля: папка, начало, секунд всего, миллисекунд с картинкой, кадров, медленных секунд.
    init?(line: String, ended: Date) {
        let fields = line.trimmingCharacters(in: .newlines).components(separatedBy: "\t")
        guard fields.count == 6, !fields[0].isEmpty, Int(fields[1]) != nil, let seconds = Int(fields[2]),
              let active = Double(fields[3]), let frames = Int(fields[4]), let slow = Double(fields[5]) else { return nil }
        folder = fields[0].lowercased()
        (self.ended, self.seconds, self.frames) = (ended, seconds, frames)
        // За полминуты среднее ещё ничего не говорит.
        fps = active >= 30_000 ? Int((Double(frames) * 1000 / active).rounded()) : nil
        slowShare = active > 0 ? min(slow * 1000 / active, 1) : 0
    }
}

extension WindowsSteam {
    /// Забирает записи закончившихся игр: каждая отдаётся один раз. Идущие не трогает.
    public func takeSessions() -> [PlayedSession] {
        let files = (try? FileManager.default.contentsOfDirectory(at: home.played, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        var best: [String: PlayedSession] = [:]
        for file in files where file.pathExtension == "txt" {
            guard let pid = pid_t(file.deletingPathExtension().lastPathComponent), kill(pid, 0) != 0 else { continue }
            let details = file.deletingPathExtension().appendingPathExtension("trace")
            defer { for old in [file, details] { try? FileManager.default.removeItem(at: old) } }
            guard let data = try? Data(contentsOf: file),
                  let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  var session = PlayedSession(line: String(decoding: data, as: UTF8.self), ended: date) else { continue }
            session.trace = FrameTrace(text: (try? String(contentsOf: details, encoding: .utf8)) ?? "")
            // У игры бывает несколько процессов с картинкой, например своё окно запуска. Берём главный.
            if session.frames > best[session.folder]?.frames ?? -1 { best[session.folder] = session }
        }
        return Array(best.values)
    }
}
