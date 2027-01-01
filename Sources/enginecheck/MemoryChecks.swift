import Foundation
@testable import WindowsEngine

/// Память: сколько свободно, кто её занял и сколько нужно игре.
func checkMemoryUse(_ check: (String, Bool) -> Void) {
    let all = MemoryUse.byProgram(), total = Int64(clamping: ProcessInfo.processInfo.physicalMemory), free = MemoryUse.free() ?? -1
    check("память программ читается", all.count > 5 && all.values.allSatisfy { $0 >= 0 } && (MemoryUse.footprint(getpid()) ?? 0) > 1 << 20)
    check("свободной памяти не больше, чем есть", free >= 0 && free < total)
    func trace(_ seconds: Int, _ memory: Int) -> FrameTrace { FrameTrace(text: stride(from: 10, through: seconds, by: 10).map { "\($0)\t600\t10000\t20\t90\t30\t25\t\($0 == 20 ? memory : 500)\t1000\t1\t0\t0" }.joined(separator: "\n")) }
    var known = Appetites()
    known.learn(1, trace(60, 3000))
    check("запоминаем самое большое за игру", known.games[1] == 3000)
    known.learn(1, trace(60, 900))
    check("короткая игра прошлое не уменьшает", known.games[1] == 3000)
    known.learn(1, trace(400, 2000))
    check("долгой верим больше", known.games[1] == 2000)
    known.learn(2, FrameTrace(text: ""))
    check("пустая запись ничего не меняет", known.games[2] == nil)
    known.forget(1)
    check("игра забыта", known.games.isEmpty)
    let gib = Int64(1) << 30
    check("о памяти говорим, только если есть смысл", Appetites.isTight(need: 5 * gib, free: 2 * gib, closable: 2 * gib) && !Appetites.isTight(need: 5 * gib, free: 2 * gib, closable: gib / 4)
        && !Appetites.isTight(need: 2 * gib + gib / 2, free: 2 * gib, closable: 3 * gib) && !Appetites.isTight(need: gib, free: 6 * gib, closable: 3 * gib))
}
