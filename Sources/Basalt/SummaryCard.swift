import SteamLibrary
import SwiftUI

extension PlayHistory.Record {
    var timeText: String {
        let minutes = seconds / 60
        return minutes < 60 ? tr("\(minutes) мин") : minutes % 60 == 0 ? tr("\(minutes / 60) ч") : tr("\(minutes / 60) ч \(minutes % 60) мин")
    }

    enum Mood { case smooth, hitches, playable, slow }

    var mood: Mood? {
        guard let fps else { return nil }
        if fps < 28 { return .slow }
        // Рывки заметны, даже если в среднем кадров много.
        if slowShare > 0.05 { return .hitches }
        return fps >= 45 ? .smooth : .playable
    }

    var moodText: String? {
        switch mood {
        case .smooth: tr("Шла плавно")
        case .hitches: tr("Местами были рывки")
        case .playable: tr("Шла нормально")
        case .slow: tr("Игре тяжело на этом Mac")
        case nil: nil
        }
    }
}

/// Итог после игры в углу окна.
struct SummaryCard: View {
    let game: Game
    let record: PlayHistory.Record
    var note: Advisor.Note?
    @Environment(Preferences.self) private var preferences
    @Environment(EngineStore.self) private var engine
    @Environment(LibraryStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Artwork(url: game.cover, pixels: 320) { Color(white: 0.2) }
                .frame(width: 74, height: 111).clipShape(.rect(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(game.name).font(.system(size: 13)).foregroundStyle(.white.opacity(0.7)).lineLimit(1).padding(.trailing, 26)
                Text(tr("Ты играл \(record.timeText)")).font(.system(size: 18, weight: .bold)).lineLimit(1)
                if let fps = record.fps, let mood = record.moodText {
                    HStack(spacing: 7) {
                        Circle().fill(SpeedVerdict.measured(fps).color).frame(width: 8, height: 8)
                        Text(tr("\(mood), в среднем \(fps) FPS")).font(.system(size: 13)).foregroundStyle(.white.opacity(0.85))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let note { AdviceRow(game: game, note: note) { engine.history.latest = nil }.padding(.top, 7) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .frame(width: 380)
        .background(Color(white: 0.12), in: .rect(cornerRadius: 20, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.14)).allowsHitTesting(false) }
        .overlay(alignment: .topTrailing) {
            Button { engine.history.latest = nil } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white.opacity(0.7))
                    .frame(width: 28, height: 28).contentShape(.circle)
            }
            .buttonStyle(.plain).padding(9).accessibilityLabel(tr("Закрыть"))
        }
        .shadow(color: .black.opacity(0.45), radius: 30, y: 10)
        // Отсчёт идёт, только пока окно Basalt перед глазами.
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            // Совет надо успеть прочитать и обдумать.
            try? await Task.sleep(for: .seconds(note == nil ? 25 : 90))
            if !Task.isCancelled { engine.history.latest = nil }
        }
    }

}

/// Один совет и одна кнопка. После нажатия говорит, что будет дальше, и исчезает сам.
struct AdviceRow: View {
    let game: Game
    let note: Advisor.Note
    let close: () -> Void
    @Environment(Preferences.self) private var preferences
    @Environment(EngineStore.self) private var engine
    @State private var isDone = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(isDone ? tr("Готово. Подействует при следующем запуске.") : note.text)
                .font(.system(size: 13)).foregroundStyle(.white.opacity(0.92)).fixedSize(horizontal: false, vertical: true)
            if let title = note.button, !isDone {
                Button(title) {
                    switch note {
                    case .advice(let advice, let facts): engine.advisor.accept(advice, facts, for: game.id, preferences)
                    case .useless(let taken, _): engine.advisor.undo(taken, for: game.id, preferences)
                    case .helped: break
                    }
                    if case .advice(.memory, _) = note { return finish() }
                    isDone = true
                    Task {
                        try? await Task.sleep(for: .seconds(3))
                        finish()
                    }
                }
                .buttonStyle(QuietButton(height: 30))
            }
        }
    }

    private func finish() {
        engine.history.clearNote(game.id)
        close()
    }
}

extension Advisor.Note {
    @MainActor var text: String {
        switch self {
        case .advice(.smaller, _): tr("Видеокарта не успевает. Картинка поменьше добавит кадров.")
        case .advice(.steady, _): tr("Кадры скачут. С пределом 30 игра пойдёт ровнее.")
        case .advice(.cooler, _): tr("Mac перегрелся. С пределом 30 он будет греться меньше.")
        case .advice(.memory, _): tr("Не хватило памяти. Перед игрой закрой браузер и другие программы.")
        case .helped(let taken, let now):
            switch taken.advice {
            case .smaller: tr("Помогло: было \(taken.before.middle) FPS, стало \(now.middle).")
            case .steady: tr("Помогло: кадры больше не скачут.")
            case .cooler: tr("Помогло: Mac больше не перегревается.")
            case .memory: tr("Помогло: памяти теперь хватает.")
            }
        case .useless(let taken, let now):
            switch taken.advice {
            case .smaller: tr("Не помогло: было \(taken.before.middle) FPS, стало \(now.middle).")
            default: tr("Предел 30 не помог.")
            }
        }
    }

    @MainActor var button: String? {
        switch self {
        case .advice(.smaller, _): tr("Уменьшить")
        case .advice(.steady, _), .advice(.cooler, _): tr("Поставить 30")
        case .advice(.memory, _): tr("Понятно")
        case .helped: nil
        case .useless: tr("Вернуть как было")
        }
    }

    /// Для журнала, поэтому без перевода.
    var journalText: String {
        switch self {
        case .advice(let advice, let facts): "показан \(advice.rawValue), FPS \(facts.low)–\(facts.middle)–\(facts.high)" // журнал
        case .helped(let taken, let now): "помог \(taken.advice.rawValue), было \(taken.before.middle), стало \(now.middle)" // журнал
        case .useless(let taken, let now): "не помог \(taken.advice.rawValue), было \(taken.before.middle), стало \(now.middle)" // журнал
        }
    }
}
