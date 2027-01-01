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
    // Советы: по кадрам, видеокарте, нагреву и памяти.
    func play(_ speeds: [Int], graphics: Int = 60, thread: Int = 30, heat: Int = 0, swapStep: Int = 0, limit: Int? = nil) -> PlayFacts? {
        var trace = FrameTrace(text: speeds.enumerated().map { line(40 + $0 * 10, fps: $1, thread: thread, swap: 1000 + $0 * swapStep, heat: heat) + "\t\(graphics)" }.joined(separator: "\n"))
        trace.limit = limit
        return PlayFacts(trace)
    }
    func advice(_ facts: PlayFacts?, shrink: Bool = true, limit: Bool = true) -> Advice? { facts?.advice(canShrink: shrink, canLimit: limit) }
    let even = Array(repeating: 38, count: 10), jumpy = [30, 31, 52, 33, 55, 54, 31, 53, 56, 32]
    check("видеокарта не успевает: картинка поменьше", advice(play(even, graphics: 97)) == .smaller)
    check("меньше уже некуда или игра не умеет: молчим", advice(play(even, graphics: 97), shrink: false) == nil)
    check("видеокарта свободна, кадры ровные: причина неясна, молчим", advice(play(even, graphics: 40)) == nil)
    check("не успевает процессор: картинка не поможет, молчим", advice(play(even, graphics: 97, thread: 98)) == nil)
    check("плавная игра без советов", advice(play(Array(repeating: 59, count: 10), graphics: 97)) == nil)
    check("кадры скачут: предел 30", advice(play(jumpy, thread: 98)) == .steady && advice(play(jumpy, thread: 98), limit: false) == nil)
    check("меню быстрее уровня: это не скачки", advice(play([38, 35, 39, 37, 39, 58, 56, 57, 39, 38], thread: 98)) == nil)
    check("30 игра не держит: предел не советуем", advice(play([18, 20, 45, 19, 50, 48, 17, 46, 49, 20], thread: 98)) == nil)
    check("перегрев важнее всего", advice(play(even, graphics: 97, heat: 2)) == .cooler && advice(play(even, heat: 2, limit: 30)) == nil)
    check("не хватило памяти", advice(play(even, graphics: 97, swapStep: 100)) == .memory)
    // Как в The Forest 01.01.2027: сначала хватало, потом игра разом заняла почти всё.
    func grows(to memory: Int, swap: Int, installed: Int) -> PlayFacts? {
        PlayFacts(FrameTrace(text: (0..<12).map { "\(40 + $0 * 10)\t\($0 < 6 ? 420 : 360)\t10000\t40\t215\t53\t42\t\($0 < 6 ? 3400 : memory)\t\($0 < 6 ? 2500 : swap)\t2\t0\t0\t75" }.joined(separator: "\n")), installed: installed)
    }
    check("память кончилась разом", advice(grows(to: 5400, swap: 4500, installed: 8192)) == .memory)
    check("на Mac с большой памятью та же игра её не просит", advice(grows(to: 5400, swap: 4500, installed: 24576)) == nil)
    check("игра большая, но подкачка не росла: молчим", advice(grows(to: 5400, swap: 2600, installed: 8192)) == nil)
    check("игра держит выбранный предел: молчим", advice(play(Array(repeating: 30, count: 10), graphics: 97, limit: 30)) == nil)
    check("короткая игра ничего не доказывает", play([30, 30, 30]) == nil)
    let was = play(even, graphics: 97)!
    check("помогло или нет, решают кадры", play(Array(repeating: 52, count: 10))!.proves(.smaller, before: was) && !play(Array(repeating: 39, count: 10))!.proves(.smaller, before: was)
        && play(Array(repeating: 30, count: 10), limit: 30)!.proves(.steady, before: play(jumpy)!))
    check("старые записи без видеокарты читаются", FrameTrace(text: line(40)).samples.first?.graphics == nil && FrameTrace(text: line(40) + "\t77").samples.first?.graphics == 77)
    check("испорченные строки пропускаются", FrameTrace(text: "мусор\n1\t2\n" + line(10) + "\n").samples.count == 1 && FrameTrace(text: "").note == nil)
    let sized = FrameTrace(text: "size\t800\t600\n" + (1...5).map { line($0 * 10) }.joined(separator: "\n") + "\nsize\t1710\t1112\n")
    check("размер картинки попадает в журнал", sized.samples.count == 5 && sized.note?.contains("картинка 1710×1112") == true)
    let long = FrameTrace(text: (1...1000).map { line($0 * 10, fps: $0 == 500 ? 5 : 60) }.joined(separator: "\n"))
    check("длинная игра сжимается, провал остаётся", long.shortened().count == 90 && long.shortened().contains { $0.fps == 5 })
}
