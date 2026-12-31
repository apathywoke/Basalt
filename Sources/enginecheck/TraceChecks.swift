import Foundation
@testable import WindowsEngine

/// Причины падения кадров: по придуманным записям, где причина известна.
func checkTrace(_ check: (String, Bool) -> Void) {
    /// Поля как в Engine/metalbridge.c: по умолчанию спокойная игра на 60 кадрах.
    func line(_ second: Int, fps: Int = 60, gap: Int = 20, game: Int = 90, thread: Int = 50, mac: Int = 25, swap: Int = 1000, pressure: Int = 1, heat: Int = 0, saves: Int = 0) -> String {
        "\(second)\t\(fps * 10)\t10000\t\(gap)\t\(game)\t\(thread)\t\(mac)\t900\t\(swap)\t\(pressure)\t\(heat)\t\(saves)"
    }
    func trace(_ slow: String...) -> FrameTrace { FrameTrace(text: ((4...20).map { line($0 * 10) } + slow).joined(separator: "\n") + "\n") }
    check("ровная игра без причин", trace().reasons.isEmpty && trace().usual == 60 && trace().hitches == 0)
    check("перегрев", trace(line(210, fps: 30, heat: 2)).reasons == [.heat: 1])
    check("не хватило памяти", trace(line(210, fps: 30, swap: 1200)).reasons == [.memory: 1] && trace(line(210, fps: 30, pressure: 4)).reasons == [.memory: 1])
    check("экономия энергии", trace(line(210, fps: 30, saves: 1)).reasons == [.power: 1])
    check("чужие программы", trace(line(210, fps: 30, mac: 90)).reasons == [.others: 1])
    check("не хватило одного ядра", trace(line(210, fps: 30, thread: 97)).reasons == [.processor: 1])
    check("остальное относим к картинке", trace(line(210, fps: 30)).reasons == [.graphics: 1])
    check("загрузка в начале отдельно", FrameTrace(text: (1...20).map { line($0 * 10, fps: $0 < 3 ? 10 : 60, gap: $0 < 3 ? 900 : 20) }.joined(separator: "\n")).reasons == [.start: 2])
    check("рывок заметен и при хорошем среднем", trace(line(210, gap: 400)).hitches == 1 && trace(line(210, gap: 400)).reasons.isEmpty)
    let limited = FrameTrace(text: (1...20).map { line($0 * 10, fps: 25 + $0 % 2) }.joined(separator: "\n"))
    check("ровные 25 при свободном процессоре: предел самой игры", limited.reasons[.limited] == 20 && limited.note?.contains("ограничивает сама игра") == true)
    var chosen = FrameTrace(text: (1...20).map { line($0 * 10, fps: 30) }.joined(separator: "\n"))
    chosen.limit = 30
    check("предел выбрал сам человек: это не просадка", chosen.reasons.isEmpty)
    check("ровные 25 при занятом ядре: предел не при чём", FrameTrace(text: (1...20).map { line($0 * 10, fps: 24, thread: 98) }.joined(separator: "\n")).reasons[.limited] == nil)
    check("испорченные строки пропускаются", FrameTrace(text: "мусор\n1\t2\n" + line(10) + "\n").samples.count == 1 && FrameTrace(text: "").note == nil)
    let long = FrameTrace(text: (1...1000).map { line($0 * 10, fps: $0 == 500 ? 5 : 60) }.joined(separator: "\n"))
    check("длинная игра сжимается, провал остаётся", long.shortened().count == 90 && long.shortened().contains { $0.fps == 5 })
}
