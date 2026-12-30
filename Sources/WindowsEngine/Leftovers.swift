import Darwin
import Foundation

/// Что остаётся работать после игры и как это убрать, не трогая Steam.
extension WindowsSteam {
    /// Имя программы маленькими буквами: «unitycrashhandler64».
    static func program(in command: String) -> String? {
        guard let end = command.lowercased().range(of: ".exe") else { return nil }
        return command.lowercased()[..<end.lowerBound].split(whereSeparator: { $0 == "\\" || $0 == "/" }).last.map(String.init)
    }

    /// Сборщики отчётов о сбоях живут в папке игры и порой зависают после неё. Пока остались только они, игра уже закрыта.
    static func isHelper(_ command: String) -> Bool {
        guard let name = program(in: command) else { return false }
        return ["crashhandler", "crashpad", "crashreport", "crashsender", "errorreport", "bugsplat"].contains { name.contains($0) }
    }

    /// Не Steam и не служба Windows: значит, пришло с игрой.
    static func belongsToGame(_ command: String) -> Bool {
        let lower = command.lowercased()
        guard let end = lower.range(of: ".exe") else { return false }
        let path = lower[..<end.lowerBound]
        // Общие библиотеки Steam ставит сам, прерывать его нельзя.
        if path.contains("\\steamapps\\common\\") { return !path.contains("\\steamworks shared\\") }
        return !path.contains(":\\windows\\") && !path.contains("\\steam\\")
    }

    private static func started(_ pid: pid_t) -> Date? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return Date(timeIntervalSince1970: Double(info.pbi_start_tvsec))
    }

    func leftovers(of game: DateInterval) -> [pid_t] {
        commands().filter { Self.belongsToGame($0.1) }.map(\.0).filter { pid in Self.started(pid).map(game.contains) == true }
    }

    /// Завершает то, что игра открыла и не закрыла. Возвращает, сколько процессов убрали.
    @discardableResult
    public func clean(after game: DateInterval) async -> Int {
        let found = leftovers(of: game)
        guard !found.isEmpty else { return 0 }
        for pid in found { kill(pid, SIGTERM) }
        try? await Task.sleep(for: .seconds(3))
        for pid in leftovers(of: game) where found.contains(pid) { kill(pid, SIGKILL) }
        return found.count
    }

    /// Закрывает Steam и все службы Windows. Сначала вежливо: Steam успеет отправить сохранения в облако.
    public func quitCompletely() async {
        if status().isRunning {
            await quit()
            for _ in 0..<25 where status().isRunning { try? await Task.sleep(for: .seconds(1)) }
        }
        await home.stop()
    }

    /// Сколько процессов работает и сколько памяти они занимают вместе.
    public func load() -> (count: Int, memory: Int64) {
        let pids = commands().map(\.0)
        let memory = pids.reduce(Int64(0)) { sum, pid in
            var usage = rusage_info_v2()
            let result = withUnsafeMutablePointer(to: &usage) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) } }
            return sum + (result == 0 ? Int64(usage.ri_phys_footprint) : 0)
        }
        return (pids.count, memory)
    }
}
