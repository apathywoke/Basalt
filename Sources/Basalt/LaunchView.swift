import SteamLibrary
import SwiftUI

/// Экран запуска: арт игры на всё окно и понятные шаги. Уходит сам, когда игра открылась.
struct LaunchView: View {
    let launch: EngineStore.Launch
    @Environment(Preferences.self) private var preferences
    @Environment(LibraryStore.self) private var store
    @Environment(EngineStore.self) private var engine
    @Environment(Navigator.self) private var navigator
    @Environment(\.gameTint) private var gameTint
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isZoomed = false
    @State private var isLong = false

    private var game: Game { launch.game }
    private var hasFailed: Bool { launch.stage == .closedEarly || launch.stage == .timedOut }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color.black
            Color.clear
                .overlay { Artwork(url: game.hero ?? game.cover, pixels: 2600) { Color.clear }.scaleEffect(isZoomed ? 1.1 : 1) }
                .clipped()
                .opacity(hasFailed ? 0.45 : 1)
            LinearGradient(colors: [.clear, .black.opacity(0.35), .black.opacity(0.92)], startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 22) {
                GameLogo(game: game, height: 150)
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(.system(size: 24, weight: .bold)).contentTransition(.opacity)
                    if let detail {
                        Text(detail).font(.system(size: 15)).foregroundStyle(.white.opacity(0.78)).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: 560, alignment: .leading)
                if !hasFailed { steps }
                buttons
            }
            .padding(48)
        }
        .contentShape(.rect)
        .accessibilityAddTraits(.isModal)
        .onAppear { if !reduceMotion { withAnimation(.easeInOut(duration: 24)) { isZoomed = true } } }
        .task(id: launch.stage) {
            isLong = false
            if launch.stage == .running {
                try? await Task.sleep(for: .seconds(2))
                if !Task.isCancelled { engine.hideLaunch() }
            } else if !hasFailed {
                try? await Task.sleep(for: .seconds(20))
                if !Task.isCancelled { withAnimation { isLong = true } }
            }
        }
    }

    private var title: String {
        switch launch.stage {
        case .steam: tr("Запускаю Steam")
        case .game: tr("Открываю игру")
        case .running: tr("Приятной игры!")
        case .closedEarly: tr("Игра сразу закрылась")
        case .timedOut: tr("Игра пока не открылась")
        }
    }

    private var detail: String? {
        switch launch.stage {
        case .steam: isLong ? tr("Если Steam просит войти или обновиться, загляни в его окно.") : tr("Обычно это занимает до минуты.")
        case .game: isLong ? tr("Первый запуск бывает долгим. Если Steam о чём-то спросил, ответь в его окне.") : nil
        case .running: nil
        case .closedEarly: GameStatus.closedEarlyAdvice(game, engine, preferences.values)
        case .timedOut: tr("Загляни в окно Steam: возможно, он ждёт ответа или обновляет игру.")
        }
    }

    @ViewBuilder private var steps: some View {
        let done = launch.stage == .running ? 2 : launch.stage == .game ? 1 : 0
        HStack(spacing: 14) {
            if !launch.isNative { step(tr("Steam"), done > 0, done == 0) }
            step(tr("Игра"), done > 1, done == 1)
        }
        .frame(width: launch.isNative ? 200 : 414)
        .accessibilityHidden(true)
    }

    private func step(_ title: String, _ isDone: Bool, _ isActive: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            StepBar(isDone: isDone, isActive: isActive, color: (gameTint ?? preferences.accentRGB).color)
            Label(title, systemImage: isDone ? "checkmark" : "circle.dotted")
                .font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(isDone || isActive ? 0.95 : 0.5))
        }
    }

    private var buttons: some View {
        HStack(spacing: 12) {
            if hasFailed {
                if launch.stage == .closedEarly {
                    Button(tr("Попробовать ещё раз")) { engine.play(game, games: store.games, settings: preferences.values, isMemoryChecked: true) }.buttonStyle(PrimaryButton())
                    Button(tr("Настройки игры")) {
                        engine.hideLaunch()
                        navigator.options = game
                    }
                    .buttonStyle(QuietButton(height: 44))
                } else {
                    Button(tr("Показать Steam")) { engine.showSteam(preferences.values) }.buttonStyle(PrimaryButton())
                }
                Button(tr("Сообщить о проблеме")) {
                    engine.hideLaunch()
                    navigator.report = ReportDraft(game: game, kind: .noStart, codes: engine.trouble?.game == game.id ? engine.trouble?.codes ?? [] : [])
                    engine.forgetTrouble()
                }
                .buttonStyle(QuietButton(height: 44))
                Button(tr("Закрыть")) { engine.hideLaunch(); engine.forgetTrouble() }.buttonStyle(QuietButton(height: 44)).keyboardShortcut(.cancelAction)
            } else if launch.stage != .running {
                if isLong, !launch.isNative { Button(tr("Показать Steam")) { engine.showSteam(preferences.values) }.buttonStyle(QuietButton()) }
                Button(tr("Скрыть")) { engine.hideLaunch() }.buttonStyle(QuietButton()).keyboardShortcut(.cancelAction)
                    .help(tr("Игра всё равно откроется"))
            }
        }
        .frame(height: 44)
    }
}

/// Полоска шага. Пока шаг идёт, по ней бежит свет.
private struct StepBar: View {
    let isDone: Bool
    let isActive: Bool
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Capsule().fill(.white.opacity(0.18)).frame(height: 5)
            .overlay {
                if isDone { Capsule().fill(color) } else if isActive {
                    TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
                        let part = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6
                        GeometryReader { proxy in
                            Capsule().fill(color).frame(width: proxy.size.width * 0.4)
                                .offset(x: reduceMotion ? 0 : proxy.size.width * (part * 1.4 - 0.4))
                        }
                    }
                }
            }
            .clipShape(.capsule)
    }
}
