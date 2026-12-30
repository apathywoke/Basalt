import SteamLibrary
import SwiftUI
import WindowsEngine

/// Главная кнопка игры: одна и та же на главной и на странице игры.
struct PlayButton: View {
    let game: Game
    @Environment(Preferences.self) private var preferences
    @Environment(LibraryStore.self) private var store
    @Environment(EngineStore.self) private var engine

    var body: some View {
        if store.runsNatively(game, engine) {
            if case .downloading(let part) = store.installs[game.id] { ProgressCapsule(part: part) } else {
                let isInstalled = store.installs[game.id] == .installed
                button(isInstalled ? tr("Играть") : tr("Установить"), isInstalled ? "play.fill" : "arrow.down.to.line",
                       isEnabled: store.launching != game.id) {
                    if store.openInSteam(game), isInstalled { engine.showNativeLaunch(game) }
                }
            }
        } else {
            switch engine.state(of: game) {
            case .blocked: button(tr("Играть"), "play.fill", isEnabled: false) {}
            case .engineMissing: button(tr("Установить движок"), "arrow.down.to.line") { engine.installEngine() }
            case .engineFailed: button(tr("Повторить"), "arrow.clockwise") { engine.installEngine() }
            case .engineInstalling(_, let progress): ProgressCapsule(part: progress?.part)
            case .enginePaused: button(tr("Продолжить"), "play.fill") { engine.installEngine() }
            case .downloading(let part): ProgressCapsule(part: part)
            case .signIn: button(tr("Войти в Steam"), "person.crop.circle") { engine.showSteam(preferences.values) }
            case .missing: button(tr("Установить"), "arrow.down.to.line") { engine.install(game) }
            case .ready, .closedEarly: button(tr("Играть"), "play.fill") { engine.play(game, games: store.games, settings: preferences.values) }
            case .starting: ProgressCapsule(part: nil)
            case .running: button(tr("Запущена"), "play.fill", isEnabled: false) {}
            }
        }
    }

    private func button(_ title: String, _ symbol: String, isEnabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: symbol) }.buttonStyle(PrimaryButton()).disabled(!isEnabled)
    }
}

/// Кнопка, которая сама заполняется по ходу загрузки.
private struct ProgressCapsule: View {
    let part: Double?
    @Environment(Preferences.self) private var preferences
    @Environment(\.gameTint) private var gameTint

    var body: some View {
        HStack(spacing: 10) {
            if part == nil { ProgressView().controlSize(.small) } else { Image(systemName: "arrow.down.to.line") }
            Text(part.map { "\(Int($0 * 100))%" } ?? tr("Готовлю")).monospacedDigit()
        }
        .font(.system(size: 15, weight: .semibold))
        .padding(.horizontal, 24)
        .frame(minWidth: 130, minHeight: 44, maxHeight: 44)
        .background {
            GeometryReader { proxy in
                Rectangle().fill((gameTint ?? preferences.accentRGB).color.opacity(0.45)).frame(width: proxy.size.width * (part ?? 0))
            }
        }
        .background(.white.opacity(0.12))
        .clipShape(.capsule)
        .animation(.easeOut(duration: 0.4), value: part)
        .accessibilityElement(children: .combine)
    }
}

/// Что сейчас с игрой, простыми словами. Показываем рядом с кнопкой.
struct GameStatus {
    let title: String
    let detail: String
    /// Всё в порядке: на главной вместо этого показываем время в игре.
    var isCalm = false

    @MainActor static func of(_ game: Game, _ store: LibraryStore, _ engine: EngineStore, _ settings: Settings) -> GameStatus {
        if store.removing == game.id || engine.removing == game.id { return GameStatus(title: tr("Удаляю"), detail: tr("Подтверди удаление в окне Steam.")) }
        return store.runsNatively(game, engine) ? mac(game, store) : windows(game, engine, settings)
    }

    @MainActor private static func mac(_ game: Game, _ store: LibraryStore) -> GameStatus {
        if store.failedToOpen == game.id { return GameStatus(title: tr("Steam не открылся"), detail: tr("Проверь, что приложение Steam установлено на этом Mac.")) }
        let isLaunching = store.launching == game.id
        switch store.installs[game.id] {
        case .installed:
            return isLaunching ? GameStatus(title: tr("Запускаю"), detail: tr("Игра откроется через Steam."))
                : GameStatus(title: tr("Готова к игре"), detail: tr("Родная версия для Mac, самый быстрый вариант."), isCalm: true)
        case .downloading: return GameStatus(title: tr("Скачивается"), detail: tr("Загрузкой управляет Steam."))
        case nil:
            return isLaunching ? GameStatus(title: tr("Открываю Steam"), detail: tr("Подтверди установку в окне Steam."))
                : GameStatus(title: tr("Не установлена"), detail: tr("Есть родная версия для Mac. Установит её Steam."), isCalm: true)
        }
    }

    @MainActor private static func windows(_ game: Game, _ engine: EngineStore, _ settings: Settings) -> GameStatus {
        switch engine.state(of: game) {
        case .blocked: return GameStatus(title: tr("Не запустится на Mac"), detail: tr("Античит этой игры не пускает Windows-версию на Mac."))
        case .engineMissing:
            let size = EngineInstaller.downloadSize.sizeText
            return GameStatus(title: tr("Нужен движок для Windows"), detail: tr("Ставится один раз: загрузка \(size), на диске около 2 ГБ.") + (EngineInstaller.hasRosetta ? "" : " " + rosettaNote))
        case .engineFailed(let text): return GameStatus(title: tr("Движок не установился"), detail: text)
        case .engineInstalling(let step, let progress): return GameStatus(title: tr(ready: step.rawValue), detail: progress?.detailText ?? tr("Можно пользоваться Basalt, установка идёт в фоне."))
        case .signIn: return GameStatus(title: tr("Войди в Steam"), detail: tr("Откроется Steam для Windows. Пароль вводишь в его окне, Basalt его не видит."))
        case .enginePaused(let progress): return GameStatus(title: tr("Загрузка Steam на паузе"), detail: progress.sizeText)
        case .missing: return GameStatus(title: tr("Не установлена"), detail: tr("Установка идёт через Steam для Windows."), isCalm: true)
        case .downloading: return GameStatus(title: tr("Скачивается"), detail: tr("Загрузкой управляет Steam для Windows."))
        case .starting: return GameStatus(title: tr("Открываю"), detail: tr("Если Steam о чём-то спросит, ответь в его окне."))
        case .running: return GameStatus(title: tr("Игра запущена"), detail: tr("Приятной игры!"))
        case .closedEarly: return GameStatus(title: tr("Игра сразу закрылась"), detail: closedEarlyAdvice(game, engine, settings))
        case .ready:
            return GameStatus(title: tr("Готова к игре"), detail: game.platform == .mac ? tr("Стоит Windows-версия. У игры есть и родная для Mac, она быстрее.")
                : game.antiCheat == .vac ? tr("Серверы с защитой VAC могут не пустить на Mac.") : tr("Windows-версия на движке Basalt."), isCalm: true)
        }
    }

    static var rosettaNote: String { tr("Вместе с ним поставится Rosetta от Apple. Нажимая кнопку, ты принимаешь её лицензию.") }

    @MainActor static func closedEarlyAdvice(_ game: Game, _ engine: EngineStore, _ settings: Settings) -> String {
        if engine.requiredDirectX(game.id) == 12, !engine.hasDirectX12 { return tr("Ей нужен DirectX 12. Подключи его в настройках Basalt, раздел «Игры».") }
        return tr("Попробуй ещё раз. Если не поможет, открой настройки игры и смени способ запуска.")
    }
}
