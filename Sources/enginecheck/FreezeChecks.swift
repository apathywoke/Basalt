import Foundation
@testable import WindowsEngine

/// Причины замираний. Первые четыре строки записаны на сцене, которая замирает нарочно (Engine/tests, FREEZE).
func checkFreezes(_ check: (String, Bool) -> Void) {
    let trace = FrameTrace(text: """
    freeze\t10\t667\t707\t0\t0\t0\t4\t0\t0
    freeze\t10\t352\t139\t0\t0\t640\t102\t0\t16
    freeze\t10\t476\t707\t479\t100\t0\t25\t0\t19
    freeze\t10\t672\t14\t0\t0\t0\t100\t0\t-2
    freeze\t20\t3000\t900\t40\t3\t200\t900\t1400\t1500
    10\t483\t10000\t672\t24\t2\t25\t111\t1235\t1\t0\t0\t26
    """)
    check("причины замираний различаются", trace.freezes.map(\.cause) == [.game, .disk, .graphics, .unknown, .memory])
    check("отрезки по 10 секунд при этом читаются как раньше", trace.samples.count == 1 && trace.samples.first?.gap == 672)
    check("в журнал идёт самое долгое", trace.freezeNote?.hasPrefix("замираний 5: нехватка памяти 3000 мс") == true && FrameTrace(text: "").freezeNote == nil)
    check("испорченную строку пропускаем", FrameTrace(text: "freeze\t10\tx\nfreeze\t1\t2").freezes.isEmpty)
}
