import Darwin
import Foundation

/// Память Mac: сколько свободно и сколько занимает каждая программа. Числа те же, что в «Мониторинге системы».
public enum MemoryUse {
    private typealias Owner = @convention(c) (pid_t) -> pid_t
    /// Чей это помощник. Вкладки Safari и Chrome работают отдельными процессами, а человеку важна программа целиком.
    /// Функция системная, но не описана: если её не станет, посчитаем только главный процесс.
    private static let owner = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid").map { unsafeBitCast($0, to: Owner.self) }

    /// Байты по программам вместе с помощниками. Чужих и системных процессов здесь нет: их память нам не видна.
    public static func byProgram() -> [pid_t: Int64] {
        var pids = [pid_t](repeating: 0, count: 8192), result: [pid_t: Int64] = [:]
        let count = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        for pid in pids.prefix(max(count, 0)) where pid > 0 {
            guard let bytes = footprint(pid) else { continue }
            let main = owner?(pid) ?? pid
            result[main > 0 ? main : pid, default: 0] += bytes
        }
        return result
    }

    static func footprint(_ pid: pid_t) -> Int64? {
        var usage = rusage_info_v2()
        let result = withUnsafeMutablePointer(to: &usage) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) } }
        return result == 0 ? Int64(clamping: usage.ri_phys_footprint) : nil
    }

    /// Всё, что не занято программами и системой. Кеш файлов считаем свободным: macOS отдаст его сразу.
    public static func free() -> Int64? {
        var stats = vm_statistics64(), count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) } }
        guard result == KERN_SUCCESS else { return nil }
        let pages = Int64(stats.internal_page_count) - Int64(stats.purgeable_count) + Int64(stats.wire_count) + Int64(stats.compressor_page_count)
        return max(Int64(clamping: ProcessInfo.processInfo.physicalMemory) - pages * Int64(getpagesize()), 0)
    }
}

/// Сколько памяти игры брали в прошлые разы, МБ.
public struct Appetites: Codable, Equatable, Sendable {
    public private(set) var games: [Int: Int]
    public init(_ games: [Int: Int] = [:]) { self.games = games }

    /// После долгой игры верим ей: новая версия или другие настройки могли всё поменять. Короткая видела не всё, она может только прибавить.
    public mutating func learn(_ game: Int, _ trace: FrameTrace) {
        guard let most = trace.samples.map(\.memory).max(), most > 0, let last = trace.samples.last else { return }
        games[game] = last.second >= 300 ? most : max(most, games[game] ?? 0)
    }

    public mutating func forget(_ game: Int) { games[game] = nil }

    /// Стоит ли говорить о памяти перед игрой. Мелочь не повод отвлекать, и закрыть должно быть что.
    public static func isTight(need: Int64, free: Int64, closable: Int64) -> Bool {
        need - free >= 1 << 30 && closable >= 500 << 20
    }
}
