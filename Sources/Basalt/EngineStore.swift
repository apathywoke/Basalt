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
        case installEngine, restartSteam, showDownloads, enableDownloads(Bool), pauseInstallation, cancelInstallation, removeSteam(withGames: Bool), showSteam, quitSteam, signOut, closeSteamWindow, install(Int), uninstall(Int), play(Int), endGame
        case connectDirectX12, installDirectX12, disconnectDirectX12
    }

    /// Режим DirectX 12: работает на файлах Apple, которые скачивает сам пользователь.
    enum DirectX12State: Equatable {
        case missing, found(URL), connecting, ready(String), failed(String)
    }

    /// Что показать на странице игры для Windows.
    enum GameState: Equatable {
        case blocked, engineMissing, engineInstalling(EngineStep, DownloadProgress?), enginePaused(DownloadProgress), engineFailed(String)
        case opening, signIn, missing, downloading(Double?), ready, starting, running, ending, closedEarly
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

    /// Что пошло не так с игрой, которая только что закрылась.
    struct Trouble: Equatable {
        let game: Int
        let kind: GameProblem
        /// Коды, с которыми закрылись её программы.
        var codes: [Int] = []
        var seconds = 0
    }

    private(set) var phase: Phase { didSet { if phase.logText != oldValue.logText { Journal.shared.note("движок", phase.logText) } } }
    private(set) var connection = Connection.library
    /// Когда Steam открыт, но не подключён.
    private var offlineSince: Date?
    private var isLeaving = false
    /// Выйти не вышло: Steam не закрылся.
    private(set) var signOutFailed = false
    private(set) var launch: Launch?
    /// Перед запуском не хватает памяти: открыт вопрос, что закрыть.
    private(set) var tight: MemoryCheck?
    @ObservationIgnored var appetites = Appetites()
    private var appetiteFile: URL { home.root.appending(path: "memory.json") }
    /// Подменяется в проверках: там чужие программы не считаем и не закрываем.
    @ObservationIgnored lazy var memoryNow: () -> MemoryNow? = { [weak self] in self.flatMap { $0.perform == nil ? MemoryNow.measure(engine: $0.home.root.path) : nil } }
    /// Просим закрыться так же, как ⌘Q. Силой не закрываем никогда.
    @ObservationIgnored var closeProgram: (pid_t) -> Void = { NSRunningApplication(processIdentifier: $0)?.terminate() }
    /// Последняя игра, запущенная кнопкой в Basalt.
    private var launched: Game?
    /// Сыгранные игры и их настоящий FPS.
    let history: PlayHistory
    let advisor: Advisor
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
    /// Игра, ради которой уменьшен экран, и когда. Увеличение включаем только ей: остальные рисуют в полном размере.
    @ObservationIgnored private(set) var shrunk: (game: Int, since: Date)?
    @ObservationIgnored private var isRestoringScreen = false
    /// Steam удаляет игру, а после него уберём остатки.
    @ObservationIgnored private(set) var pendingRemoval: PendingRemoval?
    @ObservationIgnored private var isSweeping = false
    /// Игру только что убрали начисто: её настройки в Basalt тоже пора забыть.
    private(set) var cleaned: Int?
    private var removalFile: URL { home.root.appending(path: "removal.json") }
    /// Игры, которые на уменьшенном экране всё равно рисовали в полном размере. Увеличивать их незачем: это только отнимает кадры.
    private(set) var stubborn: Set<Int> = []
    /// Игры, которым в прошлый раз режим окна выбрал человек: когда он вернёт «Как решит игра», его надо один раз отменить.
    @ObservationIgnored private var windowed: Set<Int> = []
    private var stubbornFile: URL { home.root.appending(path: "stubborn.json") }
    private var windowedFile: URL { home.root.appending(path: "windowed.json") }
    /// Закрывать окно Steam, когда игра началась.
    private var lightensSteam = true
    /// Игра, которую отправили в Steam, и её состояние в тот момент.
    private var starting: (id: Int, since: Date, before: InstallState?)?
    private var running: (folder: String, since: Date)?
    private var closedEarly: Int?
    /// Сбой, о котором ещё не рассказали.
    private(set) var trouble: Trouble?
    /// Папка игры, которую закрываем по просьбе.
    private var ending: String?
    /// С какими ключами запускаются игры: нужно, чтобы разобраться, почему одна из них медленная.
    @ObservationIgnored private var modes: [String: String] = [:]
    private var hang = HangWatch()
    /// Игра на экране, а картинка не меняется.
    private(set) var isHung = false
    /// Игра, ради которой ставят Steam: после входа её установка начнётся сама. Помним и после перезапуска.
    private(set) var wanted: Int? {
        didSet {
            guard wanted != oldValue else { return }
            try? FileManager.default.createDirectory(at: home.root, withIntermediateDirectories: true)
            if let wanted { try? "\(wanted)".write(to: wantedFile, atomically: true, encoding: .utf8) } else { try? FileManager.default.removeItem(at: wantedFile) }
        }
    }
    private var wantedFile: URL { home.root.appending(path: "next.txt") }
    private var signedSince: Date?
    /// Этот Steam уже пускал внутрь: пропавшая связь не повод его перезапускать.
    private var wasSignedIn = false
    private var goneSince: Date?
    @ObservationIgnored private var lookups = 0
    @ObservationIgnored private var applied = 0
    /// Когда мы запустили Steam. Пока он открывается, второй раз запускать нельзя.
    private var steamStarted: Date?
    /// Сколько раз Basalt сам открыл Steam заново, потому что окна входа не было.
    private(set) var reopened = 0
    private var isReopening = false
    /// Сколько ждать окна. После второй попытки решает человек: у него остаётся кнопка «Открыть заново».
    var windowPatience: [TimeInterval] = [60, 90]
    /// Просьба, с которой открывали Steam. Если его придётся открыть заново, повторим её после входа.
    private var request: (() -> Void)?
    /// Просьба, которую выполним, когда Steam откроется и вход будет выполнен.
    private var waiting: (() -> Void)?
    private var installation: Task<Void, Never>?
    /// Установку не ставят на паузу, а отменяют совсем.
    private var forgetsDownloads = false

    /// Сколько кадров в секунду показывает самый быстрый из экранов: на каком откроется игра, заранее неизвестно.
    var screenRate: () -> Int = { NSScreen.screens.map(\.maximumFramesPerSecond).max() ?? 0 }

    /// Подменяется в проверках, чтобы не запускать настоящий движок.
    var perform: ((Action) -> Void)?

    private let home: EngineHome
    /// Библиотеки, которые пришли вместе с Basalt.
    private let support: URL
    private var control: WindowsSteam
    private let library: Steam

    init(home: EngineHome = EngineHome(), support: URL? = nil) {
        (self.home, self.support) = (home, support ?? Bundle.main.resourceURL ?? URL(filePath: "/"))
        var control = WindowsSteam(home: home)
        control.onFailure = { _ in
            Task { @MainActor in Problems.shared.show(tr("Steam не запускается"), tr("Перезапусти Mac и попробуй ещё раз. Если не поможет, собери отчёт в настройках.")) }
        }
        self.control = control
        library = Steam(root: home.steam, drive: home.drive)
        phase = home.isReady ? .ready : .missing
        keepsGames = home.keepsGames
        history = PlayHistory(file: home.root.appending(path: "played.json"))
        advisor = Advisor(file: home.root.appending(path: "advice.json"))
        func saved(_ name: String) -> Set<Int> { (try? Data(contentsOf: home.root.appending(path: name))).flatMap { try? JSONDecoder().decode(Set<Int>.self, from: $0) } ?? [] }
        (stubborn, windowed) = (saved("stubborn.json"), saved("windowed.json"))
        appetites = (try? Data(contentsOf: home.root.appending(path: "memory.json"))).flatMap { try? JSONDecoder().decode(Appetites.self, from: $0) } ?? Appetites()
        pendingRemoval = (try? Data(contentsOf: home.root.appending(path: "removal.json"))).flatMap { try? JSONDecoder().decode(PendingRemoval.self, from: $0) }
        // Basalt закрыли посреди загрузки: предложим продолжить.
        if phase == .missing, let left = installer.unfinished, left.received < left.total { phase = .paused(left) }
        wanted = (try? String(contentsOf: wantedFile, encoding: .utf8)).flatMap { Int($0) }
        self.control.onClose = { [weak self] in Task { @MainActor in self?.steamClosed() } }
    }

    private var installer: EngineInstaller {
        EngineInstaller(home: home, support: support)
    }

    private var twelve: DirectX12 { DirectX12(home: home, support: support) }

    // MARK: - Состояние

    func start() async {
        if phase == .ready {
            do { try installer.refreshSupportFiles() } catch {
                Journal.shared.fail("движок", "файлы Basalt не обновились", error)
                Problems.shared.show(tr("Не удалось обновить файлы для игр Windows"), tr("Игры могут работать хуже. Закрой Basalt и открой ещё раз."))
            }
            await rebuildDirectX12()
        }
        await look()
    }

    /// Что стоит на диске. Нужно раньше остального: от этого зависит, какую игру предложить первой.
    func look() async { if phase == .ready { await refresh() } else { readKept() } }

    /// Steam удалён, а игры остались: показываем их, хотя запустить пока нечем.
    private func readKept() {
        guard phase != .ready, keepsGames, perform == nil else { return }
        installs = library.installs().filter { $0.value == .installed }
        sizes = library.installSizes()
    }

    /// Игра цела, но без Steam не откроется.
    func isKept(_ id: Int) -> Bool { phase != .ready && installs[id] == .installed }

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
        lookups += 1
        let lookup = lookups
        checkDirectX12()
        let (status, manifests, names, weights, unity) = await Task.detached(priority: .utility) {
            let names = library.installFolders()
            let unity = names == known ? nil : Set(names.filter { UnityGame.isUnity(home.gameFolder($0.value)) }.keys)
            return (control.status(), library.installs(), names, library.installSizes(), unity)
        }.value
        // Проверки идут внахлёст: опоздавшая не должна вернуть вчерашний день.
        guard lookup > applied else { return }
        applied = lookup
        if let unity { unityGames = unity }
        if let settings { (lightensSteam, self.control.hidesOverlay) = (settings.lightensSteam, !settings.showsOverlay) }
        update(status: status, installs: manifests, folders: names, sizes: weights)
        sweepLeftovers()
        if let folder = status.runningFolder {
            let shown = await Task.detached(priority: .utility) { control.framesShown(in: folder) }.value
            watch(frames: shown?.frames, isInFront: shown != nil && NSWorkspace.shared.frontmostApplication?.processIdentifier == shown?.pid)
        } else {
            let sessions = await Task.detached(priority: .utility) { control.takeSessions() }.value
            for session in sessions { record(session, settings: settings, game: games.first { folders[$0.id]?.lowercased() == session.folder }) }
            restoreScreen(status)
        }
        // Список держим свежим: игру могут запустить и из окна Steam.
        if let settings, !games.isEmpty { control.writeGameList(options(games, settings)) }
    }

    /// Игры нет и никто не открывается: возвращаем играм настоящий экран. Срабатывает и после вылета, и если Basalt закрывали.
    private func restoreScreen(_ status: WindowsSteam.Status) {
        guard !isRestoringScreen, starting == nil, status.isRunning, shrunk.map({ Date().timeIntervalSince($0.since) > 20 }) ?? true, control.hasSmallScreen else { return }
        (isRestoringScreen, shrunk) = (true, nil)
        let control = control
        Task {
            await control.setScreen(nil)
            isRestoringScreen = false
        }
    }

    /// Картинка вышла больше экрана: игра не послушалась, а мы увеличили и так полный размер.
    func noteStubborn(_ id: Int, _ trace: FrameTrace, mode: String) {
        guard mode.contains("fx="), let width = trace.picture?.split(separator: "×").first.flatMap({ Double($0) }), width > screenSize().width * 1.05, stubborn.insert(id).inserted else { return }
        Journal.shared.warn("движок", "\(id): рисует в полном размере, увеличение больше не включаем")
        try? JSONEncoder().encode(stubborn).write(to: stubbornFile, options: .atomic)
    }

    /// Ключи для режима окна, который выбрал человек.
    func windowArguments(_ game: Game, _ settings: Settings) -> [String] {
        let text = settings.launchArguments[game.id] ?? "", mode = settings.windowModes[game.id] ?? .auto
        guard let kind = kind(of: game.id), kind.windowModes.contains(mode), !LaunchArguments.setsWindow(text) else { return [] }
        let screen = smallerMode(game, settings) ?? (Int(screenSize().width), Int(screenSize().height))
        return kind.arguments(for: mode, screen: screen, window: GameOptions.smallerSize, isReset: windowed.contains(game.id) || needsSize(game, settings))
    }

    /// Старая Unity помнит прошлое разрешение, а где оно записано, неизвестно: говорим размер уменьшенного экрана прямо при запуске.
    private func needsSize(_ game: Game, _ settings: Settings) -> Bool { kind(of: game.id) == .oldUnity && smallerMode(game, settings) != nil }

    private func rememberWindow(_ game: Game, _ settings: Settings) {
        let isChosen = (settings.windowModes[game.id] ?? .auto) != .auto || needsSize(game, settings)
        guard isChosen != windowed.contains(game.id) else { return }
        if isChosen { windowed.insert(game.id) } else { windowed.remove(game.id) }
        try? JSONEncoder().encode(windowed).write(to: windowedFile, options: .atomic)
    }

    func record(_ finished: PlayedSession, settings: Settings? = nil, game: Game? = nil) {
        var session = finished
        session.trace.limit = modes[session.folder]?.split(separator: " ").first { $0.hasPrefix("fps=") }.flatMap { Int($0.dropFirst(4)) }
        Journal.shared.note("игра", "\(number(session.folder)): \(session.seconds) с, FPS \(session.fps.map(String.init) ?? "не измерен"), медленных \(Int(session.slowShare * 100))%")
        if let note = session.trace.freezeNote { Journal.shared.note("игра", "\(number(session.folder)): \(note)") }
        if let note = session.trace.note { Journal.shared.note("игра", "\(number(session.folder)): \(note)") }
        guard let id = folders.first(where: { $0.value.lowercased() == session.folder })?.key else { return }
        Diagnostics.shared.played(id, session, mode: modes[session.folder])
        learnAppetite(id, session.trace)
        noteStubborn(id, session.trace, mode: modes[session.folder] ?? "")
        var note: Advisor.Note?
        if let settings, let game, game.id == id {
            let canLimit = !usesDirectX12(game, settings)
            note = advisor.note(after: session.trace, of: id, settings: settings, canShrink: canShrink(game, settings) && settings.windowModes[id] != .window && !LaunchArguments.setsWindow(settings.launchArguments[id] ?? ""), canLimit: canLimit)
            if let note { Journal.shared.note("совет", "\(id): \(note.journalText)") }
        }
        history.add(id, seconds: session.seconds, fps: session.fps, slowShare: session.slowShare, note: note, ended: session.ended)
    }

    func watch(frames: Int?, isInFront: Bool, now: Date = Date()) {
        hang.add(frames: frames, isInFront: isInFront, at: now)
        guard hang.isHung != isHung else { return }
        isHung = hang.isHung
        if isHung { Journal.shared.warn("игра", "\(running.map { number($0.folder) } ?? "?") на экране, но картинка не меняется") } else { Journal.shared.note("игра", "картинка снова меняется") }
    }

    /// Подождать ещё: спросим снова, если за это время ничего не изменится.
    func keepWaiting() { (hang, isHung) = (HangWatch(), false) }

    /// Отдельно от чтения с диска, чтобы проверить переходы без Windows.
    func update(status: WindowsSteam.Status, installs: [Int: InstallState], folders: [Int: String], sizes: [Int: Int64] = [:], now: Date = Date()) {
        Notices.shared.follow(self.installs, installs)
        if self.installs != installs { self.installs = installs }
        self.folders = folders
        if self.sizes != sizes { self.sizes = sizes }
        if let id = removing, installs[id] == nil || now.timeIntervalSince(removalAsked) > 60 { removing = nil }
        if let folder = status.runningFolder {
            if running?.folder != folder {
                running = (folder, now)
                (trouble, closedEarly, hang, isHung) = (nil, nil, HangWatch(), false)
                Journal.shared.note("игра", "\(number(folder)) открылась")
                if let id = folders.first(where: { $0.value.lowercased() == folder })?.key { Diagnostics.shared.began(id) }
                if lightensSteam { if let perform { perform(.closeSteamWindow) } else { control.closeWindow() } }
            }
            if let starting, name(starting.id) == folder { self.starting = nil }
        } else if let ended = running {
            let seconds = Int(now.timeIntervalSince(ended.since))
            Journal.shared.note("игра", "\(number(ended.folder)) закрылась через \(seconds) с", seconds < 20 ? .warning : .info)
            let id = folders.first { $0.value.lowercased() == ended.folder }?.key
            // Долгая загрузка тоже похожа на зависание, поэтому пишем, только если игра так и не ожила.
            if isHung, ending == nil, let id { Diagnostics.shared.ended(id, "hung", seconds: seconds, now: now) }
            // Закрывали сами: быстрый конец тут не ошибка.
            if ending == nil {
                // Игра, закрывшаяся за несколько секунд, скорее всего не запустилась.
                if seconds < 20 { closedEarly = id }
                if let id { checkExit(of: id, since: ended.since, seconds: seconds) }
            }
            (running, hang, isHung) = (nil, HangWatch(), false)
            cleanUp(after: DateInterval(start: ended.since - 60, end: max(now, ended.since)))
            if let launched, launched.id == closedEarly { launch = Launch(game: launched, stage: .closedEarly) }
        }
        // Пока Steam открывается, ждём дольше: он может обновляться или просить войти.
        if status.isSignedIn, !steam.isSignedIn { starting?.since = now }
        if let waiting = starting, now.timeIntervalSince(waiting.since) > (status.isSignedIn ? 90 : 240) || installs[waiting.id] != waiting.before { starting = nil }
        if steam != status { steam = status }
        followLaunch()
        goneSince = status.isRunning ? nil : goneSince ?? now
        if !status.isRunning { wasSignedIn = false }
        // Закрываем его, чтобы открыть заново: просьбы достанутся новому.
        if isReopening { return updateConnection(now) }
        if status.isSignedIn {
            (steamStarted, request, reopened, wasSignedIn) = (nil, nil, 0, true)
            let action = waiting
            waiting = nil
            action?()
        } else if let since = steamStarted, now.timeIntervalSince(since) > 60, let goneSince, now.timeIntervalSince(goneSince) >= 20 {
            // Обновляясь, Steam на несколько секунд закрывается сам, это не в счёт.
            (steamStarted, waiting) = (nil, nil)
        }
        updateConnection(now)
        followWanted(now)
        followWindow(now)
    }

    /// Steam работает, а войти негде: открываем его заново. Во второй раз всё уже прогрето, и окно появляется быстро.
    private func followWindow(_ now: Date) {
        guard steam.isRunning, !steam.isSignedIn, !wasSignedIn, !isReopening, !isClosingSteam,
              windowPatience.indices.contains(reopened), steam.window.isStuck(at: now, patience: windowPatience[reopened]) else { return }
        guard steam.runningFolder == nil, !isLeaving, !isRemovingSteam else { return }
        reopened += 1
        Journal.shared.warn("Steam", "окна входа нет, открываем заново, попытка \(reopened), \(steam.window)")
        restartSteam()
        if starting != nil { starting?.since = now }
    }

    /// Steam записывает код выхода не сразу.
    private func checkExit(of id: Int, since: Date, seconds: Int) {
        guard perform == nil else { return }
        let control = control
        Task {
            try? await Task.sleep(for: .seconds(2))
            let codes = await Task.detached(priority: .utility) { control.exitCodes(of: id, since: since) }.value
            gameEnded(id, codes: codes, seconds: seconds)
        }
    }

    func gameEnded(_ id: Int, codes: [Int], seconds: Int) {
        guard !codes.isEmpty else { return }
        let hasCrashed = codes.contains(where: WindowsSteam.isCrash)
        Journal.shared.note("игра", "\(id): коды выхода \(codes.map(String.init).joined(separator: ", "))", hasCrashed ? .warning : .info)
        guard hasCrashed, running == nil else { return }
        trouble = Trouble(game: id, kind: seconds < 20 ? .noStart : .crashed, codes: codes, seconds: seconds)
        Diagnostics.shared.ended(id, seconds < 20 ? "noStart" : "crashed", seconds: seconds, codes: codes)
    }

    func forgetTrouble() { trouble = nil }

    /// Человек уже подтвердил: просим игру закрыться, а если она молчит 15 секунд, останавливаем.
    func endGame() {
        guard let folder = steam.runningFolder, ending == nil else { return }
        ending = folder
        if let perform { return perform(.endGame) }
        let control = control, since = (running?.since ?? Date()) - 60, id = folders.first { $0.value.lowercased() == folder }?.key
        Task {
            Journal.shared.note("игра", "\(number(folder)): закрываем по просьбе")
            let result = await control.endGame(folder, since: since)
            Journal.shared.note("игра", result == .closed ? "закрылась сама" : result == .forced ? "не ответила за 15 с, остановлена" : "не остановилась", result == .closed ? .info : .warning) // журнал
            let seconds = Int(Date().timeIntervalSince(since)) - 60
            await refresh()
            ending = nil
            switch result {
            case .closed: break
            case .forced: if let id { trouble = Trouble(game: id, kind: .froze, seconds: seconds); Diagnostics.shared.ended(id, "froze", seconds: seconds) }
            case .stuck: Problems.shared.show(tr("Игра не закрылась"), tr("Перезапусти Mac: так она закроется точно. Сохранения останутся."))
            }
        }
    }

    // MARK: - Установка вместе со Steam

    /// Ставит Steam, а после входа и саму игру.
    func installWithSteam(_ game: Game) {
        if !isKept(game.id) { wanted = game.id }
        installEngine()
    }

    /// Вход со страницы игры: если её ещё нет, после него начнётся установка.
    func signIn(for game: Game, _ settings: Settings) {
        // Steam уже открывают ради этой игры: вторая просьба открыла бы второй вопрос об установке.
        if installs[game.id] == nil, starting?.id != game.id { wanted = game.id }
        showSteam(settings)
    }

    func forgetWanted() { wanted = nil }

    /// Сразу после входа Steam ещё открывает свои окна и просьбу может пропустить, поэтому даём ему несколько секунд.
    private func followWanted(_ now: Date) {
        signedSince = steam.isSignedIn ? signedSince ?? now : nil
        guard phase == .ready, let id = wanted else { return }
        // Сейчас запускают или идёт другая игра: установка подождёт.
        if installs[id] != nil { wanted = nil } else if starting == nil, steam.runningFolder == nil, let signedSince, now.timeIntervalSince(signedSince) >= 5 {
            Journal.shared.note("игра", "\(id): Steam готов, продолжаем установку")
            install(id)
        }
    }

    /// Ждём Steam. В это время смотреть за ним нужно, даже если впереди его окно, а не Basalt.
    var isExpecting: Bool { phase == .ready && (starting != nil || waiting != nil || steamStarted != nil || wanted != nil && steam.isRunning) }

    private func updateConnection(_ now: Date = Date()) {
        if steam.isRunning, !steam.isSignedIn { offlineSince = offlineSince ?? now } else { offlineSince = nil }
        let new: Connection = if phase != .ready { .library }
            else if isLeaving { .leaving }
            else if steam.isSignedIn { .signedIn }
            else if steam.isRunning {
                if steam.hasSavedLogin { now.timeIntervalSince(offlineSince ?? now) < 60 ? .connecting : .offline }
                else { isWindowComing(now) ? .connecting : .signedOut }
            }
            else if steamStarted != nil { .connecting }
            else { steam.hasSavedLogin ? .saved : .signedOut }
        if connection != new {
            Journal.shared.note("Steam", "связь: \(new)", new == .offline ? .warning : .info)
            connection = new
        }
    }

    /// Окна входа ещё нет, но оно вот-вот будет: просить «войди» рано.
    private func isWindowComing(_ now: Date) -> Bool {
        if isReopening { return true }
        return switch steam.window {
        case .shown: false
        case .loading: windowPatience.indices.contains(reopened)
        // Обновление Steam занимает несколько минут. Дольше держать человека без кнопок не будем.
        case .preparing: now.timeIntervalSince(offlineSince ?? now) < 300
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
        if now.stage == .timedOut { Diagnostics.shared.ended(now.game.id, "noStart") }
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
        if let folder = steam.runningFolder, folder == name(game.id) { return ending == folder ? .ending : .running }
        if steam.isRunning, !steam.isSignedIn { return connection == .connecting ? .opening : .signIn }
        if wanted == game.id, !steam.isRunning, steamStarted != nil { return .opening }
        if starting?.id == game.id || wanted == game.id && steam.isSignedIn { return .starting }
        switch installs[game.id] {
        case .installed: return closedEarly == game.id ? .closedEarly : .ready
        case .downloading: if case .downloading(let part) = installs[game.id]!.counted(game.id) { return .downloading(part) } else { return .downloading(nil) }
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
        wanted = nil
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
        (waiting, request, starting, steamStarted, launch, launched, signOutFailed, wanted, trouble) = (nil, nil, nil, nil, nil, nil, false, nil, nil)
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
            await look()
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
        case .engineVersion: return tr("Файлы Steam от Basalt изменены. Удали его в «Магазинах» и установи ещё раз.")
        case nil: break
        }
        return switch error as? EngineProblem {
        case .noRosetta: tr("Rosetta от Apple не установилась. Проверь интернет и попробуй ещё раз.")
        case .noSpace: tr("Не хватает места на диске. Нужно 8 ГБ свободных: освободи место и нажми «Повторить».")
        case .download(let name): tr("Не удалось скачать \(name). Проверь интернет и нажми «Повторить»: загрузка продолжится с того же места.")
        case .damaged(let name): tr("Файл \(name) скачался с ошибкой. Попробуй ещё раз.")
        case .unexpectedFile(let name): tr("Незнакомая версия файла \(name). Обнови Basalt и попробуй ещё раз.")
        case .step(let name): tr("Не получилось: \(tr(ready: name)). Нажми «Повторить», а если не поможет, собери отчёт в настройках.")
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
        control.hidesOverlay = !settings.showsOverlay
        // Окно могли закрыть только что, а список программ обновляется раз в несколько секунд.
        if perform == nil { steam = control.status() }
        // Steam уже открывается или ждёт входа: показываем его окно, а не запускаем ещё один.
        if isSteamOpening { return perform == nil ? activateSteam() : () }
        markStarted()
        if let perform { return perform(.showSteam) }
        control.showWindow(isRunning: steam.isRunning)
    }

    /// Пауза и продолжение всех загрузок этого Steam. Закрытый Steam откроется в фоне и продолжит сам.
    func enableDownloads(_ isOn: Bool) {
        if perform == nil { steam = control.status() }
        if !steam.isRunning {
            guard isOn, !isSteamOpening else { return }
            // Сам не войдёт: без окна входа не обойтись.
            guard steam.hasSavedLogin else { return showDownloads() }
            markStarted()
        }
        Loads.shared.ask(isOn)
        if let perform { return perform(.enableDownloads(isOn)) }
        Journal.shared.note("загрузка", isOn ? "продолжаем по просьбе" : "пауза по просьбе") // журнал
        control.enableDownloads(isOn, isRunning: steam.isRunning)
    }

    /// Окно загрузок Steam. Закрытый Steam откроется и продолжит то, что не докачал.
    func showDownloads() {
        if perform == nil { steam = control.status() }
        if isSteamOpening { return perform == nil ? activateSteam() : () }
        let isRunning = steam.isRunning
        markStarted()
        if let perform { return perform(.showDownloads) }
        control.showDownloads(isRunning: isRunning)
        guard isRunning else { return }
        Task {
            try? await Task.sleep(for: .seconds(1))
            activateSteam()
        }
    }

    /// Окно Steam не видно или оно чёрное: закрываем его и открываем с нашими настройками.
    func restartSteam() {
        guard steam.runningFolder == nil, !isLeaving, !isRemovingSteam, !isReopening, !isClosingSteam else { return }
        // То, ради чего Steam открывали, сделаем после входа.
        waiting = waiting ?? request
        if let perform { return perform(.restartSteam) }
        // Кнопка входа на это время уступает место «Открываю Steam».
        isReopening = true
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
            // Весть о закрытии прежнего Steam приходит чуть позже и не должна достаться новому.
            try? await Task.sleep(for: .seconds(1))
            (isReopening, steamStarted) = (false, Date())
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
        guard steam.runningFolder == nil, !isClosingSteam, !isReopening else { return }
        if let perform { return perform(.quitSteam) }
        isClosingSteam = true
        let control = control
        Task {
            Journal.shared.note("Steam", "закрываем вместе со службами Windows")
            await control.quitCompletely()
            (isClosingSteam, steamStarted, waiting, load, request, reopened) = (false, nil, nil, nil, nil, 0)
            await refresh()
        }
    }

    var canSignOut: Bool { !isLeaving && !isReopening && !isRemovingSteam && steam.runningFolder == nil }

    func signOut() {
        guard canSignOut else { return }
        (waiting, request, starting, steamStarted, launch, signOutFailed) = (nil, nil, nil, nil, nil, false)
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
        Notices.shared.expect(game.id)
        if steam.isSignedIn { return install(game.id) }
        // Сначала вход, а игру попросим после него. Так просьба дойдёт один раз, даже если Basalt тем временем закроют.
        wanted = game.id
        if isSteamOpening { return }
        markStarted()
        if let perform { return perform(.showSteam) }
        control.showWindow(isRunning: false)
    }

    private func install(_ id: Int) {
        if wanted == id { wanted = nil }
        Notices.shared.expect(id)
        starting = (id, Date(), installs[id])
        whenReady { [self] in
            if let perform { return perform(.install(id)) }
            control.install(id, isRunning: steam.isRunning)
        }
    }

    /// Что Basalt уберёт за игрой. Смотрим до удаления: потом её папок уже не узнать.
    func findLeftovers(_ game: Game) async -> GameLeftovers? {
        guard let folder = folders[game.id] else { return nil }
        let home = home, id = game.id, name = game.name
        return await Task.detached(priority: .userInitiated) { GameLeftovers(id: id, name: name, folder: folder, home: home) }.value
    }

    private func keep(_ removal: PendingRemoval?) {
        pendingRemoval = removal
        if let removal, let data = try? JSONEncoder().encode(removal) { try? data.write(to: removalFile, options: .atomic) } else { try? FileManager.default.removeItem(at: removalFile) }
    }

    /// Steam удалил игру: убираем остатки. Сохранения трогаем, только если об этом просили при этом самом удалении.
    private func sweepLeftovers(_ now: Date = Date()) {
        guard var removal = pendingRemoval, !isSweeping else { return }
        let left = removal.leftovers, home = home
        if removal.isExpired(now) { return keep(nil) }
        guard steam.runningFolder != left.folder.lowercased(), left.isGone(home) else { return }
        isSweeping = true
        let others = Set(folders.filter { $0.key != left.id }.values), isClean = removal.isClean, before = removal.lastSize
        Task {
            defer { isSweeping = false }
            let size = await Task.detached(priority: .utility) { left.remainingSize(home) }.value
            guard before == size else {
                removal.lastSize = size
                return keep(removal)
            }
            keep(nil)
            do {
                let trashed = try await left.sweep(home, isClean: isClean, others: others)
                Journal.shared.note("удаление", "\(left.id): остатки убраны, начисто: \(isClean), в Корзине: \(trashed != nil)")
                if isClean {
                    stubborn.remove(left.id)
                    windowed.remove(left.id)
                    try? JSONEncoder().encode(stubborn).write(to: stubbornFile, options: .atomic)
                    try? JSONEncoder().encode(windowed).write(to: windowedFile, options: .atomic)
                    advisor.forget(left.id)
                    appetites.forget(left.id)
                    saveAppetites()
                    cleaned = left.id
                }
            } catch {
                Journal.shared.fail("удаление", "остатки не убрались", error)
                if isClean { Problems.shared.show(tr("Сохранения остались на месте"), tr("Игра удалена, но её сохранения и настройки убрать не получилось.")) }
            }
        }
    }

    func uninstall(_ game: Game, leftovers: GameLeftovers? = nil, isClean: Bool = false) {
        guard phase == .ready, steam.runningFolder == nil || steam.runningFolder != name(game.id) else { return }
        (removing, removalAsked) = (game.id, Date())
        whenReady { [self] in
            if let perform { return perform(.uninstall(game.id)) }
            keep(leftovers.map { PendingRemoval(leftovers: $0, isClean: isClean, asked: Date()) })
            control.uninstall(game.id, isRunning: steam.isRunning)
            // Вопрос Steam мог открыться за окном Basalt.
            Task {
                try? await Task.sleep(for: .seconds(2))
                activateSteam()
            }
        }
    }

    /// Игра может не поместиться в память, а закрыть есть что. Судим по прошлым разам, поэтому первый запуск ни о чём не спрашивает.
    private func findTightMemory(_ game: Game, _ settings: Settings) -> MemoryCheck? {
        guard settings.checksMemory, let need = (appetites.games[game.id] ?? Diagnostics.shared.memory(of: game.id)).map({ Int64($0) << 20 }), let now = memoryNow() else { return nil }
        return Appetites.isTight(need: need, free: now.free, closable: now.programs.reduce(0) { $0 + $1.memory }) ? MemoryCheck(game: game, need: need, now: now) : nil
    }

    func refreshMemoryCheck() {
        guard tight != nil, let now = memoryNow() else { return }
        tight?.now = now
    }

    func cancelMemoryCheck() { tight = nil }

    private func learnAppetite(_ id: Int, _ trace: FrameTrace) {
        let before = appetites
        appetites.learn(id, trace)
        if appetites != before { saveAppetites() }
    }

    private func saveAppetites() { try? JSONEncoder().encode(appetites).write(to: appetiteFile, options: .atomic) }

    func play(_ game: Game, games: [Game], settings: Settings, isMemoryChecked: Bool = false) {
        if !isMemoryChecked, let found = findTightMemory(game, settings) {
            // Имён программ в журнале нет: он попадает в отчёты.
            Journal.shared.note("память", "\(game.id): брала \(found.need >> 20) МБ, свободно \(found.now.free >> 20) МБ, показываю, что закрыть")
            tight = found
            return
        }
        if let asked = tight {
            Journal.shared.note("память", "\(game.id): играем, свободно \((memoryNow()?.free ?? asked.now.free) >> 20) МБ")
            tight = nil
        }
        (closedEarly, trouble) = (nil, nil)
        launched = game
        history.latest = nil
        launch = Launch(game: game, stage: steam.isSignedIn ? .game : .steam)
        starting = (game.id, Date(), installs[game.id])
        whenReady { [self] in
            if let perform { return perform(.play(game.id)) }
            lightensSteam = settings.lightensSteam
            control.hidesOverlay = !settings.showsOverlay
            let arguments = windowArguments(game, settings) + LaunchArguments.split(settings.launchArguments[game.id] ?? "")
            rememberWindow(game, settings)
            let mode = smallerMode(game, settings)
            shrunk = mode.map { _ in (game.id, Date()) }
            let keys = options(games, settings)
            control.writeGameList(keys)
            Journal.shared.note("игра", "\(game.id) запускаю, режим «\(folders[game.id].flatMap { keys[$0] } ?? "обычный")»")
            let control = control, folder = folders[game.id], scale = settings.speed(of: game.id).size.scale, isRunning = steam.isRunning
            let screen = NSScreen.main?.frame.size ?? CGSize(width: 1710, height: 1112)
            Task {
                if await !control.setScreen(mode), mode != nil {
                    // Без уменьшенного экрана увеличение только отнимет кадры.
                    shrunk = nil
                    control.writeGameList(options(games, settings))
                }
                let shown = shrunk?.game == game.id ? mode : nil
                if let folder { await control.applyScale(shown == nil ? scale : 1, folder: folder, screen: shown ?? (Int(screen.width), Int(screen.height)), always: shown != nil) }
                control.play(game.id, arguments: arguments, isRunning: isRunning)
            }
        }
    }

    private var isSteamOpening: Bool { !steam.isSignedIn && (steam.isRunning || steamStarted != nil) }

    /// Steam закрылся, например человек закрыл окно входа. Ждать, что он вот-вот откроется, больше незачем.
    func steamClosed() {
        // Закрыли сами, чтобы открыть заново: ждать есть чего.
        if isReopening { return }
        if perform == nil, control.status().isRunning { return }
        (steamStarted, waiting, starting, request, reopened) = (nil, nil, nil, nil, 0)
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
            if !steam.isRunning { request = action }
            markStarted()
            action()
        }
    }

    private func activateSteam() {
        let folder = home.root.path
        for app in NSWorkspace.shared.runningApplications
        where app.activationPolicy == .regular && app.executableURL?.path.hasPrefix(folder) == true { app.activate() }
    }

    /// Разрешения, которые умеет показать экран.
    var screenModes: () -> [CGSize] = {
        let all = CGDisplayCopyAllDisplayModes(CGMainDisplayID(), [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary) as? [CGDisplayMode] ?? []
        return all.map { CGSize(width: $0.width, height: $0.height) }
    }
    var screenSize: () -> CGSize = { NSScreen.main?.frame.size ?? CGSize(width: 1710, height: 1112) }

    /// Помогут ли игре «Баланс» и «Быстро»: увеличивать умеет только DXMT, то есть DirectX 10 и 11.
    func canShrink(_ game: Game, _ settings: Settings) -> Bool {
        !usesDirectX12(game, settings) && !stubborn.contains(game.id) && (unityGames.contains(game.id) || (requiredDirectX(game.id) ?? 0) >= 10)
    }

    /// В каком разрешении рисовать игру, чтобы MetalFX увеличил её до экрана. `nil`: игре это не подходит или человек сам задал размер.
    func smallerMode(_ game: Game, _ settings: Settings) -> (width: Int, height: Int)? {
        let size = settings.speed(of: game.id).size, screen = screenSize()
        guard size != .full, canShrink(game, settings), settings.windowModes[game.id] != .window, !LaunchArguments.setsWindow(settings.launchArguments[game.id] ?? "") else { return nil }
        // Форма та же, что у экрана: иначе картинка вытянется или останутся полосы.
        let fitting = screenModes().filter { $0.width < screen.width && abs($0.width / $0.height - screen.width / screen.height) < 0.012 }
        let best = fitting.min { abs($0.width / screen.width - size.scale) < abs($1.width / screen.width - size.scale) }
        guard let best, abs(best.width / screen.width - size.scale) < 0.12 else { return nil }
        return (Int(best.width), Int(best.height))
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
            if settings.acceleratesOldMath, !isTwelve, Self.canAccelerate(game), !settings.plainMathGames.contains(game.id) { keys += ["x87", "quick"] }
            if !isTwelve, settings.calmGames.contains(game.id) { keys.append("calm") }
            // Предел кадров и увеличение делает DXMT, а в режиме DirectX 12 вместо него работает D3DMetal.
            let limit = speed.frameLimit > 0 ? speed.frameLimit : settings.matchesScreen ? screenRate() : 0
            if limit > 0, !isTwelve { keys.append("fps=\(limit)") }
            if shrunk?.game == game.id, let mode = smallerMode(game, settings) {
                // Движок отбрасывает дробную часть. Чуть больше нужного, чтобы вышло ровно по экрану, а не на пиксель меньше.
                let screen = screenSize()
                keys.append(String(format: "fx=%.4f", max(screen.width / Double(mode.width), screen.height / Double(mode.height)) + 0.0001))
                keys.append("max=\(mode.width)x\(mode.height)")
            }
            if settings.showsFrameCounter { keys.append("hud") }
            if settings.keepsJournal || Diagnostics.level(settings) == .extended { keys.append("trace") }
            result[folder] = keys.joined(separator: " ")
        }
        modes = Dictionary(result.map { ($0.key.lowercased(), $0.value) }) { $1 }
        return result
    }

    func kind(of id: Int) -> GameKind? { folders[id].flatMap { GameKind(folder: home.gameFolder($0)) } }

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
    func preview(kept: [Int: InstallState], sizes: [Int: Int64] = [:]) { (installs, self.sizes) = (kept, sizes) }
    func preview(trouble: Trouble?, isHung: Bool = false) { (self.trouble, self.isHung) = (trouble, isHung) }
    func preview(wanted: Int?) { self.wanted = wanted }
    func endingDone() { ending = nil }
    func preview(unity: Set<Int>) { unityGames = unity }
    func preview(stubborn: Set<Int>) { self.stubborn = stubborn }
    func preview(shrunk game: Int?) { shrunk = game.map { ($0, Date()) } }
    #endif

    func showFolder() { NSWorkspace.shared.activateFileViewerSelecting([home.steam]) }
}
