import SteamLibrary
import SwiftUI
import WindowsEngine

/// Что могло пойти не так с игрой, словами игрока.
enum GameProblem: String, CaseIterable {
    case noStart, crashed, froze, slow, picture, other

    var title: String {
        switch self {
        case .noStart: tr("Не запускается")
        case .crashed: tr("Вылетает")
        case .froze: tr("Зависает")
        case .slow: tr("Тормозит")
        case .picture: tr("Картинка или звук")
        case .other: tr("Другое")
        }
    }
}

/// Отчёт, который сейчас собирают.
struct ReportDraft: Equatable {
    let game: Game
    var kind: GameProblem?
    var codes: [Int] = []
    var seconds = 0
}

/// Плашка внизу окна: игра зависла прямо сейчас или только что закрылась из-за сбоя.
struct GameNotice: View {
    @Environment(EngineStore.self) private var engine
    @Environment(LibraryStore.self) private var store
    @Environment(Navigator.self) private var navigator

    private var trouble: EngineStore.Trouble? {
        // На экране запуска об этом уже сказано.
        engine.launch == nil && navigator.report == nil ? engine.trouble : nil
    }

    var body: some View {
        let hung = engine.isHung ? store.games.first { engine.state(of: $0) == .running } : nil
        ZStack {
            if let hung {
                card("hourglass", tr("«\(hung.name)» не отвечает"), tr("Картинка не меняется уже 15 секунд. Если игра загружается, подожди ещё.")) {
                    Button(tr("Завершить игру")) { navigator.ending = hung }.buttonStyle(QuietButton(height: 32))
                    Button(tr("Подождать")) { engine.keepWaiting() }.buttonStyle(QuietButton(height: 32))
                }
            } else if let trouble, let game = store.games.first(where: { $0.id == trouble.game }) {
                card("exclamationmark.triangle.fill", title(trouble, game), tr("Можно собрать отчёт, он поможет разобраться, что пошло не так.")) {
                    Button(tr("Сообщить о проблеме")) {
                        navigator.report = ReportDraft(game: game, kind: trouble.kind, codes: trouble.codes, seconds: trouble.seconds)
                        engine.forgetTrouble()
                    }
                    .buttonStyle(QuietButton(height: 32))
                    Button(tr("Закрыть")) { engine.forgetTrouble() }.buttonStyle(QuietButton(height: 32))
                }
            }
        }
        .animation(.smooth(duration: 0.35), value: engine.trouble)
        .animation(.smooth(duration: 0.35), value: engine.isHung)
    }

    private func title(_ trouble: EngineStore.Trouble, _ game: Game) -> String {
        switch trouble.kind {
        case .froze: tr("«\(game.name)» не отвечала, и Basalt её закрыл")
        case .noStart: tr("«\(game.name)» не запустилась из-за ошибки")
        default: tr("«\(game.name)» закрылась из-за ошибки")
        }
    }

    private func card(_ symbol: String, _ title: String, _ detail: String, @ViewBuilder buttons: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.system(size: 18)).foregroundStyle(.yellow).frame(width: 22)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 14, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                Text(detail).font(.system(size: 13)).foregroundStyle(.white.opacity(0.78)).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) { buttons() }.padding(.top, 6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(18)
        .frame(width: 480)
        .background(Color(white: 0.14), in: .rect(cornerRadius: 18, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.14)).allowsHitTesting(false) }
        .shadow(color: .black.opacity(0.45), radius: 28, y: 10)
        .padding([.horizontal, .bottom], 24)
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .accessibilityElement(children: .contain)
    }
}

/// Вопрос перед завершением игры.
struct EndGameDialog: View {
    let game: Game
    @Environment(EngineStore.self) private var engine
    @Environment(Navigator.self) private var navigator

    var body: some View {
        Dialog(close: { navigator.ending = nil }) {
            Text(tr("Завершить «\(game.name)»?")).font(.system(size: 20, weight: .bold)).fixedSize(horizontal: false, vertical: true)
            Text(tr("Всё, что игра не сохранила, пропадёт. Если она не ответит за 15 секунд, Basalt закроет её сам."))
                .font(.system(size: 14)).foregroundStyle(.white.opacity(0.75)).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                Spacer()
                Button(tr("Отмена")) { navigator.ending = nil }.buttonStyle(QuietButton()).keyboardShortcut(.cancelAction)
                Button(tr("Завершить")) {
                    navigator.ending = nil
                    engine.endGame()
                }
                .buttonStyle(DangerButton())
            }
            .padding(.top, 8)
        }
        // Пока спрашивали, игра могла закрыться сама.
        .onChange(of: engine.isPlaying) { _, isPlaying in if !isPlaying { navigator.ending = nil } }
    }
}

/// Отчёт о проблеме с игрой: что случилось, пара слов от человека, остальное Basalt добавит сам.
struct ReportDialog: View {
    @State var draft: ReportDraft
    @State private var words = ""
    @State private var isSaving = false
    @Environment(EngineStore.self) private var engine
    @Environment(LibraryStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(Preferences.self) private var preferences

    var body: some View {
        Dialog(width: 500, close: { navigator.report = nil }) {
            VStack(alignment: .leading, spacing: 4) {
                Text(tr("Что пошло не так?")).font(.system(size: 20, weight: .bold)).accessibilityAddTraits(.isHeader)
                Text(draft.game.name).font(.system(size: 13)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
            }
            Flow(spacing: 8) {
                ForEach(GameProblem.allCases, id: \.self) { kind in Chip(title: kind.title, isSelected: draft.kind == kind) { draft.kind = kind } }
            }
            .padding(.top, 4)
            TextField(tr("Когда это случилось? Можно не заполнять"), text: $words, axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 14)).lineLimit(3...6)
                .padding(12).background(.white.opacity(0.07), in: .rect(cornerRadius: 12, style: .continuous))
            Text(tr("Basalt добавит название игры, код ошибки, свой журнал, сообщения Steam и графики и сведения о Mac. Твоего имени, почты и паролей там нет. Отчёт сохранится файлом и сам никуда не отправится."))
                .font(.system(size: 12)).foregroundStyle(.white.opacity(0.62)).fixedSize(horizontal: false, vertical: true)
            if !preferences.keepsJournal {
                Text(tr("Журнал выключен, поэтому подробностей будет меньше.")).font(.system(size: 12)).foregroundStyle(.yellow)
            }
            HStack(spacing: 12) {
                Spacer()
                Button(tr("Отмена")) { navigator.report = nil }.buttonStyle(QuietButton(height: 44)).keyboardShortcut(.cancelAction)
                Button(tr("Сохранить отчёт"), action: save).buttonStyle(PrimaryButton()).disabled(draft.kind == nil || isSaving)
            }
            .padding(.top, 6)
        }
    }

    private func save() {
        isSaving = true
        let problem = Self.text(draft, words, engine, store, preferences.values)
        Task {
            if await Health.saveReport(engine, problem: problem) { navigator.report = nil }
            isSaving = false
        }
    }

    /// Читает разработчик, поэтому без перевода.
    static func text(_ draft: ReportDraft, _ words: String, _ engine: EngineStore, _ store: LibraryStore, _ settings: Settings) -> String {
        let game = draft.game, record = engine.history.records[game.id], speed = settings.speed(of: game.id)
        let codes = draft.codes.map { "\($0) (0x\(String(UInt32(truncatingIfNeeded: $0), radix: 16)))" }.joined(separator: ", ")
        let lines = [
            "игра: \(game.name), номер \(game.id)", // журнал
            "что случилось: \(draft.kind?.rawValue ?? "?")", // журнал
            words.isEmpty ? nil : "со слов игрока: \(words)", // журнал
            "версия: \(store.runsNatively(game, engine) ? "Mac" : "Windows")", // журнал
            draft.seconds > 0 ? "проработала: \(draft.seconds) с" : nil, // журнал
            codes.isEmpty ? nil : "коды выхода: \(codes)", // журнал
            record.map { "в прошлый раз: \($0.seconds) с, FPS \($0.fps.map(String.init) ?? "?"), медленных \(Int($0.slowShare * 100))%" }, // журнал
            "DirectX: нужен \(engine.requiredDirectX(game.id).map(String.init) ?? "?"), режим 12 \(engine.usesDirectX12(game, settings) ? "включён" : "выключен")", // журнал
            "картинка: \(speed.size.rawValue), предел кадров \(speed.frameLimit), ускорение \(settings.acceleratesOldMath && !settings.plainMathGames.contains(game.id))", // журнал
            "античит: \(game.antiCheat)", // журнал
        ]
        return lines.compactMap(\.self).joined(separator: "\n") + "\n"
    }
}
