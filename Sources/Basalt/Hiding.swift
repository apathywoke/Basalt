import AppKit
import WindowsEngine

/// Прячет Basalt, пока идёт игра, и возвращает после неё. Скрытое окно не рисуется, а картинки отпускает `ArtKeeper`.
/// Значок в Dock остаётся: через него попадают в Basalt, чтобы завершить зависшую игру.
@MainActor
final class Hiding {
    static let patience: Duration = .seconds(5)
    var isOn = true
    /// Подменяются в проверках.
    var hide: () -> Void = { NSApp.hide(nil) }
    /// Показываем, не отбирая экран: человек мог уже заняться другим.
    var show: () -> Void = { NSApp.unhideWithoutActivation() }
    var isHidden: () -> Bool = { NSApp.isHidden }
    private var waiting: Task<Void, Never>?
    /// Спрятали мы, а не сам человек.
    private(set) var isOurs = false

    /// `nil`: ещё не смотрели. Игра, которая шла до открытия Basalt, не повод прятаться: его открыли не просто так.
    private var wasPlaying: Bool?

    /// Игра зависла: предупреждение в спрятанном окне никто не увидит.
    func callAttention() {
        guard isOurs, isHidden() else { return }
        isOurs = false
        show()
    }

    /// Зовут и по событию, и при каждой проверке состояния: у спрятанного окна события SwiftUI могут задержаться.
    func update(isPlaying: Bool, after delay: Duration = patience) {
        guard isPlaying != wasPlaying else { return }
        defer { wasPlaying = isPlaying }
        if wasPlaying == nil { return }
        waiting?.cancel()
        waiting = nil
        guard isPlaying else {
            if isOurs, isHidden() { show() }
            isOurs = false
            return
        }
        guard isOn else { return }
        waiting = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, isOn, !isHidden() else { return }
            isOurs = true
            hide()
        }
    }
}
