import SteamLibrary
import SwiftUI
import WindowsEngine

/// Магазины, игры из которых Basalt показывает или когда-нибудь покажет.
enum Shop: CaseIterable {
    case steam, epic, ubisoft

    var title: String {
        switch self {
        case .steam: "Steam"
        case .epic: "Epic Games"
        case .ubisoft: "Ubisoft"
        }
    }

    /// Настоящий значок берём с этого Mac, как Dock и Finder. Чужие логотипы внутрь Basalt не кладём: это товарные знаки.
    @MainActor var icon: NSImage? {
        guard self == .steam else { return nil }
        if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.valvesoftware.steam") { return NSWorkspace.shared.icon(forFile: app.path) }
        return NSImage(contentsOf: EngineHome().steam.appending(path: "public/steam_tray.ico"))
    }

    var color: Color {
        switch self {
        case .steam: Color(red: 0.16, green: 0.42, blue: 0.68)
        case .epic: Color(white: 0.34)
        case .ubisoft: Color(red: 0.25, green: 0.30, blue: 0.72)
        }
    }
}

/// Путь от пустого Mac до своей библиотеки. Человеку всё равно, что из этого делает Basalt, а что Steam.
enum SetupStep: Int, CaseIterable {
    case download, unpack, tune, windows, steam, signIn, library

    init?(_ step: EngineStep) {
        self = switch step {
        case .rosetta, .download: .download
        case .unpack: .unpack
        case .tune: .tune
        case .windows: .windows
        case .steam: .steam
        }
    }

    var title: String {
        switch self {
        case .download: tr("Скачать")
        case .unpack, .tune, .windows, .steam: tr("Установить")
        case .signIn: tr("Войти в аккаунт")
        case .library: tr("Собрать библиотеку")
        }
    }

    var symbol: String {
        switch self {
        case .download: "arrow.down"
        case .unpack: "shippingbox"
        case .tune: "slider.horizontal.3"
        case .windows: "gamecontroller"
        case .steam: "puzzlepiece.extension"
        case .signIn: "person.fill"
        case .library: "books.vertical"
        }
    }
}

/// Где сейчас подключение Steam.
struct SteamSetup: Equatable {
    /// `nil`: всё готово.
    let step: SetupStep?
    var progress: DownloadProgress?
    var problem: String?
    var isPaused = false

    /// `isGuided`: подключение начали только что и ещё не закрыли итог. Иначе показываем обычную карточку.
    @MainActor static func current(_ store: LibraryStore, _ engine: EngineStore, isGuided: Bool) -> SteamSetup? {
        if engine.isRemovingSteam { return nil }
        switch engine.phase {
        case .missing: return nil
        case .installing(let step, let progress): return SteamSetup(step: SetupStep(step), progress: progress)
        case .paused(let progress): return SteamSetup(step: .download, progress: progress, isPaused: true)
        case .failed(let text): return SteamSetup(step: .download, problem: text)
        case .ready:
            guard isGuided || store.account == nil else { return nil }
            // Вход сохранён, а Steam закрыт: с показанной библиотекой это тоже «готово».
            guard engine.connection == .signedIn || engine.connection == .saved && store.account != nil else { return SteamSetup(step: .signIn) }
            return SteamSetup(step: store.account == nil || store.isCollecting ? .library : nil)
        }
    }

    /// Для картинки: у шага без процентов нить видна наполовину.
    var level: Double {
        guard let step else { return Double(SetupStep.allCases.count) }
        return Double(step.rawValue) + (problem != nil ? 0 : progress.map { min(max($0.part, 0.05), 0.95) } ?? 0.45)
    }
}

struct StoresView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(EngineStore.self) private var engine
    @Environment(Preferences.self) private var preferences
    @Environment(Navigator.self) private var navigator
    @Environment(\.isPageShown) private var isPageShown

    var body: some View {
        let setup = SteamSetup.current(store, engine, isGuided: navigator.isSettingUp)
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(tr("Магазины")).font(.system(size: 28, weight: .bold)).accessibilityAddTraits(.isHeader)
                    Text(tr("Подключи магазин, и его игры появятся в общей библиотеке.")).font(.system(size: 14)).foregroundStyle(.white.opacity(0.7))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background { Color.clear.contentShape(.rect).gesture(WindowDragGesture()) }
                ShopCard(shop: .steam, count: store.account == nil || setup != nil ? nil : store.games.count) {
                    if let setup { SetupJourney(setup: setup) } else { SteamCard() }
                }
                HStack(alignment: .top, spacing: 20) {
                    ForEach([Shop.epic, .ubisoft], id: \.self) { shop in
                        ShopCard(shop: shop, count: nil) {
                            Text(tr("Появится позже")).font(.system(size: 13)).foregroundStyle(.white.opacity(0.65))
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .frame(maxWidth: 860)
            .padding(.horizontal, 32).padding(.top, 34).padding(.bottom, 40)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
        .animation(.smooth(duration: 0.4), value: setup?.step)
        .task(id: [engine.phase == .ready || engine.keepsGames, isPageShown]) { if isPageShown, engine.phase == .ready || engine.keepsGames { await engine.measure() } }
        // Память меняется на глазах, но считать её нужно, только пока смотрят.
        .task(id: isPageShown) {
            while isPageShown, !Task.isCancelled {
                await engine.measureLoad()
                try? await Task.sleep(for: .seconds(4))
            }
        }
        // Итог посмотрели и ушли: в следующий раз тут обычная карточка.
        .onChange(of: isPageShown) { _, isShown in if !isShown, setup != nil, setup?.step == nil { navigator.isSettingUp = false } }
    }
}

/// Карточка магазина: знак, название, сколько в нём игр, а ниже своё содержимое.
private struct ShopCard<Content: View>: View {
    let shop: Shop
    let count: Int?
    @ViewBuilder var content: Content
    @Environment(EngineStore.self) private var engine
    @State private var icon: NSImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Group {
                    if let icon { Image(nsImage: icon).resizable().interpolation(.high).aspectRatio(contentMode: .fit).frame(width: 48, height: 48).padding(-3) } else {
                        Text(shop.title.prefix(1)).font(.system(size: 20, weight: .bold, design: .rounded))
                            .frame(width: 42, height: 42).background(shop.color, in: .rect(cornerRadius: 12, style: .continuous))
                    }
                }
                .accessibilityHidden(true)
                // После установки Steam значок появляется сам.
                .task(id: engine.phase == .ready) { icon = shop.icon }
                Text(shop.title).font(.system(size: 19, weight: .bold)).accessibilityAddTraits(.isHeader)
                Spacer()
                if let count {
                    Text(tr("Игр: \(count)")).font(.system(size: 14, weight: .semibold)).monospacedDigit().contentTransition(.numericText())
                        .padding(.horizontal, 12).frame(height: 28).background(.white.opacity(0.09), in: .capsule)
                }
            }
            content
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.black.opacity(0.32), in: .rect(cornerRadius: 20, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.08)).allowsHitTesting(false) }
        .opacity(shop == .steam ? 1 : 0.7)
    }
}

// MARK: - Подключение

/// Установка, вход и сбор библиотеки одним непрерывным рассказом.
private struct SetupJourney: View {
    let setup: SteamSetup
    @Environment(LibraryStore.self) private var store
    @Environment(EngineStore.self) private var engine
    @Environment(Preferences.self) private var preferences
    @Environment(Navigator.self) private var navigator

    var body: some View {
        HStack(alignment: .center, spacing: 30) {
            OrbScene(level: setup.level, count: SetupStep.allCases.count, color: setup.problem == nil ? preferences.accentColor : Color(white: 0.6), isMoving: !setup.isPaused)
                .overlay { middle }
                .frame(width: 236, height: 236)
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(.system(size: 22, weight: .bold)).fixedSize(horizontal: false, vertical: true).contentTransition(.opacity)
                    Text(detail).font(.system(size: 13)).monospacedDigit().foregroundStyle(setup.problem == nil ? AnyShapeStyle(.white.opacity(0.72)) : AnyShapeStyle(.yellow))
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let game = store.games.first(where: { $0.id == engine.wanted }) { next(game) }
                controls
                if setup.step != nil { steps }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private var middle: some View {
        Group {
            if let progress = setup.progress {
                Text(progress.percentText).font(.system(size: 20, weight: .bold)).monospacedDigit().contentTransition(.numericText())
            } else {
                Image(systemName: setup.problem != nil ? "exclamationmark" : setup.step?.symbol ?? "checkmark").font(.system(size: 24, weight: .bold)).contentTransition(.symbolEffect(.replace))
            }
        }
        .foregroundStyle(setup.problem != nil || preferences.accentRGB.prefersBlackText ? .black : .white)
        .accessibilityHidden(true)
    }

    private var title: String {
        if setup.problem != nil { return tr("Установка не закончилась") }
        if setup.isPaused { return tr("Загрузка на паузе") }
        switch setup.step {
        case .download: return tr("Скачиваю Steam")
        case .unpack, .tune, .windows, .steam: return tr("Устанавливаю Steam")
        case .signIn: return engine.connection == .connecting ? tr("Открываю Steam") : tr("Остался вход")
        case .library: return tr("Собираю библиотеку")
        case nil: return tr("Всё готово")
        }
    }

    private var detail: String {
        if let problem = setup.problem { return problem }
        if setup.isPaused, let progress = setup.progress { return progress.sizeText + ". " + tr("Продолжим с этого места, даже если закрыть Basalt.") }
        switch setup.step {
        case .download: return setup.progress?.detailText ?? tr("Готовлю загрузку")
        case .unpack, .tune, .windows, .steam: return tr("Обычно это занимает пару минут. Ничего нажимать не нужно.")
        case .signIn: return engine.connection == .connecting ? (engine.steam.update.map { tr("Steam скачивает обновление: \($0.sizeText). Потом откроется окно входа.") } ?? (engine.reopened > 0 ? tr("Окно входа не появилось, поэтому открываю Steam ещё раз.") : tr("В первый раз Steam обновляется, это может занять несколько минут."))) : tr("Откроется окно Steam. Пароль вводишь в нём, Basalt его не видит.")
        case .library: return store.games.isEmpty ? tr("Steam загружает список твоих игр. В первый раз это занимает несколько минут.") : tr("Уже нашлось игр: \(store.games.count). Остальные появятся сами.")
        case nil: return tr("Steam подключён, игр в библиотеке: \(store.games.count).")
        }
    }

    /// Steam ставят ради одной игры: видно, что после входа дойдёт очередь и до неё.
    private func next(_ game: Game) -> some View {
        HStack(spacing: 12) {
            Artwork(url: game.cover, pixels: 120) { Color(white: 0.2) }.frame(width: 28, height: 42).clipShape(.rect(cornerRadius: 5, style: .continuous)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(tr("Потом установим «\(game.name)»")).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(tr("Steam спросит, куда её поставить")).font(.system(size: 12)).foregroundStyle(.white.opacity(0.65))
            }
            Spacer(minLength: 0)
            Button { engine.forgetWanted() } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).frame(width: 28, height: 28).contentShape(.circle) }
                .buttonStyle(.plain).foregroundStyle(.white.opacity(0.7)).help(tr("Не устанавливать игру")).accessibilityLabel(tr("Не устанавливать игру"))
        }
        .padding(10).frame(maxWidth: 400)
        .background(.white.opacity(0.06), in: .rect(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder private var controls: some View {
        if setup.problem != nil {
            Button { navigator.isSettingUp = true; engine.installEngine() } label: { Label(tr("Повторить"), systemImage: "arrow.clockwise") }.buttonStyle(PrimaryButton())
        } else {
            switch setup.step {
            case .download:
                HStack(spacing: 10) {
                    if setup.isPaused {
                        Button { navigator.isSettingUp = true; engine.installEngine() } label: { Label(tr("Продолжить"), systemImage: "play.fill") }.buttonStyle(PrimaryButton())
                    } else {
                        Button { engine.pauseInstallation() } label: { Label(tr("Пауза"), systemImage: "pause.fill") }.buttonStyle(QuietButton())
                    }
                    Button(tr("Отменить загрузку")) { navigator.isSettingUp = false; engine.cancelInstallation() }.buttonStyle(QuietButton())
                }
            case .signIn where engine.connection != .connecting:
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 14) {
                        Button { engine.showSteam(preferences.values) } label: { Label(engine.steam.isRunning ? tr("Показать окно Steam") : tr("Войти в Steam"), systemImage: "person.crop.circle") }.buttonStyle(PrimaryButton())
                        if engine.steam.isRunning {
                            Button(tr("Открыть заново")) { engine.restartSteam() }.buttonStyle(QuietButton()).disabled(engine.isClosingSteam).help(tr("Если окна не видно или оно чёрное"))
                        }
                    }
                    Text(tr("Отметь в окне Steam «Запомнить меня», чтобы не входить каждый раз.")).font(.system(size: 12)).foregroundStyle(.white.opacity(0.62)).fixedSize(horizontal: false, vertical: true)
                    // Вошёл не туда или передумал: Steam уже стоит, и убрать его больше неоткуда.
                    HStack(spacing: 14) {
                        Button(tr("Удалить Steam")) { navigator.isRemovingStore = true }.buttonStyle(QuietButton(height: 28)).disabled(!engine.canRemoveSteam)
                        if engine.steam.isRunning { CloseSteamButton(height: 28) }
                        Link(tr("Нет аккаунта?"), destination: URL(string: "https://store.steampowered.com/join")!).font(.system(size: 13)).foregroundStyle(.white.opacity(0.75))
                    }
                }
            case nil:
                Button { navigator.isSettingUp = false; navigator.show(.library(.all)) } label: { Label(tr("Смотреть игры"), systemImage: "square.grid.2x2") }.buttonStyle(PrimaryButton())
            default: EmptyView()
            }
        }
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: 7) {
            // Четыре понятных шага. Что установка внутри состоит из четырёх частей, знают только шарики.
            ForEach([SetupStep.download, .steam, .signIn, .library], id: \.self) { own in
                let now = setup.step?.rawValue ?? .max, isDone = own.rawValue < now, isCurrent = own.title == setup.step?.title
                HStack(spacing: 9) {
                    Image(systemName: isDone ? "checkmark.circle.fill" : isCurrent ? "circle.dotted.circle" : "circle").font(.system(size: 13))
                        .foregroundStyle(isDone || isCurrent ? preferences.accentColor : .white.opacity(0.3))
                    Text(own.title).font(.system(size: 13, weight: isCurrent ? .semibold : .regular)).foregroundStyle(.white.opacity(isCurrent ? 1 : isDone ? 0.75 : 0.5))
                }
                .accessibilityElement(children: .combine)
                .accessibilityValue(isDone ? tr("Готово") : "")
            }
        }
    }
}

// MARK: - Steam

/// Steam, с которым всё уже понятно: не подключён, подключён или нужен вход.
private struct SteamCard: View {
    @Environment(LibraryStore.self) private var store
    @Environment(EngineStore.self) private var engine
    @Environment(Preferences.self) private var preferences
    @Environment(Navigator.self) private var navigator

    var body: some View {
        if engine.isRemovingSteam {
            DownloadPanel(title: tr("Удаляю Steam"), progress: nil)
        } else if let account = store.account { connected(account) } else { empty }
    }

    @ViewBuilder private var empty: some View {
        Text(tr("Игры для Windows и для Mac из твоего Steam. Обычный Steam для этого не нужен.")).font(.system(size: 14)).foregroundStyle(.white.opacity(0.75)).fixedSize(horizontal: false, vertical: true)
        VStack(alignment: .leading, spacing: 10) {
            Button(action: install) { Label(tr("Установить Steam"), systemImage: "arrow.down.to.line") }.buttonStyle(PrimaryButton())
            InstallNote()
        }
        keptGames
        ExistingAccounts()
    }

    /// Steam удалили, а игры оставили.
    @ViewBuilder private var keptGames: some View {
        if engine.keepsGames {
            Line(tr("Твои игры и сохранения на месте"), [engine.weight.map { tr("Занимает \($0.games.shortSizeText)") }, tr("После установки они появятся сами")].compactMap(\.self).joined(separator: ". ")) {
                Button(tr("Удалить")) { navigator.isRemovingStore = true }.buttonStyle(QuietButton())
            }
        }
    }

    private func install() {
        navigator.isSettingUp = true
        engine.installEngine()
    }

    @ViewBuilder private func connected(_ account: SteamAccount) -> some View {
        let connection = engine.connection
        HStack(spacing: 16) {
            Avatar(url: account.avatar, size: 48)
            VStack(alignment: .leading, spacing: 4) {
                Text(account.displayName).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                HStack(spacing: 8) {
                    StatusDot(connection: connection, size: 9)
                    Text(connection.title).font(.system(size: 13, weight: .medium))
                }
            }
            Spacer()
            switch connection {
            case .signedOut: Button(tr("Войти")) { engine.showSteam(preferences.values) }.buttonStyle(PrimaryButton())
            case .library: EmptyView()
            default:
                Button(tr("Выйти")) { navigator.isSigningOut = true }.buttonStyle(QuietButton()).disabled(!engine.canSignOut).help(engine.isPlaying ? tr("Сначала закрой игру") : "")
            }
        }
        Text(engine.signOutFailed ? tr("Выйти не получилось: Steam не закрылся. Закрой его сам и попробуй ещё раз.") : connection.detail)
            .font(.system(size: 13)).foregroundStyle(engine.signOutFailed ? AnyShapeStyle(.yellow) : AnyShapeStyle(.white.opacity(0.7))).fixedSize(horizontal: false, vertical: true)
        Divider()
        if engine.phase == .ready {
            Line(tr("Игры для Windows"), [steamText, engine.weight.map { tr("Занимает \($0.total.shortSizeText) вместе с играми") }].compactMap(\.self).joined(separator: ". ")) {
                Button { engine.showFolder() } label: { Image(systemName: "folder") }.buttonStyle(QuietButton()).help(tr("Показать в Finder")).accessibilityLabel(tr("Показать в Finder"))
                Button(tr("Открыть")) { engine.showSteam(preferences.values) }.buttonStyle(QuietButton()).disabled(engine.isClosingSteam)
                Button(tr("Удалить")) { navigator.isRemovingStore = true }.buttonStyle(QuietButton()).disabled(!engine.canRemoveSteam)
                    .help(engine.isPlaying ? tr("Сначала закрой игру") : "")
            }
        } else {
            Line(tr("Игры для Windows"), tr("Чтобы запускать их, поставь Steam от Basalt.")) {
                Button(action: install) { Label(tr("Установить"), systemImage: "arrow.down.to.line") }.buttonStyle(PrimaryButton())
            }
            InstallNote()
            keptGames
        }
        if engine.steam.isRunning || engine.isClosingSteam {
            Line(engine.isClosingSteam ? tr("Закрываю Steam") : tr("Steam работает"),
                 engine.isClosingSteam ? tr("Обычно это занимает до минуты.") : engine.isPlaying ? tr("Сейчас идёт игра. Закрыть его можно после неё.")
                    : [engine.load.map { tr("Занимает \($0.shortSizeText) памяти") }, tr("Наигрался? Закрой его, чтобы не нагружал Mac")].compactMap(\.self).joined(separator: ". ")) {
                CloseSteamButton()
            }
        }
        if store.hasMacSteam {
            Line(tr("Игры для Mac"), tr("Их запускает обычный Steam, он уже есть на этом Mac.")) {
                // Библиотека взята из обычного Steam: сменить аккаунт можно только так.
                if connection == .library || connection == .signedOut, store.candidates.contains(where: { $0.id == account.id }) {
                    Button(tr("Убрать библиотеку")) { store.disconnect() }.buttonStyle(QuietButton())
                }
            }
        } else {
            Line(tr("Игры для Mac"), tr("Не обязательно. Родные версии быстрее, но для них нужен обычный Steam для Mac.")) {
                Button(tr("Скачать Steam для Mac")) { NSWorkspace.shared.open(URL(string: "https://store.steampowered.com/about/")!) }.buttonStyle(QuietButton())
            }
        }
    }

    private var steamText: String {
        if engine.steam.runningFolder != nil { return tr("Идёт игра") }
        if !engine.steam.isRunning { return tr("Steam закрыт и откроется сам вместе с игрой") }
        return engine.steam.isSignedIn ? tr("Steam открыт") : tr("Запущен, нужно войти")
    }
}

/// Закрывает Steam и всё, что работало вместе с ним.
private struct CloseSteamButton: View {
    var height: CGFloat = 36
    @Environment(EngineStore.self) private var engine

    var body: some View {
        Button { engine.quitSteam() } label: { Label(tr("Закрыть Steam"), systemImage: "power") }
            .buttonStyle(QuietButton(height: height)).disabled(engine.isPlaying || engine.isClosingSteam)
            .help(engine.isPlaying ? tr("Сначала закрой игру") : tr("Закроются и все процессы Windows"))
    }
}

/// На Mac уже есть обычный Steam: его библиотеку можно посмотреть сразу.
struct ExistingAccounts: View {
    @Environment(LibraryStore.self) private var store

    var body: some View {
        if !store.candidates.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(tr("На этом Mac уже есть Steam. Можно сразу посмотреть библиотеку, а остальное сделать потом."))
                    .font(.system(size: 13)).foregroundStyle(.white.opacity(0.72)).fixedSize(horizontal: false, vertical: true)
                ForEach(store.candidates) { account in
                    HStack(spacing: 12) {
                        Avatar(url: account.avatar, size: 34)
                        Text(account.displayName).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        Spacer()
                        Button(tr("Показать игры")) { Task { await store.connect(account) } }.buttonStyle(QuietButton())
                            .accessibilityLabel(tr("Показать игры \(account.displayName)"))
                    }
                }
            }
            .padding(16)
            .background(.white.opacity(0.05), in: .rect(cornerRadius: 14, style: .continuous))
        }
    }
}

/// Вопрос перед удалением. По умолчанию игры остаются: случайно их не потерять.
struct RemoveStoreDialog: View {
    @Environment(EngineStore.self) private var engine
    @Environment(Navigator.self) private var navigator
    @Environment(Preferences.self) private var preferences
    @State private var takesGames = false

    /// Программы уже нет, остались только игры.
    private var isOnlyGames: Bool { engine.phase != .ready }

    var body: some View {
        Dialog(width: 480, close: { navigator.isRemovingStore = false }) {
            Text(isOnlyGames ? tr("Удалить игры и сохранения?") : tr("Удалить Steam?")).font(.system(size: 20, weight: .bold))
            Text(isOnlyGames ? tr("Они попадут в Корзину. Место освободится, когда ты её очистишь.")
                : [tr("Удалится только Steam для игр Windows: обычный Steam, папки и избранное останутся. Вернуть его можно в любой момент, понадобится только войти снова."),
                   engine.hasDirectX12 ? tr("DirectX 12 после этого нужно будет добавить заново.") : nil].compactMap(\.self).joined(separator: " "))
                .font(.system(size: 14)).foregroundStyle(.white.opacity(0.75)).fixedSize(horizontal: false, vertical: true)
            if !isOnlyGames {
                VStack(spacing: 8) {
                    choice(tr("Оставить игры и сохранения"), engine.weight.map { tr("Освободится \($0.program.shortSizeText). Игры подхватятся, когда вернёшь Steam.") } ?? tr("Игры подхватятся, когда вернёшь Steam."), false)
                    choice(tr("Удалить всё"), engine.weight.map { tr("Игры и сохранения (\($0.games.shortSizeText)) попадут в Корзину.") } ?? tr("Игры и сохранения попадут в Корзину."), true)
                }
            }
            HStack(spacing: 12) {
                Spacer()
                Button(tr("Отмена")) { navigator.isRemovingStore = false }.buttonStyle(QuietButton()).keyboardShortcut(.cancelAction)
                Button(tr("Удалить")) {
                    navigator.isRemovingStore = false
                    navigator.isSettingUp = false
                    engine.removeSteam(withGames: isOnlyGames || takesGames)
                }
                .buttonStyle(DangerButton())
            }
            .padding(.top, 8)
        }
        .task { if engine.weight == nil { await engine.measure() } }
    }

    private func choice(_ title: String, _ detail: String, _ value: Bool) -> some View {
        let isSelected = takesGames == value
        return Button { takesGames = value } label: {
            HStack(spacing: 12) {
                Image(systemName: isSelected ? "largecircle.fill.circle" : "circle").font(.system(size: 17)).foregroundStyle(isSelected ? preferences.accentColor : .white.opacity(0.4))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 14, weight: .semibold))
                    Text(detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.65)).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .background(.white.opacity(isSelected ? 0.10 : 0.04), in: .rect(cornerRadius: 12, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Сколько скачается и что ещё поставится. Стоит под каждой кнопкой, которая начинает установку.
private struct InstallNote: View {
    var alignment = HorizontalAlignment.leading

    var body: some View {
        VStack(alignment: alignment, spacing: 4) {
            Text(tr("Загрузка около \(EngineInstaller.wholeDownload.shortSizeText), на диске около 3 ГБ."))
            if !EngineInstaller.hasRosetta { Text(GameStatus.rosettaNote).fixedSize(horizontal: false, vertical: true) }
        }
        .font(.system(size: 12)).foregroundStyle(.white.opacity(0.62))
    }
}

// MARK: - Пустая главная

/// Главная, пока не подключён ни один магазин.
struct EmptyHome: View {
    @Environment(LibraryStore.self) private var store
    @Environment(EngineStore.self) private var engine
    @Environment(Preferences.self) private var preferences
    @Environment(Navigator.self) private var navigator

    var body: some View {
        let setup = SteamSetup.current(store, engine, isGuided: true)
        ScrollView {
            VStack(spacing: 24) {
                OrbScene(level: setup?.level ?? 0, count: SetupStep.allCases.count, color: preferences.accentColor)
                    .overlay { Image(systemName: "gamecontroller.fill").font(.system(size: 26)).foregroundStyle(preferences.accentRGB.prefersBlackText ? .black : .white).accessibilityHidden(true) }
                    .frame(width: 250, height: 250)
                VStack(spacing: 8) {
                    Text(tr("Добро пожаловать в Basalt")).font(.system(size: 30, weight: .bold)).accessibilityAddTraits(.isHeader)
                    Text(setup == nil ? tr("Один раз установи Steam и войди в него. Потом здесь появятся твои игры.") : setup?.isPaused == true ? tr("Загрузка Steam на паузе") : tr("Steam подключается. Игры появятся здесь сами."))
                        .font(.system(size: 15)).foregroundStyle(.white.opacity(0.75)).multilineTextAlignment(.center)
                }
                // Магазин пока один, поэтому лишнего выбора нет: кнопка сразу начинает, а дальше видно, как всё идёт.
                Button {
                    if setup == nil {
                        navigator.isSettingUp = true
                        engine.installEngine()
                    }
                    navigator.show(.stores)
                } label: {
                    Label(setup == nil ? tr("Установить Steam") : setup?.step == .signIn || setup?.isPaused == true ? tr("Продолжить") : tr("Показать, как идёт"), systemImage: setup == nil ? "arrow.down.to.line" : "storefront")
                }
                .buttonStyle(PrimaryButton())
                if setup == nil { InstallNote(alignment: .center).multilineTextAlignment(.center) }
                ExistingAccounts()
            }
            .frame(maxWidth: 520)
            .padding(.horizontal, 32).padding(.vertical, 50)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.never)
        .defaultScrollAnchor(.center, for: .alignment)
        .background { Color.clear.contentShape(.rect).gesture(WindowDragGesture()) }
    }
}

/// «Магазины» в меню слева. Пока что-то ставится, здесь видно, сколько осталось.
struct StoresRow: View {
    @Environment(LibraryStore.self) private var store
    @Environment(EngineStore.self) private var engine
    @Environment(Preferences.self) private var preferences

    var body: some View {
        let setup = SteamSetup.current(store, engine, isGuided: false)
        SidebarRow(screen: .stores, title: tr("Магазины"), symbol: "storefront")
            .overlay(alignment: preferences.isSidebarCompact ? .topTrailing : .trailing) {
                if let setup, let step = setup.step {
                    Group {
                        if setup.problem != nil { Image(systemName: "exclamationmark.circle.fill").font(.system(size: 14)).foregroundStyle(.yellow) } else if setup.isPaused {
                            Image(systemName: "pause.circle.fill").font(.system(size: 14)).foregroundStyle(.white.opacity(0.6))
                        } else {
                            ZStack {
                                Circle().stroke(.white.opacity(0.18), lineWidth: 2.5)
                                Circle().trim(from: 0, to: setup.level / Double(SetupStep.allCases.count)).stroke(preferences.accentColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90))
                            }
                            .frame(width: 15, height: 15)
                            .animation(.smooth, value: setup.level)
                        }
                    }
                    .padding(.trailing, preferences.isSidebarCompact ? 4 : 11).padding(.top, preferences.isSidebarCompact ? 4 : 0)
                    .allowsHitTesting(false)
                    .help(step.title)
                    .accessibilityLabel(step.title)
                }
            }
    }
}
