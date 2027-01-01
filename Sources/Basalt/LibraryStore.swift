import AppKit
import Observation
import SteamLibrary
import WindowsEngine

enum LibraryFilter: String, Codable, Hashable, CaseIterable {
    case all, downloaded, favorites, played

    var title: String {
        switch self {
        case .all: tr("Все игры")
        case .downloaded: tr("Скачанные")
        case .favorites: tr("Избранное")
        case .played: tr("История")
        }
    }

    var symbol: String {
        switch self {
        case .all: "square.grid.2x2"
        case .downloaded: "internaldrive"
        case .favorites: "heart"
        case .played: "clock"
        }
    }

    func includes(_ game: Game, favorites: Set<Int>, installed: Set<Int>) -> Bool {
        switch self {
        case .all: true
        case .downloaded: installed.contains(game.id)
        case .favorites: favorites.contains(game.id)
        case .played: game.wasPlayed
        }
    }
}

/// Кнопки над списком: одни и те же для библиотеки, избранного и папок.
enum PlatformFilter: CaseIterable {
    case all, mac, windows

    var title: String {
        switch self {
        case .all: tr("Все")
        case .mac: "Mac"
        case .windows: "Windows"
        }
    }

    func includes(_ game: Game) -> Bool {
        switch self {
        case .all: true
        case .mac: game.platform == .mac
        case .windows: game.platform != .mac
        }
    }
}

/// История по дням: недавнее подробно, старое по месяцам.
struct HistoryDay: Identifiable, Equatable {
    let id: String
    var games: [Game]

    static func split(_ games: [Game], now: Date = Date()) -> [HistoryDay] {
        var days: [HistoryDay] = []
        for game in games.sorted(by: { ($0.lastPlayed ?? .distantPast) > ($1.lastPlayed ?? .distantPast) }) {
            let title = title(game.lastPlayed, now)
            if days.last?.id == title { days[days.count - 1].games.append(game) } else { days.append(HistoryDay(id: title, games: [game])) }
        }
        return days
    }

    private static func title(_ date: Date?, _ now: Date) -> String {
        guard let date else { return tr("Когда-то давно") }
        let calendar = Calendar.current, days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if days <= 0 { return tr("Сегодня") }
        if days == 1 { return tr("Вчера") }
        if days < 7 { return tr("На этой неделе") }
        let month = DateFormatter()
        month.locale = Translator.shared.locale
        month.setLocalizedDateFormatFromTemplate("LLLLyyyy")
        return month.string(from: date).firstUppercased
    }
}

extension InstallState {
    /// Проценты берём из общего расчёта загрузок, чтобы они везде совпадали.
    @MainActor func counted(_ id: Int) -> InstallState {
        guard case .downloading = self, let item = Loads.shared.item(id) else { return self }
        return .downloading(item.stage == .done ? 1 : item.part)
    }
}

/// Копия игры на диске и тот Steam, который ей управляет.
struct GameCopy: Equatable {
    enum Place { case mac, windows }
    let place: Place
    let state: InstallState
    let size: Int64?
}

enum LibrarySort: String, Codable, CaseIterable {
    // Русские значения остались от первых версий: под ними хранятся настройки.
    case recent = "Недавние", playtime = "Время в игре", name = "Название"

    var title: String {
        switch self {
        case .recent: tr("Недавние")
        case .playtime: tr("Время в игре")
        case .name: tr("Название")
        }
    }
}

@MainActor @Observable
final class LibraryStore {
    private(set) var candidates: [SteamAccount] = []
    private(set) var account: SteamAccount?
    private(set) var games: [Game] = []
    private(set) var isLoading = false
    private var couldNotRead = false
    var problem: String? {
        couldNotRead ? tr("Не удалось прочитать библиотеку Steam. Открой Steam, дождись загрузки библиотеки и нажми «Обновить».") : nil
    }
    private(set) var installs: [Int: InstallState] = [:]
    private var sizes: [Int: Int64] = [:]
    /// Игра, про удаление которой спрашивает Steam.
    private(set) var removing: Int?
    /// Игра, которую только что отправили в Steam.
    private(set) var launching: Int?
    /// Игра, ради которой Steam не удалось открыть.
    private(set) var failedToOpen: Int?
    /// Папки установленных игр для Mac.
    private var folders: [Int: String] = [:]
    /// Подменяется в проверках, чтобы не открывать настоящий Steam.
    var openURL: (URL) -> Bool = { NSWorkspace.shared.open($0) }

    private let steam: Steam
    /// Steam внутри движка: главный источник библиотеки.
    private let engineSteam: Steam
    private let logs: (mac: DownloadLog, windows: DownloadLog)
    private static let accountKey = "steamAccountID"
    private let defaults: UserDefaults
    /// По этим датам видно, что Steam дописал свои файлы.
    private var stamp: [Date] = []
    /// Аккаунт подключён только что: Steam ещё собирает его список.
    private var connected: Date?
    private var grown = Date.distantPast
    private(set) var isCollecting = false
    /// Уже посмотрели, есть ли сохранённый аккаунт. До этого пустую главную показывать рано.
    private(set) var hasStarted = false
    /// Стоит ли на этом Mac обычный Steam. Только он умеет запускать версии для Mac.
    private(set) var hasMacSteam: Bool
    private let findMacSteam: () -> Bool

    init(steam: Steam = Steam(), engineSteam: Steam? = nil, defaults: UserDefaults = .standard,
         findMacSteam: @escaping () -> Bool = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.valvesoftware.steam") != nil }) {
        let home = EngineHome()
        (self.steam, self.defaults, self.findMacSteam) = (steam, defaults, findMacSteam)
        self.engineSteam = engineSteam ?? Steam(root: home.steam, drive: home.drive)
        logs = (DownloadLog(steam: steam.root), DownloadLog(steam: self.engineSteam.root))
        hasMacSteam = findMacSteam()
    }

    func start() async {
        defer { hasStarted = true }
        findAccounts()
        let engine = (try? engineSteam.accounts()) ?? []
        hideNames(engine + candidates)
        let saved = defaults.string(forKey: Self.accountKey)
        // Показанный в прошлый раз аккаунт, а если его нет, тот, в который войдёт Steam в движке.
        if let match = (engine + candidates).first(where: { String($0.id) == saved }) ?? engine.first(where: \.isRemembered) { await connect(match) }
    }

    private func hideNames(_ accounts: [SteamAccount]) {
        for account in accounts {
            Journal.shared.hide(account.displayName)
            Journal.shared.hide(account.loginName)
        }
    }

    /// Аккаунты обычного Steam: их библиотеку можно показать ещё до установки движка.
    func findAccounts() {
        candidates = (try? steam.accounts()) ?? []
        hasMacSteam = findMacSteam()
    }

    /// В Steam движка выполнен вход: показываем библиотеку именно этого аккаунта.
    func followEngine() async {
        guard let current = try? engineSteam.accounts().first, current.id != account?.id else { return }
        await connect(current)
    }

    func connect(_ account: SteamAccount) async {
        defaults.set(String(account.id), forKey: Self.accountKey)
        hideNames([account])
        self.account = account
        (games, stamp, connected, grown) = ([], [], Date(), .distantPast)
        await reload()
    }

    func disconnect() {
        defaults.removeObject(forKey: Self.accountKey)
        (account, games, couldNotRead, isCollecting, connected) = (nil, [], false, false, nil)
        findAccounts()
    }

    func reload() async {
        guard let account, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        let steam = steam, engineSteam = engineSteam, started = Date()
        let (loaded, fresh) = await Task.detached(priority: .userInitiated) { () -> ([Game]?, [Date]) in
            let stamp = engineSteam.stamp(for: account) + steam.stamp(for: account)
            // Одна копия Steam может ничего не знать об этом аккаунте, это не ошибка.
            let lists = [engineSteam, steam].compactMap { source -> [Game]? in
                guard (try? source.accounts())?.contains(where: { $0.id == account.id }) == true else { return nil }
                do { return try source.games(for: account) } catch {
                    Journal.shared.fail("библиотека", "не прочиталась", error)
                    return nil
                }
            }
            guard let first = lists.first else { return (nil, stamp) }
            return (lists.dropFirst().reduce(first.merged(with: [])) { $0.merged(with: $1) }, stamp)
        }.value
        // Что скачано, узнаём до первого показа, чтобы главная не сменила картинку на глазах.
        if games.isEmpty { await refreshInstalls() }
        guard self.account == account else { return }
        stamp = fresh
        if let loaded {
            if loaded.count > games.count, !games.isEmpty || loaded.isEmpty { grown = Date() }
            if loaded.count != games.count { Journal.shared.note("библиотека", "игр \(loaded.count), прочитана за \(Int(-started.timeIntervalSinceNow * 1000)) мс") }
            if loaded != games { games = loaded }
        }
        updateCollecting()
        couldNotRead = loaded == nil && !isCollecting
        await refreshInstalls()
    }

    /// Перечитывает список, если Steam его изменил: купили игру, поиграли или он ещё собирает данные нового аккаунта.
    func reloadIfChanged() async {
        guard let account, !isLoading else { return }
        let steam = steam, engineSteam = engineSteam
        let fresh = await Task.detached(priority: .utility) { engineSteam.stamp(for: account) + steam.stamp(for: account) }.value
        if fresh != stamp { await reload() } else {
            updateCollecting()
            if games.isEmpty, !isCollecting { couldNotRead = true }
        }
    }

    /// После первого входа Steam несколько минут дописывает свои файлы.
    private func updateCollecting(now: Date = Date()) {
        let isNew = connected.map { now.timeIntervalSince($0) < 600 } ?? false
        let new = isNew && (games.isEmpty || now.timeIntervalSince(grown) < 45)
        if isCollecting != new { isCollecting = new }
    }

    func refreshInstalls() async {
        let steam = steam
        let (fresh, weights, names) = await Task.detached(priority: .utility) { (steam.installs(), steam.installSizes(), steam.installFolders()) }.value
        folders = names
        let present = findMacSteam()
        if present != hasMacSteam { hasMacSteam = present }
        Notices.shared.follow(installs, fresh)
        if fresh != installs { installs = fresh }
        if weights != sizes { sizes = weights }
        if let id = removing, fresh[id] == nil { removing = nil }
    }

    /// Установленная или скачиваемая копия игры. Родная для Mac важнее.
    func copy(of game: Game, _ engine: EngineStore) -> GameCopy? {
        if let state = installs[game.id] { return GameCopy(place: .mac, state: state.counted(game.id), size: sizes[game.id]) }
        return engine.installs[game.id].map { GameCopy(place: .windows, state: $0.counted(game.id), size: engine.sizes[game.id]) }
    }

    /// Родная версия для Mac лучше: ей не нужен движок. Но если стоит только Windows-копия, играть будем в неё.
    func runsNatively(_ game: Game, _ engine: EngineStore) -> Bool {
        game.platform == .mac && hasMacSteam && copy(of: game, engine)?.place != .windows
    }

    /// Точный размер установленной копии, а до установки размер той версии, которая встанет.
    func size(of game: Game, _ engine: EngineStore) -> Int64? {
        copy(of: game, engine)?.size ?? (runsNatively(game, engine) ? game.size : game.windowsSize ?? game.size)
    }

    /// Сначала установленные, потом те, в которые играли, потом остальные.
    func speedOrder(_ engine: EngineStore) -> [Int] {
        let installed = installed(engine)
        return games.sorted {
            let left = (installed.contains($0.id) ? 1 : 0, $0.minutesPlayed, $0.id), right = (installed.contains($1.id) ? 1 : 0, $1.minutesPlayed, $1.id)
            return left > right
        }.map(\.id)
    }

    func game(inFolder name: String) -> Int? { folders.first { $0.value.lowercased() == name.lowercased() }?.key }

    func installed(_ engine: EngineStore) -> Set<Int> { Set(installs.keys).union(engine.installs.keys) }

    /// Скачанные до конца: без тех, что ещё качаются.
    func ready(_ engine: EngineStore) -> Set<Int> {
        Set(installs.filter { $0.value == .installed }.keys).union(engine.installs.filter { $0.value == .installed }.keys)
    }

    /// Что сейчас качают оба Steam. Возвращает то, что только что докачалось.
    func followLoads(_ engine: EngineStore) async -> Set<Int> {
        let steam = steam, engineSteam = engineSteam, hasEngine = engine.phase == .ready, logs = logs, engineOpened = engine.steam.isRunning ? engine.steam.opened ?? .distantPast : nil
        let macOpened = NSRunningApplication.runningApplications(withBundleIdentifier: "com.valvesoftware.steam").first.map { $0.launchDate ?? .distantPast }
        let (mac, windows, macReady, windowsReady) = await Task.detached(priority: .utility) { () -> ([Int: SteamDownload], [Int: SteamDownload], Set<Int>, Set<Int>) in
            func ready(_ steam: Steam) -> Set<Int> { Set(steam.installs().filter { $0.value == .installed }.keys) }
            return (steam.downloads(logs.mac, opened: macOpened), hasEngine ? engineSteam.downloads(logs.windows, opened: engineOpened) : [:], ready(steam), hasEngine ? ready(engineSteam) : [])
        }.value
        return Loads.shared.update(mac: mac, windows: windows, macReady: macReady, windowsReady: windowsReady)
    }

    /// Окно загрузок того Steam, который качает игру.
    func showLoads(_ place: GameCopy.Place, _ engine: EngineStore) {
        if place == .windows { engine.showDownloads() } else { _ = openURL(URL(string: "steam://open/downloads")!) }
    }

    /// Удаляет игру Steam, поэтому без него никак. Оставленные игры убирают все вместе в «Магазинах».
    func canRemove(_ game: Game, _ engine: EngineStore) -> Bool { copy(of: game, engine) != nil && (installs[game.id] != nil || !engine.isKept(game.id)) }

    /// Просит удалить игру тот Steam, который её поставил. Файлы Basalt сам не трогает.
    func uninstall(_ game: Game, _ engine: EngineStore, leftovers: GameLeftovers? = nil, isClean: Bool = false) {
        guard canRemove(game, engine), let copy = copy(of: game, engine) else { return }
        if copy.place == .windows { return engine.uninstall(game, leftovers: leftovers, isClean: isClean) }
        guard let url = URL(string: "steam://uninstall/\(game.id)"), openURL(url) else { return }
        removing = game.id
        Task {
            try? await Task.sleep(for: .seconds(60))
            if removing == game.id { removing = nil }
        }
    }

    #if DEBUG
    func preview(installs: [Int: InstallState], sizes: [Int: Int64] = [:]) { (self.installs, self.sizes) = (installs, sizes) }
    #endif

    /// Запускает или ставит игру через Steam для Mac: он сам проверит обновления и лицензию.
    @discardableResult
    func openInSteam(_ game: Game) -> Bool {
        let action = installs[game.id] == .installed ? "rungameid" : "install"
        guard let url = URL(string: "steam://\(action)/\(game.id)"), openURL(url) else {
            failedToOpen = game.id
            return false
        }
        failedToOpen = nil
        if installs[game.id] != .installed { Notices.shared.expect(game.id) }
        launching = game.id
        Task {
            try? await Task.sleep(for: .seconds(8))
            if launching == game.id { launching = nil }
        }
        return true
    }

    /// Последняя запущенная игра: её арт идёт в фон и в образец карточки.
    var featured: Game? { games.max { ($0.lastPlayed ?? .distantPast) < ($1.lastPlayed ?? .distantPast) } }

    /// Одно число на весь запуск, чтобы случайный баннер не менялся при каждой перерисовке.
    private let seed = Int.random(in: 0..<1_000_000)

    /// Случайная игра, выбранная в этот раз. Держим её, даже когда список вокруг меняется.
    @ObservationIgnored private var picked: Int?

    private func pick(_ games: [Game]) -> Game? {
        if let game = games.first(where: { $0.id == picked }) { return game }
        let games = games.contains { $0.hero != nil } ? games.filter { $0.hero != nil } : games
        guard !games.isEmpty else { return nil }
        let game = games[seed % games.count]
        picked = game.id
        return game
    }

    /// Сначала то, во что можно играть сразу, потом игры, которым не хватает только Steam. Ничего не скачано: любая, что пойдёт на Mac.
    func banner(_ settings: Settings, _ engine: EngineStore) -> Game? {
        switch settings.banner {
        case .off: return nil
        case .mostPlayed: return visible(.played, sort: .playtime, settings: settings).first
        case .last, .random:
            let downloaded = visible(.downloaded, sort: .recent, settings: settings, installed: ready(engine))
            for games in [downloaded.filter { !needsSteam($0, engine) }, downloaded] where !games.isEmpty {
                if settings.banner == .last, let last = games.first, last.wasPlayed { return last }
                return pick(games)
            }
            return pick(visible(.all, sort: .name, settings: settings).filter { runsNatively($0, engine) || $0.antiCheat != .blocking })
        }
    }

    /// Стоит только копия для Windows, а Steam от Basalt удалён.
    func needsSteam(_ game: Game, _ engine: EngineStore) -> Bool { installs[game.id] == nil && engine.isKept(game.id) }

    /// `banner`: игра с большой картинки, второй раз рядом с ней её не показываем.
    func games(for section: HomeSection, settings: Settings, banner: Game? = nil) -> [Game] {
        switch section {
        case .recent: return visible(.played, sort: .recent, settings: settings).filter { $0.id != banner?.id }
        case .favorites: return visible(.favorites, sort: settings.sort, settings: settings)
        case .mostPlayed: return visible(.played, sort: .playtime, settings: settings)
        case .macUnplayed:
            return visible(.all, platform: .mac, sort: .name, settings: settings)
                .filter { !$0.wasPlayed && $0.cover != nil }
                .sorted { ($0.releaseDate ?? .distantPast) > ($1.releaseDate ?? .distantPast) }
        }
    }

    private func isShown(_ game: Game, in filter: LibraryFilter, _ settings: Settings, _ installed: Set<Int>) -> Bool {
        filter.includes(game, favorites: settings.favorites, installed: installed) && !settings.hiddenGames.contains(game.id)
            && !(settings.hidesCoverless && game.cover == nil)
    }

    func count(_ filter: LibraryFilter, settings: Settings, installed: Set<Int>) -> Int {
        games.count { isShown($0, in: filter, settings, installed) }
    }

    func visible(_ filter: LibraryFilter, folder: Folder? = nil, platform: PlatformFilter = .all, sort: LibrarySort, search: String = "", settings: Settings, installed: Set<Int> = []) -> [Game] {
        let query = search.trimmingCharacters(in: .whitespaces)
        let own = folder.map { Set($0.games) }
        let found = games.filter {
            isShown($0, in: filter, settings, installed) && platform.includes($0) && own?.contains($0.id) != false && (query.isEmpty || $0.name.localizedStandardContains(query))
        }
        let byName: (Game, Game) -> Bool = { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return switch sort {
        case .name:
            found.sorted(by: byName)
        case .playtime:
            found.sorted { $0.minutesPlayed == $1.minutesPlayed ? byName($0, $1) : $0.minutesPlayed > $1.minutesPlayed }
        case .recent:
            found.sorted {
                let left = $0.lastPlayed ?? .distantPast, right = $1.lastPlayed ?? .distantPast
                return left == right ? byName($0, $1) : left > right
            }
        }
    }
}
