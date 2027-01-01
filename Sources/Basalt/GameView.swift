import SteamLibrary
import SwiftUI
import WindowsEngine

struct GameView: View {
    let game: Game
    @Environment(Preferences.self) private var preferences
    @Environment(Navigator.self) private var navigator
    @Environment(LibraryStore.self) private var store
    @Environment(EngineStore.self) private var engine
    @Environment(SpeedStore.self) private var speed
    @Environment(\.gameTint) private var gameTint

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                hero
                VStack(alignment: .leading, spacing: 24) {
                    actions
                    notices
                    numbers
                    sessions
                    Text(about).font(.system(size: 13)).foregroundStyle(.white.opacity(0.65)).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: 980, alignment: .leading)
                .padding(.horizontal, 32)
                .padding(.bottom, 40)
            }
        }
        .scrollIndicators(.never)
        .task {
            await store.refreshInstalls()
            await engine.refresh(games: store.games, settings: preferences.values)
        }
        .background { Backdrop(game: game) }
        .overlay(alignment: .topLeading) {
            Button { navigator.goBack() } label: { Label(tr("Назад"), systemImage: "chevron.left") }
                .buttonStyle(QuietButton())
                .help(tr("Свайп двумя пальцами вправо или ⌘["))
                .background(.black.opacity(0.45), in: .capsule)
                .keyboardShortcut(.cancelAction)
                .padding(24)
        }
    }

    private var hero: some View {
        Color.clear
            .frame(height: 380)
            .overlay { Artwork(url: game.hero ?? game.cover, pixels: 2200) { Color.clear } }
            .clipped()
            .overlay { LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .leading, endPoint: .center) }
            .mask { LinearGradient(stops: [.init(color: .black, location: 0.55), .init(color: .clear, location: 1)],
                                   startPoint: .top, endPoint: .bottom) }
            .overlay(alignment: .bottomLeading) { GameLogo(game: game, height: 112).padding(32) }
    }

    private var copy: GameCopy? { store.copy(of: game, engine) }
    private var usesMac: Bool { store.runsNatively(game, engine) }

    private var actions: some View {
        let status = GameStatus.of(game, store, engine, preferences.values)
        let text = VStack(alignment: .leading, spacing: 3) {
            Text(status.title).font(.system(size: 14, weight: .semibold))
            Text(status.detail).font(.system(size: 13)).foregroundStyle(.white.opacity(0.75)).fixedSize(horizontal: false, vertical: true)
        }
        // В узком окне пояснение уходит под кнопки.
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                buttons
                text.frame(minWidth: 260, alignment: .leading).padding(.leading, 6)
                Spacer(minLength: 0)
                removal
            }
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) { buttons; Spacer(minLength: 0); removal }
                text
            }
        }
    }

    @ViewBuilder private var buttons: some View {
        PlayButton(game: game).fixedSize()
        if let item = Loads.shared.item(game.id) { LoadSwitch(item: item, isRound: true, size: 44) }
        if copy?.place == .windows, engine.phase == .ready, game.antiCheat != .blocking {
            Button { navigator.options = game } label: { Label(tr("Настройки игры"), systemImage: "slider.horizontal.3") }
                .buttonStyle(QuietButton(height: 44)).fixedSize()
        }
        let isFavorite = preferences.favorites.contains(game.id)
        Button { preferences.toggleFavorite(game.id) } label: {
            Image(systemName: isFavorite ? "heart.fill" : "heart").foregroundStyle(isFavorite ? (gameTint ?? preferences.accentRGB).color : .white)
        }
        .buttonStyle(RoundButton())
        .help(isFavorite ? tr("Убрать из избранного") : tr("В избранное"))
        .accessibilityLabel(isFavorite ? tr("Убрать из избранного") : tr("В избранное"))
        Menu { FolderMenu(game: game) } label: { Image(systemName: "folder.badge.plus") }
            .menuStyle(.button).menuIndicator(.hidden).buttonStyle(RoundButton()).fixedSize()
            .help(tr("В папку")).accessibilityLabel(tr("В папку"))
    }

    /// Корзина стоит отдельно от остальных кнопок, чтобы не нажать её вместо «Избранного».
    @ViewBuilder private var removal: some View {
        if store.canRemove(game, engine) {
            Button { navigator.removing = game } label: { Image(systemName: "trash") }
                .buttonStyle(RoundButton())
                .disabled(store.removing == game.id || engine.removing == game.id || engine.isPlaying && [.running, .ending].contains(engine.state(of: game)))
                .help(tr("Удалить игру"))
                .accessibilityLabel(tr("Удалить игру"))
        }
    }

    @ViewBuilder private var notices: some View {
        if game.platform == .mac, !usesMac {
            if store.hasMacSteam {
                notice(tr("Есть родная версия для Mac"), tr("Она быстрее той, что стоит сейчас."), tr("Установить")) { store.openInSteam(game) }
            } else {
                notice(tr("Есть родная версия для Mac"), tr("Она быстрее, но для неё нужен обычный Steam для Mac. Можно играть и в Windows-версию."), tr("Скачать Steam для Mac")) {
                    NSWorkspace.shared.open(URL(string: "https://store.steampowered.com/about/")!)
                }
            }
        }
        if !usesMac, engine.phase == .ready, !engine.hasDirectX12, speed.entries[game.id]?.directX == 12 {
            DirectX12Row(isNeeded: true).background(.black.opacity(0.28), in: .rect(cornerRadius: 14, style: .continuous))
        }
    }

    private func notice(_ title: String, _ detail: String, _ action: String, perform: @escaping () -> Void) -> some View {
        Line(title, detail) { Button(action, action: perform).buttonStyle(QuietButton()) }
            .padding(16)
            .background(.black.opacity(0.32), in: .rect(cornerRadius: 14, style: .continuous))
    }

    // MARK: Цифры

    private struct Number: Identifiable {
        let id: String, value: String, note: String?
        var color: Color?
    }

    private var cells: [Number] {
        var cells: [Number] = []
        if preferences.showsSpeed {
            let verdict = speed.verdict(for: game, isNative: usesMac, hasDirectX12: engine.hasDirectX12, measured: engine.history.fps(of: game.id))
            let isKnown = speed.entries[game.id] != nil
            cells.append(Number(id: tr("Производительность"), value: verdict?.shortText ?? (isKnown ? tr("Нет данных") : tr("Считаю")), note: verdict?.words, color: verdict?.color))
        }
        if let size = copy?.size?.shortSizeText { cells.append(Number(id: tr("На диске"), value: size, note: nil)) } else if let size = store.size(of: game, engine) {
            cells.append(Number(id: tr("Размер"), value: "≈ \(size.shortSizeText)", note: nil))
        }
        cells.append(Number(id: tr("В игре"), value: game.playtimeText, note: nil))
        if let date = game.lastPlayed { cells.append(Number(id: tr("Последний запуск"), value: date.relativeText.firstUppercased, note: nil)) }
        return cells
    }

    private var numbers: some View {
        VStack(alignment: .leading, spacing: 16) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(Array(cells.enumerated()), id: \.element.id) { index, number in
                        cell(number).padding(.leading, index == 0 ? 0 : 24).padding(.trailing, 24)
                            .overlay(alignment: .leading) { if index > 0 { Rectangle().fill(.white.opacity(0.12)).frame(width: 1) } }
                    }
                }
                Flow(spacing: 26) { ForEach(cells) { cell($0) } }
            }
            if let note = speedNote { Text(note).font(.system(size: 12)).foregroundStyle(.white.opacity(0.62)).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.black.opacity(0.32), in: .rect(cornerRadius: 16, style: .continuous))
    }

    // MARK: Последние запуски

    @ViewBuilder private var sessions: some View {
        let recent = Array(engine.history.sessions(of: game.id).prefix(5)), note = engine.history.log.notes[game.id]
        if !recent.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Text(tr("Последние запуски")).font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
                if let note {
                    AdviceRow(game: game, note: note) {}
                        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                        .background(.white.opacity(0.06), in: .rect(cornerRadius: 12, style: .continuous))
                }
                Grid(alignment: .leading, horizontalSpacing: 28, verticalSpacing: 11) {
                    ForEach(Array(recent.enumerated()), id: \.offset) { _, record in
                        GridRow {
                            Text(record.ended.relativeText.firstUppercased)
                            Text(tr("Играл \(record.timeText)")).foregroundStyle(.white.opacity(0.75))
                            HStack(spacing: 7) {
                                if let fps = record.fps { Circle().fill(SpeedVerdict.measured(fps).color).frame(width: 8, height: 8); Text("\(fps) FPS") }
                            }
                            Text(record.moodText ?? "").foregroundStyle(.white.opacity(0.75))
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .font(.system(size: 13)).monospacedDigit()
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.black.opacity(0.32), in: .rect(cornerRadius: 16, style: .continuous))
        }
    }

    private func cell(_ number: Number) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(number.id).font(.system(size: 12)).foregroundStyle(.white.opacity(0.65))
            HStack(spacing: 8) {
                if let color = number.color { Circle().fill(color).frame(width: 10, height: 10) }
                Text(number.value).font(.system(size: 20, weight: .bold)).monospacedDigit()
            }
            if let note = number.note { Text(note).font(.system(size: 13)).foregroundStyle(.white.opacity(0.8)) }
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }

    private var speedNote: String? {
        guard preferences.showsSpeed else { return nil }
        switch speed.verdict(for: game, isNative: usesMac, hasDirectX12: engine.hasDirectX12, measured: engine.history.fps(of: game.id)) {
        case .measured: return tr("Столько кадров в секунду игра показала на твоём Mac в прошлый раз.")
        case .fps:
            return usesMac ? tr("Это оценка по требованиям игры для средних настроек. На деле бывает и лучше, и хуже.")
                : tr("Это оценка по требованиям игры, а не замер. Поиграй, и Basalt покажет, сколько кадров в секунду она выдаёт на самом деле.")
        case .blocked: return tr("Античит этой игры не работает на Mac.")
        case .needsDirectX12: return engine.phase == .ready ? nil : tr("Это бесплатное дополнение от Apple. Добавить его можно будет, когда появится Steam.")
        case nil: return speed.entries[game.id] == nil ? tr("Смотрю требования игры в магазине Steam.") : tr("Разработчик не указал, какая видеокарта нужна, поэтому оценить нельзя.")
        }
    }

    /// «CAPCOM · 7 мая 2021 г. · Только Windows»
    private var about: String {
        let platform = switch game.platform {
        case .mac: tr("Mac и Windows")
        case .oldMac: tr("Windows и старые Mac")
        case .windowsOnly: tr("Только Windows")
        }
        return [game.developer, game.releaseDate?.longText, platform].compactMap(\.self).joined(separator: " · ")
    }
}

extension String {
    var firstUppercased: String { prefix(1).uppercased() + dropFirst() }
}
