import AppKit
import Observation
import SteamLibrary
import WindowsEngine

/// Движок для игр Windows: установка, Windows-версия Steam и запуск игр через неё.
@MainActor @Observable
final class EngineStore {
    enum Phase: Equatable {
        case missing, installing(EngineStep, DownloadProgress?), paused(DownloadProgress), ready, failed(String)
    }

    enum Action: Equatable {
        case installEngine, restartSteam, pauseInstallation, cancelInstallation, removeSteam(withGames: Bool), showSteam, quitSteam, signOut, closeSteamWindow, install(Int), uninstall(Int), play(Int)
        case connectDirectX12, installDirectX12, disconnectDirectX12
    }

    /// Режим DirectX 12: работает на файлах Apple, которые скачивает сам пользователь.
    enum DirectX12State: Equatable {
        case missing, found(URL), connecting, ready(String), failed(String)
    }

    /// Что показать на странице игры для Windows.
    enum GameState: Equatable {
        case blocked, engineMissing, engineInstalling(EngineStep, DownloadProgress?), enginePaused(DownloadProgress), engineFailed(String)
        case signIn, missing, downloading(Double?), ready, starting, running, closedEarly
    }

    /// Связь со Steam для индикатора в меню и настройках.
    enum Connection: Equatable {
        /// Движка ещё нет: видна только библиотека из Steam для Mac.
        case library
        case signedIn
        /// Steam закрыт, но войдёт сам.
        case saved
        case connecting, leaving, signedOut, offline
    }

    /// Запуск, который сейчас показан на весь экран.
    struct Launch: Equatable {
        enum Stage { case steam, game, running, closedEarly, timedOut }
        let game: Game
        /// Версия для Mac: её открывает обычный Steam, без движка.
        var isNative = false
        var stage: Stage
    }

    private(set) var phase: Phase { didSet { if phase.logText != oldValue.logText { Journal.shared.note("движок", phase.logText) } } }
    private(set) var connection = Connection.library
    /// Когда Steam открыт, но не подключён.
    private var offlineSince: Date?
    private var isLeaving = false
    /// Выйти не вышло: Steam не закрылся.
    private(set) var signOutFailed = false
    private(set) var launch: Launch?
    /// Последняя игра, запущенная кнопкой в Basalt.
    private var launched: Game?
    /// Сыгранные игры и их настоящий FPS.
    let history: PlayHistory
    private(set) var steam = WindowsSteam.Status()
    private(set) var directX12 = DirectX12State.missing { didSet { if directX12.logText != oldValue.logText { Journal.shared.note("DirectX 12", directX12.logText) } } }
    /// Какую версию DirectX требует игра. Подключает `SpeedStore`.
    var requiredDirectX: (Int) -> Int? = { _ in nil }
    private(set) var installs: [Int: InstallState] = [:]
    /// Сколько места занимает каждая установленная игра.
    private(set) var sizes: [Int: Int64] = [:]
    /// Игра, про удаление которой спрашивает Steam.
    private(set) var removing: Int?
    private var removalAsked = Date.distantPast
    /// Сколько места занимают Steam и его игры.
    private(set) var weight: EngineHome.Weight?
    /// Сколько памяти занимают Steam и службы Windows.
    private(set) var load: Int64?
    private(set) var isClosingSteam = false
    /// Steam от Basalt сейчас удаляется.
    private(set) var isRemovingSteam = false
    /// Steam удалили, а игры оставили.
    private(set) var keepsGames: Bool
    private var folders: [Int: String] = [:]
    /// Игры на Unity: им Basalt сам уменьшает картинку.
    private(set) var unityGames: Set<Int> = []
    /// Закрывать окно Steam, когда игра началась.
    private var lightensSteam = true
    /// Игра, которую отправили в Steam, и её состояние в тот момент.
    private var starting: (id: Int, since: Date, before: InstallState?)?
    private var running: (folder: String, since: Date)?
    private var closedEarly: Int?
    /// Когда мы запустили Steam. Пока он открывается, второй раз запускать нельзя.
    private var steamStarted: Date?
    /// Просьба, которую выполним, когда Steam откроется и вход будет выполнен.
    private var waiting: (() -> Void)?
    private var installation: Task<Void, Never>?
    /// Установку не ставят на паузу, а отменяют совсем.
    private var forgetsDownloads = false

    /// Подменяется в проверках, чтобы не запускать настоящий движок.
    var perform: ((Action) -> Void)?

    private let home: EngineHome
    private var control: WindowsSteam
    private let library: Steam

    init(home: EngineHome = EngineHome()) {
        self.home = home
        var control = WindowsSteam(home: home)
        control.onFailure = { _ in
            Task { @MainActor in Problems.shared.show(tr("Steam не запускается"), tr("Перезапусти Mac и попробуй ещё раз. Если не поможет, собери отчёт в настройках.")) }
        }
        self.control = control
        library = Steam(root: home.steam, drive: home.drive)
        phase = home.isReady ? .ready : .missing
        keepsGames = home.keepsGames
        history = PlayHistory(file: home.root.appending(path: "played.json"))
        // Basalt закрыли посреди загрузки: предложим продолжить.
        if phase == .missing, let left = installer.unfinished, left.received < left.total { phase = .paused(left) }
        self.control.onClose = { [weak self] in Task { @MainActor in self?.steamClosed() } }
    }

    private var installer: EngineInstaller {
        EngineInstaller(home: home, support: Bundle.main.resourceURL ?? URL(filePath: "/"))
    }

    private var twelve: DirectX12 { DirectX12(home: home, support: Bundle.main.resourceURL ?? URL(filePath: "/")) }

    // MARK: - Состояние

    func start() async {
        if phase == .ready {
            do { try installer.refreshSupportFiles() } catch {
                Journal.shared.fail("движок", "файлы Basalt не обновились", error)
                Problems.shared.show(tr("Не удалось обновить движок"), tr("Игры могут работать хуже. Закрой Basalt и открой ещё раз."))
            }
            await rebuildDirectX12()
        }
        await refresh()
    }

    /// После переустановки движка или обновления Basalt режим собирается заново. Запущенную игру не трогаем.
    private func rebuildDirectX12() async {
        guard control.status().runningFolder == nil else { return }
        let twelve = twelve
        await Task.detached(priority: .userInitiated) {
            do { try twelve.refresh() } catch { Journal.shared.fail("DirectX 12", "не пересобрался", error) }
        }.value
    }

    func refresh(games: [Game] = [], settings: Settings? = nil) async {
        guard phase == .ready, perform == nil else { return }
        let control = control, library = library, home = home, known = folders
        checkDirectX12()
        let (status, manifests, names, weights, unity) = await Task.detached(priority: .utility) {
            let names = library.installFolders()
            let unity = names == known ? nil : Set(names.filter { UnityGame(folder: home.gameFolder($0.value)) != nil }.keys)
            return (control.status(), library.installs(), names, library.installSizes(), unity)
        }.value
        if let unity { unityGames = unity }
        if let settings { lightensSteam = settings.lightensSteam }
        update(status: status, installs: manifests, folders: names, sizes: weights)
        if status.runningFolder == nil {
            let sessions = await Task.detached(priority: .utility) { control.takeSessions() }.value
            for session in sessions { record(session) }
        }
        // Список держим свежим: игру могут запустить и из окна Steam.
        if let settings, !games.isEmpty { control.writeGameList(options(games, settings)) }
    }

    func record(_ session: PlayedSession) {
        Journal.shared.note("игра", "\(number(session.folder)): \(session.seconds) с, FPS \(session.fps.map(String.init) ?? "не измерен"), медленных \(Int(session.slowShare * 100))%")
        guard let id = folders.first(where: { $0.value.lowercased() == session.folder })?.key else { return }
        history.add(id, seconds: session.seconds, fps: session.fps, slowShare: session.slowShare, ended: session.ended)
    }

    /// Отдельно от чтения с диска, чтобы проверить переходы без Windows.
    func update(status: WindowsSteam.Status, installs: [Int: InstallState], folders: [Int: String], sizes: [Int: Int64] = [:], now: Date = Date()) {
        if self.installs != installs { self.installs = installs }
        self.folders = folders
        if self.sizes != sizes { self.sizes = sizes }
        if let id = removing, installs[id] == nil || now.timeIntervalSince(removalAsked) > 60 { removing = nil }
        if let folder = status.runningFolder {
            if running?.folder != folder {
                running = (folder, now)
                Journal.shared.note("игра", "\(number(folder)) открылась")
                if lightensSteam { if let perform { perform(.closeSteamWindow) } else { control.closeWindow() } }
            }
            if let starting, name(starting.id) == folder { self.starting = nil }
        } else if let ended = running {
            let seconds = Int(now.timeIntervalSince(ended.since))
            Journal.shared.note("игра", "\(number(ended.folder)) закрылась через \(seconds) с", seconds < 20 ? .warning : .info)
            // Игра, закрывшаяся за несколько секунд, скорее всего не запустилась.
            if now.timeIntervalSince(ended.since) < 20 { closedEarly = folders.first { $0.value.lowercased() == ended.folder }?.key }
            running = nil
            cleanUp(after: DateInterval(start: ended.since - 60, end: max(now, ended.since)))
            if let launched, launched.id == closedEarly { launch = Launch(game: launched, stage: .closedEarly) }
        }
        // Пока Steam открывается, ждём дольше: он может обновляться или просить войти.
        if status.isSignedIn, !steam.isSignedIn { starting?.since = now }
        if let waiting = starting, now.timeIntervalSince(waiting.since) > (status.isSignedIn ? 90 : 240) || installs[waiting.id] != waiting.before { starting = nil }
        if steam != status { steam = status }
        followLaunch()
        if status.isSignedIn {
            steamStarted = nil
            let action = waiting
            waiting = nil
            action?()
        } else if let since = steamStarted, now.timeIntervalSince(since) > 60, !status.isRunning {
            (steamStarted, waiting) = (nil, nil)
        }
        updateConnection(now)
    }

    private func updateConnection(_ now: Date = Date()) {
        if steam.isRunning, !steam.isSignedIn { offlineSince = offlineSince ?? now } else { offlineSince = nil }
        let new: Connection = if phase != .ready { .library }
            else if isLeaving { .leaving }
            else if steam.isSignedIn { .signedIn }
            else if steam.isRunning { !steam.hasSavedLogin ? .signedOut : now.timeIntervalSince(offlineSince ?? now) < 60 ? .connecting : .offline }
            else if steamStarted != nil { .connecting }
            else { steam.hasSavedLogin ? .saved : .signedOut }
        if connection != new {
            Journal.shared.note("Steam", "связь: \(new)", new == .offline ? .warning : .info)
            connection = new
        }
    }

    /// Ведёт экран запуска вслед за тем, что происходит на самом деле.
    private func followLaunch() {
        guard var now = launch, !now.isNative, now.stage == .steam || now.stage == .game else { return }
        if let folder = running?.folder, folder == name(now.game.id) {
            now.stage = .running
        } else if case .downloading = installs[now.game.id] {
            // Steam сначала обновляет игру: ход загрузки видно на карточке.
            return launch = nil
        } else if starting?.id == now.game.id {
            now.stage = steam.isSignedIn ? .game : .steam
        } else {
            now.stage = .timedOut
        }
        if now.stage == .timedOut { Journal.shared.warn("игра", "\(now.game.id) так и не открылась") }
        if launch != now { launch = now }
    }

    func hideLaunch() { launch = nil }

    /// Игру для Mac открывает обычный Steam, а о её старте сообщает macOS.
    func showNativeLaunch(_ game: Game) {
        launch = Launch(game: game, isNative: true, stage: .game)
        Task {
            try? await Task.sleep(for: .seconds(45))
            if launch == Launch(game: game, isNative: true, stage: .game) { launch = nil }
        }
    }

    func nativeStarted(_ id: Int) {
        if let now = launch, now.isNative, now.game.id == id { launch = Launch(game: now.game, isNative: true, stage: .running) }
    }

    /// Ждём, пока откроется игра: проверять состояние нужно часто.
    var isLaunching: Bool { launch.map { !$0.isNative && ($0.stage == .steam || $0.stage == .game) } ?? false }
    var isPlaying: Bool { steam.runningFolder != nil }

    private func checkDirectX12() {
        if directX12 == .connecting { return }
        let new: DirectX12State
        if let version = twelve.version { new = .ready(version) } else if let image = DirectX12.findImage() { new = .found(image) } else { new = .missing }
        // Ошибку показываем, пока не изменится то, из-за чего она появилась.
        if case .failed = directX12, !isReady(new) { return }
        if directX12 != new { directX12 = new }
    }

    private func isReady(_ state: DirectX12State) -> Bool { if case .ready = state { true } else { false } }

    var hasDirectX12: Bool { if case .ready = directX12 { true } else { false } }

    /// Свой выбор на странице игры важнее требований из магазина.
    func usesDirectX12(_ game: Game, _ settings: Settings) -> Bool {
        hasDirectX12 && (settings.directX12Games[game.id] ?? (requiredDirectX(game.id) == 12))
    }

    /// Игру в журнале называем номером из магазина, а не именем.
    private func number(_ folder: String) -> String { folders.first { $0.value.lowercased() == folder }.map { "\($0.key)" } ?? "незнакомая игра" } // журнал

    private func name(_ id: Int) -> String? { folders[id]?.lowercased() }

    func state(of game: Game) -> GameState {
        if game.antiCheat == .blocking { return .blocked }
        switch phase {
        case .missing: return .engineMissing
        case .installing(let step, let part): return .engineInstalling(step, part)
        case .paused(let part): return .enginePaused(part)
        case .failed(let text): return .engineFailed(text)
        case .ready: break
        }
        if let folder = steam.runningFolder, folder == name(game.id) { return .running }
        if steam.isRunning, !steam.isSignedIn { return .signIn }
        if starting?.id == game.id { return .starting }
        switch installs[game.id] {
        case .installed: return closedEarly == game.id ? .closedEarly : .ready
        case .downloading(let part): return .downloading(part)
        case nil: return .missing
        }
    }

    /// Ускоритель меняет код игры в памяти, поэтому для сетевых игр он выключен: античит принял бы это за взлом.
    static func canAccelerate(_ game: Game) -> Bool { !game.hasMultiplayer && game.antiCheat == .none }

    // MARK: - Действия

    func installEngine() {
        if let perform { return perform(.installEngine) }
        guard installation == nil else { return }
        phase = .installing(EngineInstaller.hasRosetta ? .download : .rosetta, nil)
        installation = Task {
            do {
                try await installer.install { step, part in
                    Task { @MainActor in if self.installation != nil { self.phase = .installing(step, part) } }
                }
                await rebuildDirectX12()
                installation = nil
                keepsGames = false
                phase = .ready
                await refresh()
            } catch {
                let isStopped = error is CancellationError || Task.isCancelled
                installation = nil
                // Остановил сам человек, это не ошибка.
                if !isStopped { Journal.shared.fail("движок", "не установился", error) }
                if isStopped, forgetsDownloads { installer.forgetDownloads() }
                phase = isStopped ? (forgetsDownloads ? nil : installer.unfinished).map { .paused($0) } ?? .missing : .failed(Self.explain(error))
                forgetsDownloads = false
            }
        }
    }

    /// Скачанное остаётся на диске: продолжим с того же места, даже после перезапуска.
    func pauseInstallation() {
        if let perform { return perform(.pauseInstallation) }
        installation?.cancel()
    }

    func cancelInstallation() {
        if let perform { return perform(.cancelInstallation) }
        if let installation {
            forgetsDownloads = true
            installation.cancel()
        } else {
            installer.forgetDownloads()
            phase = .missing
        }
    }

    var canRemoveSteam: Bool { canSignOut && installation == nil && directX12 != .connecting && (phase == .ready || keepsGames) }

    /// Удаляет Steam, поставленный Basalt. Сначала выходим из аккаунта: ключ входа не должен остаться ни на диске, ни в Корзине.
    func removeSteam(withGames: Bool) {
        guard canRemoveSteam else { return }
        if let perform { return perform(.removeSteam(withGames: withGames)) }
        (waiting, starting, steamStarted, launch, launched, signOutFailed) = (nil, nil, nil, nil, nil, false)
        isRemovingSteam = true
        isLeaving = phase == .ready
        updateConnection()
        let control = control, home = home, isInstalled = phase == .ready
        Task {
            Journal.shared.note("движок", withGames ? "удаляем Steam вместе с играми" : "удаляем Steam, игры остаются")
            let isOut = isInstalled ? await control.signOut() : true
            do {
                guard isOut else { throw CocoaError(.fileWriteUnknown) }
                try await Task.detached(priority: .userInitiated) {
                    if isInstalled { await home.stop() }
                    try home.remove(withGames: withGames)
                }.value
                Journal.shared.note("движок", "Steam удалён")
            } catch {
                Journal.shared.fail("движок", "Steam не удалился", error)
                Problems.shared.show(tr("Steam не удалился"), isOut ? tr("Перезапусти Mac и попробуй ещё раз.") : tr("Он не закрылся. Закрой его сам и попробуй ещё раз."))
            }
            (isRemovingSteam, isLeaving, weight, keepsGames) = (false, false, nil, home.keepsGames)
            phase = home.isReady ? .ready : .missing
            if phase == .missing { update(status: WindowsSteam.Status(), installs: [:], folders: [:]) }
            checkDirectX12()
            await refresh()
        }
    }

    var directX12License: URL { twelve.license }

    /// Ставит DirectX 12 из образа, скачанного с сайта Apple.
    func installDirectX12(from file: URL) {
        if let perform { return perform(.installDirectX12) }
        guard phase == .ready, directX12 != .connecting, steam.runningFolder == nil else { return }
        directX12 = .connecting
        let twelve = twelve
        Task {
            let result: Result<Void, Error>
            do {
                try await Task.detached(priority: .userInitiated) { try await twelve.install(from: file) }.value
                result = .success(())
            } catch { result = .failure(error) }
            directX12 = .missing
            checkDirectX12()
            if case .failure(let error) = result {
                Journal.shared.fail("DirectX 12", "не установился", error)
                directX12 = .failed(Self.explain(error))
            }
        }
    }

    private static func explain(_ error: Error) -> String {
        switch error as? DirectX12.Problem {
        case .notApple: return tr("Это не тот файл. Нужен \(DirectX12.fileName) с сайта Apple.")
        case .otherVersion(let found): return tr("Это версия \(found), а Basalt работает с \(DirectX12.version). Скачай её по кнопке ниже.")
        case .unreadable: return tr("Файл не открылся. Возможно, он скачался не до конца. Скачай его ещё раз.")
        case .engineVersion: return tr("Файлы движка изменены. Удали движок и установи его ещё раз.")
        case nil: break
        }
        return switch error as? EngineProblem {
        case .noRosetta: tr("Rosetta от Apple не установилась. Проверь интернет и попробуй ещё раз.")
        case .noSpace: tr("Не хватает места на диске. Освободи немного и попробуй ещё раз.")
        case .download(let name): tr("Не удалось скачать \(name). Проверь интернет и нажми «Повторить»: загрузка продолжится с того же места.")
        case .damaged(let name): tr("Файл \(name) скачался с ошибкой. Попробуй ещё раз.")
        case .unexpectedFile(let name): tr("Незнакомая версия файла \(name).")
        case .step(let name): tr("Не получилось: \(tr(ready: name)).")
        // Незнакомую ошибку человеку не пересказываем: подробности есть в журнале.
        case nil: tr("Что-то пошло не так. Попробуй ещё раз, а если не поможет, собери отчёт в настройках.")
        }
    }

    func connectDirectX12() {
        if let perform { return perform(.connectDirectX12) }
        guard phase == .ready, steam.runningFolder == nil, let image = DirectX12.findImage() else { return }
        directX12 = .connecting
        let twelve = twelve
        Task {
            let result = await Task.detached(priority: .userInitiated) { Result { try twelve.connect(image) } }.value
            directX12 = .missing
            switch result {
            case .success: checkDirectX12()
            case .failure(let error):
                Journal.shared.fail("DirectX 12", "образ не подключился", error)
                directX12 = .failed(Self.explain(error))
            }
        }
    }

    func disconnectDirectX12() {
        if let perform { return perform(.disconnectDirectX12) }
        guard steam.runningFolder == nil else { return }
        do { try twelve.disconnect() } catch { Journal.shared.fail("DirectX 12", "не удалился", error) }
        checkDirectX12()
    }

    func showSteam(_ settings: Settings) {
        // Окно могли закрыть только что, а список программ обновляется раз в несколько секунд.
        if perform == nil { steam = control.status() }
        // Steam уже открывается или ждёт входа: показываем его окно, а не запускаем ещё один.
        if isSteamOpening { return perform == nil ? activateSteam() : () }
        markStarted()
        if let perform { return perform(.showSteam) }
        control.showWindow(isRunning: steam.isRunning)
    }

    /// Окно Steam не видно или оно чёрное: закрываем его и открываем с нашими настройками.
    func restartSteam() {
        guard steam.runningFolder == nil, !isLeaving, !isRemovingSteam else { return }
        if let perform { return perform(.restartSteam) }
        // Кнопка входа на это время уступает место «Открываю Steam».
        steamStarted = Date()
        steam = WindowsSteam.Status()
        updateConnection()
        let control = control, home = home
        Task {
            Journal.shared.note("Steam", "открываем заново")
            await control.quit()
            for _ in 0..<8 where control.status().isRunning { try? await Task.sleep(for: .seconds(1)) }
            // Не послушался: останавливаем вместе со службами Windows. Игра не идёт, терять нечего.
            if control.status().isRunning { await home.stop() }
            steamStarted = Date()
            control.showWindow(isRunning: false)
        }
    }

    /// Steam остаётся открытым, а то, что игра забыла закрыть, завершаем. Даём ей несколько секунд сделать это самой.
    private func cleanUp(after game: DateInterval) {
        guard perform == nil else { return }
        let control = control
        Task {
            try? await Task.sleep(for: .seconds(10))
            guard steam.runningFolder == nil, starting == nil else { return }
            let count = await control.clean(after: game)
            if count > 0 { Journal.shared.note("игра", "после неё остались процессы: \(count), завершены") }
        }
    }

    /// Steam и все службы Windows. Игра при этом не должна идти.
    func quitSteam() {
        guard steam.runningFolder == nil, !isClosingSteam else { return }
        if let perform { return perform(.quitSteam) }
        isClosingSteam = true
        let control = control
        Task {
            Journal.shared.note("Steam", "закрываем вместе со службами Windows")
            await control.quitCompletely()
            (isClosingSteam, steamStarted, waiting, load) = (false, nil, nil, nil)
            await refresh()
        }
    }

    var canSignOut: Bool { !isLeaving && !isRemovingSteam && steam.runningFolder == nil }

    func signOut() {
        guard canSignOut else { return }
        (waiting, starting, steamStarted, launch, signOutFailed) = (nil, nil, nil, nil, false)
        if let perform { return perform(.signOut) }
        isLeaving = true
        updateConnection()
        let control = control
        Task {
            signOutFailed = await !control.signOut()
            isLeaving = false
            await refresh()
        }
    }

    func install(_ game: Game) {
        starting = (game.id, Date(), installs[game.id])
        whenReady { [self] in
            if let perform { return perform(.install(game.id)) }
            control.install(game.id, isRunning: steam.isRunning)
        }
    }

    func uninstall(_ game: Game) {
        guard state(of: game) != .running else { return }
        (removing, removalAsked) = (game.id, Date())
        whenReady { [self] in
            if let perform { return perform(.uninstall(game.id)) }
            control.uninstall(game.id, isRunning: steam.isRunning)
            // Вопрос Steam мог открыться за окном Basalt.
            Task {
                try? await Task.sleep(for: .seconds(2))
                activateSteam()
            }
        }
    }

    func play(_ game: Game, games: [Game], settings: Settings) {
        closedEarly = nil
        launched = game
        history.latest = nil
        launch = Launch(game: game, stage: steam.isSignedIn ? .game : .steam)
        starting = (game.id, Date(), installs[game.id])
        whenReady { [self] in
            if let perform { return perform(.play(game.id)) }
            lightensSteam = settings.lightensSteam
            let keys = options(games, settings)
            control.writeGameList(keys)
            Journal.shared.note("игра", "\(game.id) запускаю, режим «\(folders[game.id].flatMap { keys[$0] } ?? "обычный")»")
            let control = control, folder = folders[game.id], scale = settings.speed(of: game.id).size.scale, isRunning = steam.isRunning
            let screen = NSScreen.main?.frame.size ?? CGSize(width: 1710, height: 1112)
            Task {
                if let folder { await control.applyScale(scale, folder: folder, screen: (Int(screen.width), Int(screen.height))) }
                control.play(game.id, isRunning: isRunning)
            }
        }
    }

    private var isSteamOpening: Bool { !steam.isSignedIn && (steam.isRunning || steamStarted != nil) }

    /// Steam закрылся, например человек закрыл окно входа. Ждать, что он вот-вот откроется, больше незачем.
    func steamClosed() {
        if perform == nil, control.status().isRunning { return }
        (steamStarted, waiting, starting) = (nil, nil, nil)
        if launch?.isNative == false, launch?.stage == .steam { launch = nil }
        update(status: perform == nil ? control.status() : WindowsSteam.Status(), installs: installs, folders: folders, sizes: sizes)
    }

    private func markStarted() {
        signOutFailed = false
        if !steam.isRunning { steamStarted = Date() }
        updateConnection()
    }

    private func whenReady(_ action: @escaping () -> Void) {
        if isSteamOpening { waiting = action } else {
            markStarted()
            action()
        }
    }

    private func activateSteam() {
        let folder = home.root.path
        for app in NSWorkspace.shared.runningApplications
        where app.activationPolicy == .regular && app.executableURL?.path.hasPrefix(folder) == true { app.activate() }
    }

    /// Ключи для движка по папкам установленных игр.
    func options(_ games: [Game], _ settings: Settings) -> [String: String] {
        var result: [String: String] = [:]
        for game in games {
            guard let folder = folders[game.id] else { continue }
            let speed = settings.speed(of: game.id)
            var keys: [String] = []
            let isTwelve = usesDirectX12(game, settings)
            if isTwelve { keys.append("dx12") }
            if settings.acceleratesOldMath, !isTwelve, Self.canAccelerate(game), !settings.plainMathGames.contains(game.id) { keys.append("x87") }
            // Предел кадров и увеличение делает DXMT, а в режиме DirectX 12 вместо него работает D3DMetal.
            if speed.frameLimit > 0, !isTwelve { keys.append("fps=\(speed.frameLimit)") }
            // Unity растягивает картинку сама, повторное увеличение только замедлит.
            if speed.upscales, !isTwelve, speed.size != .full, !unityGames.contains(game.id) { keys.append(String(format: "fx=%.2f", 1 / speed.size.scale)) }
            if settings.showsFrameCounter { keys.append("hud") }
            result[folder] = keys.joined(separator: " ")
        }
        return result
    }

    func measureLoad() async {
        guard perform == nil, phase == .ready else { return }
        let control = control
        let now = await Task.detached(priority: .utility) { control.load() }.value
        load = now.count > 0 ? now.memory : nil
    }

    func measure() async {
        let home = home
        weight = await Task.detached(priority: .utility) { home.weigh() }.value
    }

    #if DEBUG
    func preview(_ phase: Phase) { self.phase = phase }
    func preview(_ state: DirectX12State) { directX12 = state }
    func preview(_ launch: Launch?) { self.launch = launch }
    func preview(load: Int64?, isClosing: Bool = false) { (self.load, isClosingSteam) = (load, isClosing) }
    func preview(weight: EngineHome.Weight?, keepsGames: Bool = false, isRemoving: Bool = false) { (self.weight, self.keepsGames, isRemovingSteam) = (weight, keepsGames, isRemoving) }
    func preview(unity: Set<Int>) { unityGames = unity }
    #endif

    func showFolder() { NSWorkspace.shared.activateFileViewerSelecting([home.steam]) }
}
