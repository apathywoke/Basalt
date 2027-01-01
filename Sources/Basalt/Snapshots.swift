#if DEBUG
import AppKit
import SteamLibrary
import SwiftUI
import WindowsEngine

private extension Settings {
    var holoStyle: HoloStyle { HoloStyle(settings: self) }
}

private final class ClickWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var canBecomeKey: Bool { true }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

private final class ClickHost<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Рисует экраны в PNG в невидимом окне: `Basalt --snapshots <папка>`. Только в отладочной сборке.
@MainActor enum Snapshots {
    static var requestedFolder: URL? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--snapshots"), index + 1 < arguments.count else { return nil }
        return URL(filePath: arguments[index + 1])
    }

    /// Движок в несуществующей папке: проверки не видят настоящий и ничего не запускают.
    private static let engine = EngineStore(home: EngineHome(root: .temporaryDirectory.appending(path: "basalt-no-engine-\(ProcessInfo.processInfo.processIdentifier)")))

    /// Готовые требования вместо запросов в магазин.
    private static let speed: SpeedStore = {
        let file = URL.temporaryDirectory.appending(path: "basalt-check-requirements.json")
        let samples: [Int: Requirements] = [
            570: Requirements(minimum: "GeForce 8600", directX: 11), 304430: Requirements(recommended: "GTX 660, Radeon R9-270", directX: 9), 489360: Requirements(recommended: "GTX 660 Ti", directX: 10),
            48000: Requirements(minimum: "Integrated graphics", directX: 9), 730: Requirements(minimum: "1 GB", directX: 11), 230410: Requirements(directX: 11), 105600: Requirements(minimum: "128 MB"),
            1196590: Requirements(recommended: "GTX 1070", directX: 12), 292030: Requirements(recommended: "RTX 2060 Super"), 379720: Requirements(recommended: "GTX 970"), 1293830: Requirements(recommended: "GTX 970", directX: 12),
        ]
        try? JSONEncoder().encode(samples).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        return SpeedStore(file: file)
    }()

    private static func signedIn(playing folder: String? = nil) -> WindowsSteam.Status {
        var status = WindowsSteam.Status()
        (status.isRunning, status.isSignedIn, status.runningFolder, status.window) = (true, true, folder, .shown)
        return status
    }

    /// Проходит все состояния Windows-игры без самого Windows.
    private static func checkEngine(_ store: LibraryStore, _ game: Game, _ check: (String, Bool) -> Void) {
        let now = Date(), folders = [game.id: "INSIDE"], installed: [Int: InstallState] = [game.id: .installed]
        engine.preview(.ready)
        var closed = signedIn()
        closed.isRunning = false
        engine.update(status: closed, installs: [:], folders: [:], now: now)
        check("игра не установлена", engine.state(of: game) == .missing)
        engine.update(status: signedIn(), installs: [game.id: .downloading(0.4)], folders: folders, now: now)
        check("игра скачивается", engine.state(of: game) == .downloading(0.4))
        var stranger = signedIn()
        stranger.isSignedIn = false
        engine.update(status: stranger, installs: installed, folders: folders, now: now)
        check("нужен вход", engine.state(of: game) == .signIn)
        engine.update(status: signedIn(), installs: installed, folders: folders, now: now)
        check("готова", engine.state(of: game) == .ready)
        var asked: [EngineStore.Action] = []
        engine.perform = { asked.append($0) }
        engine.update(status: signedIn(playing: "inside"), installs: installed, folders: folders, now: now)
        engine.update(status: signedIn(playing: "inside"), installs: installed, folders: folders, now: now + 1)
        check("окно Steam закрывается один раз", asked == [.closeSteamWindow])
        check("запущена", engine.state(of: game) == .running)
        engine.update(status: signedIn(), installs: installed, folders: folders, now: now + 5)
        check("закрылась сразу", engine.state(of: game) == .closedEarly)
        engine.perform = { _ in }
        engine.play(game, games: store.games, settings: Settings())
        check("после «Играть» ждём запуска", engine.state(of: game) == .starting)
        engine.update(status: signedIn(playing: "inside"), installs: installed, folders: folders, now: now + 10)
        engine.update(status: signedIn(), installs: installed, folders: folders, now: now + 900)
        check("обычный выход из игры", engine.state(of: game) == .ready)
        let rate = engine.screenRate
        engine.screenRate = { 60 }
        var free = Settings()
        free.matchesScreen = false
        free.frameLimits[game.id] = 30
        check("кадров не больше, чем у экрана, а тихий режим важнее", engine.options(store.games, Settings()) == ["INSIDE": "x87 quick fps=60 trace"] && engine.options(store.games, free) == ["INSIDE": "x87 quick fps=30 trace"])
        var chosen = Settings()
        chosen.frameLimits[game.id] = 120
        check("предел игры доходит до движка, другие игры не задеты", engine.options(store.games, chosen) == ["INSIDE": "x87 quick fps=120 trace"] && chosen.speed(of: -1).frameLimit == 0)
        chosen.speed.frameLimit = 30
        check("предел игры важнее общего", chosen.speed(of: game.id).frameLimit == 120 && chosen.speed(of: -1).frameLimit == 30)
        chosen.gameSpeed[game.id] = SpeedProfile(size: .fast)
        chosen.frameLimits[game.id] = nil
        check("своя картинка общий предел не отменяет", chosen.speed(of: game.id) == SpeedProfile(size: .fast, frameLimit: 30))
        let old = #"{"speed":{"size":"full","frameLimit":30,"upscales":false},"gameSpeed":{"1":{"size":"full","frameLimit":0,"upscales":false},"2":{"size":"fast","frameLimit":30,"upscales":false}}}"#
        let moved = Settings.decode(Data(old.utf8))
        check("тихий режим из прошлой версии переносится", moved?.frameLimits == [1: 0, 2: 30] && moved?.speed(of: 1).frameLimit == 0 && moved?.speed(of: 3).frameLimit == 30 && moved?.gameSpeed[2]?.size == .fast)
        let (modes, full) = (engine.screenModes, engine.screenSize)
        engine.screenSize = { CGSize(width: 1710, height: 1112) }
        engine.screenModes = { [(1710, 1112), (1470, 956), (1470, 918), (1280, 832), (1280, 800), (1024, 666)].map { CGSize(width: $0.0, height: $0.1) } }
        engine.preview(unity: [game.id])
        var sharper = Settings()
        check("в полном размере MetalFX не нужен", engine.smallerMode(game, sharper) == nil)
        sharper.gameSpeed[game.id] = SpeedProfile(size: .balanced)
        check("«Баланс» рисует в настоящем разрешении той же формы", engine.smallerMode(game, sharper).map { [$0.width, $0.height] } == [1280, 832])
        check("пока экран не уменьшен, увеличение не включаем", engine.options(store.games, sharper)["INSIDE"]?.contains("fx=") == false)
        engine.preview(shrunk: game.id)
        check("экран уменьшен: увеличиваем ровно до настоящего", engine.options(store.games, sharper)["INSIDE"]?.contains("fx=1.3366") == true)
        sharper.gameSpeed[game.id] = SpeedProfile(size: .fast)
        check("«Быстро» рисует ещё меньше", engine.smallerMode(game, sharper).map { [$0.width, $0.height] } == [1024, 666])
        sharper.launchArguments[game.id] = "-screen-width 1280"
        check("размер, который задал человек, не трогаем", engine.smallerMode(game, sharper) == nil && engine.options(store.games, sharper)["INSIDE"]?.contains("fx=") == false)
        sharper.launchArguments = [:]
        check("игре не показываем разрешений больше её экрана", engine.options(store.games, sharper)["INSIDE"]?.contains("max=1024x666") == true)
        sharper.windowModes[game.id] = .window
        check("в окне экран не уменьшаем", engine.smallerMode(game, sharper) == nil)
        sharper.windowModes[game.id] = .full
        check("на весь экран уменьшаем", engine.smallerMode(game, sharper) != nil && (try? JSONEncoder().encode(sharper)).flatMap(Settings.decode)?.windowModes == [game.id: .full])
        sharper.windowModes = [:]
        let small = FrameTrace(text: "size\t1710\t1112\n"), huge = FrameTrace(text: "size\t2285\t1486\n")
        engine.noteStubborn(game.id, small, mode: "fx=1.3366"); engine.noteStubborn(game.id, huge, mode: "hud")
        check("послушную игру не трогаем", engine.canShrink(game, sharper) && engine.stubborn.isEmpty)
        engine.noteStubborn(game.id, huge, mode: "fx=1.3366 hud")
        check("непослушную запоминаем и больше не увеличиваем", !engine.canShrink(game, sharper) && engine.smallerMode(game, sharper) == nil && engine.options(store.games, sharper)["INSIDE"]?.contains("fx=") == false)
        engine.preview(stubborn: [])
        engine.preview(unity: [])
        check("играм на DirectX 9 экран не уменьшаем", engine.smallerMode(game, sharper) == nil)
        engine.requiredDirectX = { _ in 11 }
        check("а любой игре на DirectX 11 уменьшаем", engine.smallerMode(game, sharper) != nil)
        engine.requiredDirectX = { _ in nil }
        engine.preview(shrunk: nil)
        (engine.screenModes, engine.screenSize) = (modes, full)
        check("подсказка честная", FrameChoice.hint(120, screen: 60, matchesScreen: true).contains("60") && FrameChoice.hint(0, screen: 60, matchesScreen: true).contains("60")
            && FrameChoice.hint(120, screen: 120, matchesScreen: true) != FrameChoice.hint(120, screen: 60, matchesScreen: true) && FrameChoice.hint(0, screen: 60, matchesScreen: false) == tr("Без предела"))
        free.calmGames = [game.id]
        check("один поток DirectX 9 включается для игры", engine.options(store.games, free) == ["INSIDE": "x87 quick calm fps=30 trace"] && (try? JSONEncoder().encode(free)).flatMap(Settings.decode) == free)
        engine.screenRate = { 0 }
        defer { engine.screenRate = rate }
        check("ускорение для одиночной игры", engine.options(store.games, Settings()) == ["INSIDE": "x87 quick trace"])
        var silent = Settings()
        silent.keepsJournal = false
        silent.extendedDiagnostics = true
        check("причины записываются для журнала или расширенной диагностики", engine.options(store.games, silent)["INSIDE"]?.hasSuffix("trace") == true)
        silent.extendedDiagnostics = false
        check("не нужны никому: движок ничего лишнего не пишет", engine.options(store.games, silent)["INSIDE"]?.contains("trace") == false)
        var manual = Settings()
        manual.plainMathGames = [game.id]
        check("ускорение выключается вручную", engine.options(store.games, manual) == ["INSIDE": "trace"])
        var fast = Settings()
        fast.speed = SpeedProfile(size: .fast, frameLimit: 60, upscales: true)
        fast.showsFrameCounter = true
        check("общий профиль доходит до игры", engine.options(store.games, fast) == ["INSIDE": "x87 quick fps=60 hud trace"])
        fast.gameSpeed[game.id] = SpeedProfile(size: .full)
        fast.frameLimits[game.id] = 30
        check("профиль игры важнее общего", engine.options(store.games, fast) == ["INSIDE": "x87 quick fps=30 hud trace"])
        check("профили сохраняются", (try? JSONEncoder().encode(fast)).flatMap(Settings.decode) == fast)
        check("старый профиль без тихого режима", !(fast.speed.frameLimit == 30) && fast.speed(of: game.id).frameLimit == 30)
        engine.requiredDirectX = { $0 == game.id ? 12 : 11 }
        check("без файлов Apple режим DirectX 12 не включается", !engine.usesDirectX12(game, fast) && engine.options(store.games, fast) == ["INSIDE": "x87 quick fps=30 hud trace"])
        engine.preview(.ready("3.0"))
        check("игра с DirectX 12 получает свой режим", engine.options(store.games, fast) == ["INSIDE": "dx12 hud trace"])
        fast.directX12Games[game.id] = false
        check("режим DirectX 12 выключается вручную", engine.options(store.games, fast) == ["INSIDE": "x87 quick fps=30 hud trace"])
        engine.requiredDirectX = { _ in nil }
        fast.directX12Games[game.id] = true
        check("и включается вручную", engine.usesDirectX12(game, fast) && (try? JSONEncoder().encode(fast)).flatMap(Settings.decode) == fast)
        engine.preview(EngineStore.DirectX12State.missing)
        checkLaunch(store, game, check)
        checkEnding(store, game, check)
        checkWindow(store, game, check)
        checkQueue(store, game, check)
        if let online = store.games.first(where: { $0.id == 550 }) {
            engine.update(status: signedIn(), installs: [550: .installed], folders: [550: "Left 4 Dead 2"], now: now)
            check("сетевая игра с VAC не ускоряется", online.antiCheat == .vac && engine.options(store.games, Settings()) == ["Left 4 Dead 2": "trace"])
        }
        if let guarded = store.games.first(where: { $0.id == 1172470 }) {
            check("игра с EasyAntiCheat заблокирована", engine.state(of: guarded) == .blocked)
        }
    }

    /// Пустая папка вместо Steam: у человека его нет.
    private static let nothing = Steam(root: .temporaryDirectory.appending(path: "basalt-no-steam"))

    private static func suite(_ name: String) -> UserDefaults {
        let name = "app.basalt.checks.\(name)", defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    /// Steam, в который только что вошли: аккаунт уже есть, а списка игр ещё нет.
    private static func freshSteam() -> Steam {
        let root = URL.temporaryDirectory.appending(path: "basalt-fresh-steam-\(ProcessInfo.processInfo.processIdentifier)")
        for folder in ["config", "appcache", "userdata"] { try? FileManager.default.createDirectory(at: root.appending(path: folder), withIntermediateDirectories: true) }
        let users = "\"users\"\n{\n\t\"76561190000000001\"\n\t{\n\t\t\"PersonaName\"\t\t\"Новый игрок\"\n\t\t\"RememberPassword\"\t\t\"1\"\n\t\t\"timestamp\"\t\t\"5\"\n\t}\n}\n"
        try? users.write(to: root.appending(path: "config/loginusers.vdf"), atomically: true, encoding: .utf8)
        return Steam(root: root)
    }

    /// Библиотека без обычного Steam для Mac и у совсем нового человека.
    private static func checkSources(_ both: LibraryStore, _ check: (String, Bool) -> Void) async {
        let home = EngineHome()
        let alone = LibraryStore(steam: nothing, engineSteam: Steam(root: home.steam, drive: home.drive), defaults: suite("alone"), findMacSteam: { false })
        await alone.start()
        // Из Steam движка могли выйти, тогда сравнивать не с чем.
        if alone.games.isEmpty { print("ПРОПУСК в Steam от Basalt никто не вошёл") } else { check("без Steam для Mac библиотека та же: \(alone.games.count)", alone.account != nil && alone.games.count > 0 && Set(alone.games.map(\.id)) == Set(both.games.map(\.id))) }
        engine.preview(EngineStore.Phase.ready)
        engine.update(status: signedIn(), installs: [:], folders: [:])
        if let game = alone.games.first(where: { $0.id == 570 }) {
            check("игра с версией для Mac пойдёт в Windows-версии", !alone.runsNatively(game, engine) && both.runsNatively(game, engine) && engine.state(of: game) == .missing)
            check("и размер показан для неё", alone.size(of: game, engine) == game.windowsSize && both.size(of: game, engine) == game.size)
        }
        let empty = LibraryStore(steam: nothing, engineSteam: nothing, defaults: suite("empty"), findMacSteam: { false })
        await empty.start()
        check("новому человеку показываем первый экран", empty.account == nil && empty.candidates.isEmpty)
        let new = LibraryStore(steam: nothing, engineSteam: freshSteam(), defaults: suite("new"), findMacSteam: { false })
        await new.followEngine()
        check("после входа ждём список, а не пугаем ошибкой", new.account?.displayName == "Новый игрок" && new.games.isEmpty && new.isCollecting && new.problem == nil)
        await both.followEngine()
        check("аккаунт из движка не сбрасывает ту же библиотеку", !both.games.isEmpty)
        alone.disconnect()
        check("после выхода библиотеки на экране нет", alone.account == nil && alone.games.isEmpty)
    }

    private static func processorTime() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
    }

    /// Свайпы, щипок, кнопки мыши и история. События собраны так, как их присылает трекпад.
    private static func checkGestures(_ store: LibraryStore, _ window: NSWindow, _ navigator: Navigator, _ check: (String, Bool) -> Void) async {
        func run(_ moves: [(Double, Double)], back: Bool = true, forward: Bool = true) -> Swipe.Answer {
            var swipe = Swipe()
            swipe.begin(back: back, forward: forward)
            for move in moves { _ = swipe.move(move.0, move.1, isOver: false, isInertia: false) }
            return swipe.move(0, 0, isOver: true, isInertia: false)
        }
        let right = Array(repeating: (20.0, 1.0), count: 8), left = right.map { (-$0.0, $0.1) }
        check("свайп вправо ведёт назад, влево вперёд", run(right) == .finish(.back) && run(left) == .finish(.forward))
        check("прокрутка вниз остаётся прокруткой", run(Array(repeating: (3, 20), count: 9)) == .pass && run(Array(repeating: (12, 10), count: 9)) == .pass)
        check("короткое движение не срабатывает, а резкое срабатывает", run(Array(repeating: (4, 0), count: 8)) == .cancel && run([(6, 0), (22, 0), (30, 0)]) == .finish(.back))
        check("повёл обратно, значит передумал", run(right + Array(repeating: (-15, 0), count: 6)) == .cancel)
        check("идти некуда: свайпа нет", run(right, back: false) == .pass && run(left, forward: false) == .pass)
        var pinch = Pinch()
        check("щипок копится до ступени", pinch.add(0.1) == 0 && pinch.add(0.13) == 1 && pinch.add(-0.5) == -2)

        let games = Array(store.games.prefix(2)), path = Navigator()
        path.restart(at: .home)
        check("на первом экране возвращаться некуда", !path.canGoBack && !path.canGoForward)
        path.show(.library(.all)); path.show(.library(.all)); path.open(games[0], from: CGRect(x: 1, y: 1, width: 9, height: 9)); path.show(.settings)
        path.goBack()
        check("назад из настроек на страницу игры", path.screen == .library(.all) && path.game == games[0])
        path.goBack()
        check("назад в библиотеку, повторы не копятся", path.screen == .library(.all) && path.game == nil)
        path.goBack()
        check("назад на главную", path.screen == .home && !path.canGoBack)
        path.goForward(); path.goForward()
        check("вперёд к той же игре", path.game == games[0] && path.canGoForward)
        path.open(games[1])
        check("новый переход стирает «вперёд»", !path.canGoForward && path.game == games[1])

        let preferences = freshPreferences(), gestures = Gestures(navigator, preferences)
        func scroll(_ phase: Int64, _ dx: Double, _ dy: Double = 0, inertia: Int64 = 0) -> Bool {
            guard let source = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(dy), wheel2: Int32(dx), wheel3: 0) else { return false }
            source.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            source.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            source.setIntegerValueField(.scrollWheelEventMomentumPhase, value: inertia)
            return NSEvent(cgEvent: source).map { gestures.handle($0, in: window) } ?? false
        }
        navigator.restart(at: .home)
        navigator.open(games[0])
        try? await Task.sleep(for: .milliseconds(500))
        if NSEvent.isSwipeTrackingFromScrollEventsEnabled {
            _ = scroll(1, 0)
            for _ in 0..<5 { _ = scroll(2, 20) }
            check("страница идёт за пальцами", navigator.game == games[0] && navigator.slide?.direction == .back && (navigator.slide?.part ?? 0) > 0.05)
            for _ in 0..<4 { _ = scroll(2, 20) }
            let isOurs = scroll(4, 0)
            try? await Task.sleep(for: .milliseconds(800))
            check("отпустил: вернулись на главную", isOurs && navigator.game == nil && navigator.slide == nil && navigator.canGoForward)
            check("инерция после свайпа не прокручивает новую страницу", scroll(0, 30, inertia: 2))
            _ = scroll(1, 0)
            for _ in 0..<9 { _ = scroll(2, 0, 20) }
            check("обычная прокрутка проходит дальше", !scroll(4, 0) && navigator.game == nil)
            gestures.isBlocked = { true }
            _ = scroll(1, 0)
            for _ in 0..<9 { _ = scroll(2, -20) }
            check("поверх окна вопрос: жесты молчат", !scroll(4, 0) && navigator.game == nil)
            gestures.isBlocked = { false }
        } else { print("—      свайп между страницами выключен в настройках macOS, живую часть не проверяю") }
        try? await Task.sleep(for: .milliseconds(500))
        check("над рядом игр листается ряд", gestures.isOverRow(NSPoint(x: 700, y: 820 - 600), in: window) && !gestures.isOverRow(NSPoint(x: 700, y: 820 - 200), in: window))
        func mouse(_ button: UInt32) {
            guard let source = CGEvent(mouseEventSource: nil, mouseType: .otherMouseUp, mouseCursorPosition: .zero, mouseButton: CGMouseButton(rawValue: button)!) else { return }
            source.setIntegerValueField(.mouseEventButtonNumber, value: Int64(button))
            if let event = NSEvent(cgEvent: source) { _ = gestures.handle(event, in: window) }
        }
        navigator.restart(at: .home)
        navigator.show(.settings)
        mouse(3)
        try? await Task.sleep(for: .milliseconds(800))
        check("боковая кнопка мыши: назад", navigator.screen == .home)
        mouse(4)
        mouse(3)
        mouse(4)
        try? await Task.sleep(for: .milliseconds(800))
        check("вторая боковая кнопка: вперёд", navigator.screen == .settings)
        navigator.restart(at: .home)
    }

    /// Вопрос о памяти перед игрой: когда появляется и что делают его кнопки.
    private static func checkMemory(_ game: Game, _ check: (String, Bool) -> Void) {
        let root = URL.temporaryDirectory.appending(path: "memory-\(UUID().uuidString)"), engine = EngineStore(home: EngineHome(root: root))
        defer { try? FileManager.default.removeItem(at: root) }
        let mib = Int64(1) << 20
        var asked: [EngineStore.Action] = [], closed: [pid_t] = [], settings = Settings(), now = MemoryNow(free: 2000 * mib, programs: [OpenProgram(id: 7, name: "Safari", path: "/Applications", memory: 1900 * mib)])
        engine.perform = { asked.append($0) }
        engine.update(status: signedIn(), installs: [game.id: .installed], folders: [game.id: "The Forest"])
        (engine.memoryNow, engine.closeProgram) = ({ now }, { closed.append($0) })
        func play(_ isChecked: Bool = false) { asked = []; engine.play(game, games: [game], settings: settings, isMemoryChecked: isChecked) }
        play()
        check("незнакомую игру запускаем без вопросов", engine.tight == nil && asked == [.play(game.id)])
        engine.appetites = Appetites([game.id: 5467])
        play()
        check("тяжёлой игре мало памяти: сначала спрашиваем", engine.tight?.need == 5467 * mib && asked.isEmpty)
        engine.closeProgram(7)
        now = MemoryNow(free: 3900 * mib, programs: [])
        engine.refreshMemoryCheck()
        check("числа обновляются, а закрываем только то, что попросили", engine.tight?.now == now && closed == [7])
        engine.cancelMemoryCheck()
        check("«Отмена» игру не запускает", engine.tight == nil && asked.isEmpty)
        now = MemoryNow(free: 2000 * mib, programs: [OpenProgram(id: 7, name: "Safari", path: "/Applications", memory: 1900 * mib)])
        play()
        play(true)
        check("«Играть» запускает и второй раз не спрашивает", engine.tight == nil && asked == [.play(game.id)])
        settings.checksMemory = false
        play()
        check("выключили в настройках: не спрашиваем", engine.tight == nil && asked == [.play(game.id)])
        check("память считаем как «Мониторинг системы»", (8 * 1024 * mib).memoryText.hasPrefix("8 ") && (638 * mib).memoryText.hasPrefix("638"))
        let saved = (try? JSONEncoder().encode(settings)).flatMap(Settings.decode)
        check("выбор о памяти сохраняется, а по умолчанию проверка включена", saved?.checksMemory == false && Settings().checksMemory)
    }

    /// Последние запуски на странице игры и ровные края логотипов.
    private static func checkSessions(_ check: (String, Bool) -> Void) {
        let folder = URL.temporaryDirectory.appending(path: "sessions-\(UUID().uuidString)"), file = folder.appending(path: "played.json"), now = Date()
        defer { try? FileManager.default.removeItem(at: folder) }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Так выглядел файл до 0.1.29: запуск один.
        try? JSONEncoder().encode([1: PlayHistory.Record(fps: 43, seconds: 400, ended: now - 9000)]).write(to: file)
        let history = PlayHistory(file: file)
        check("прошлый запуск виден и после обновления", history.sessions(of: 1).map(\.fps) == [43])
        guard let facts = PlayFacts(FrameTrace(text: (4...13).map { "\($0 * 10)\t400\t10000\t20\t90\t30\t25\t900\t1000\t1\t0\t0\t97" }.joined(separator: "\n"))) else { return check("замер для проверки", false) }
        for step in 1...25 { history.add(1, seconds: 100 + step, fps: 50, note: step == 25 ? .advice(.smaller, facts) : nil, ended: now - 3000 + Double(step)) }
        history.add(1, seconds: 30, fps: 10, ended: now)
        let again = PlayHistory(file: file)
        check("помним 20 последних, новые первыми, короткие не в счёт", again.sessions(of: 1).count == 20 && again.sessions(of: 1).first?.seconds == 125)
        check("совет переживает перезапуск", again.log.notes[1] == .advice(.smaller, facts))
        again.clearNote(1)
        check("принятый совет больше не показываем", PlayHistory(file: file).log.notes[1] == nil)
        guard let canvas = CGContext(data: nil, width: 100, height: 60, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        canvas.setFillColor(.white)
        canvas.fill(CGRect(x: 30, y: 10, width: 40, height: 20))
        let trimmed = canvas.makeImage().map(ArtworkLoader.trim)
        check("у логотипа отрезаны пустые поля", trimmed?.width == 40 && trimmed?.height == 20)
        canvas.clear(CGRect(x: 0, y: 0, width: 100, height: 60))
        check("пустую картинку не портим", canvas.makeImage().map(ArtworkLoader.trim)?.width == 100)
    }

    /// Ожидание удаления: помнится, кончается и забывает настройки только той игры.
    private static func checkPending(_ check: (String, Bool) -> Void) {
        let home = EngineHome(root: .temporaryDirectory.appending(path: "pending-\(UUID().uuidString)")), now = Date()
        let removal = PendingRemoval(leftovers: GameLeftovers(id: 10, name: "Game", folder: "Game", home: home), isClean: true, asked: now)
        check("просьба убрать начисто переживает перезапуск", (try? JSONEncoder().encode(removal)).flatMap { try? JSONDecoder().decode(PendingRemoval.self, from: $0) } == removal)
        check("отменили в Steam: через 15 минут просьба забыта", !removal.isExpired(now + 600) && removal.isExpired(now + 1000))
        let preferences = freshPreferences()
        preferences.frameLimits = [10: 30, 11: 60]
        preferences.windowModes = [10: .window]
        preferences.launchArguments = [10: "-novid"]
        preferences.favorites = [10]
        preferences.forget(10)
        check("забываем настройки только удалённой игры", preferences.frameLimits == [11: 60] && preferences.windowModes.isEmpty && preferences.launchArguments.isEmpty && preferences.favorites == [10])
    }

    /// Совет, принятый и нет, и ответ после следующей игры.
    private static func checkAdvice(_ check: (String, Bool) -> Void) {
        let file = FileManager.default.temporaryDirectory.appending(path: "advice-\(UUID().uuidString).json"), preferences = freshPreferences()
        defer { try? FileManager.default.removeItem(at: file) }
        func played(_ fps: Int, graphics: Int = 97) -> FrameTrace { FrameTrace(text: (4...13).map { "\($0 * 10)\t\(fps * 10)\t10000\t20\t90\t30\t25\t900\t1000\t1\t0\t0\t\(graphics)" }.joined(separator: "\n")) }
        func note(_ advisor: Advisor, _ trace: FrameTrace) -> Advisor.Note? { advisor.note(after: trace, of: 10, settings: preferences.values, canShrink: true, canLimit: true) }
        let advisor = Advisor(file: file)
        guard case .advice(.smaller, let facts)? = note(advisor, played(38)) else { return check("совет уменьшить картинку", false) }
        check("совет уменьшить картинку", true)
        advisor.accept(.smaller, facts, for: 10, preferences)
        check("кнопка меняет только эту игру", preferences.gameSpeed[10]?.size == .balanced && preferences.speed.size == .full)
        // Совет помнится и после перезапуска Basalt.
        let later = Advisor(file: file)
        if case .helped(let taken, let now)? = note(later, played(52)) { check("помогло: было и стало", taken.before.middle == 38 && now.middle == 52) } else { check("помогло: было и стало", false) }
        check("плавной игре больше ничего не советуем", note(later, played(59)) == nil)
        guard case .advice(.smaller, let again)? = note(later, played(38)) else { return check("есть куда уменьшать ещё", false) }
        later.accept(.smaller, again, for: 10, preferences)
        check("второй раз уменьшает до «Быстро»", preferences.gameSpeed[10]?.size == .fast)
        if case .useless(let taken, _)? = note(later, played(39)) {
            later.undo(taken, for: 10, preferences)
            check("не помогло: возвращаем как было", preferences.gameSpeed[10]?.size == .balanced)
        } else { check("не помогло: возвращаем как было", false) }
        check("бесполезное больше не советуем", note(later, played(38)) == nil)
        let stubborn = Advisor(file: file.appendingPathExtension("2"))
        defer { try? FileManager.default.removeItem(at: file.appendingPathExtension("2")) }
        preferences.gameSpeed = [:]
        check("не приняли дважды: не надоедаем", note(stubborn, played(38)) != nil && note(stubborn, played(38)) != nil && note(stubborn, played(38)) == nil)
    }

    /// Базовая диагностика не содержит лишнего, расширенная содержит причины, выключение стирает собранное.
    private static func checkDiagnostics(_ check: (String, Bool) -> Void) async {
        let folder = FileManager.default.temporaryDirectory.appending(path: "diagnostics-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "records.json"), home = EngineHome(root: folder), steam = WindowsSteam(home: home), now = Date()
        let played = folder.appending(path: "Played")
        try? FileManager.default.createDirectory(at: played, withIntermediateDirectories: true)
        func session() -> PlayedSession? {
            try? "Limbo\t1798573965\t600\t590000\t35000\t29\n".write(to: played.appending(path: "999991.txt"), atomically: true, encoding: .utf8)
            try? (1...12).map { "\($0 * 10)\t600\t10000\t20\t90\t50\t25\t900\t1000\t1\t0\t0\n" }.joined().write(to: played.appending(path: "999991.trace"), atomically: true, encoding: .utf8)
            return steam.takeSessions().first
        }
        guard let first = session(), let second = session() else { return check("запись игры с подробностями читается", false) }
        check("подробности читаются и убираются", first.trace.samples.count == 12 && (try? FileManager.default.contentsOfDirectory(atPath: played.path))?.isEmpty == true)
        let base = Diagnostics(file: file)
        base.played(10, first, mode: "calm")
        check("выключенная ничего не пишет", base.records.isEmpty)
        base.set(.basic)
        base.failed("Steam", "не запускается", "NSPOSIXErrorDomain 2"); base.failed("Steam", "не запускается", "NSPOSIXErrorDomain 2")
        check("одинаковые ошибки складываются", base.records.count == 1 && base.records.first?.times == 2)
        base.ended(10, "crashed", codes: [3], now: now); base.played(10, first, mode: "calm", now: now + 3)
        check("вылет и кадры попадают в одну запись", base.records.count == 2 && base.records.last?.ending == "crashed" && base.records.last?.fps == 59)
        check("в базовой нет подробностей", base.records.allSatisfy { $0.details == nil } && !Diagnostics.text(base.records[1]).contains("calm"))
        base.began(10); base.ended(10, "crashed", now: now + 5)
        check("второй вылет подряд не теряется", base.records.count == 3)
        base.set(.extended)
        base.played(10, second, mode: "calm", now: now + 500)
        check("в расширенной есть причины", base.records.count == 4 && base.records.last?.details?.usualFPS == 60 && base.records.last?.details?.samples?.count == 12 && base.records.last?.details?.mode == "calm")
        Diagnostics.flush()
        let again = Diagnostics(file: file)
        again.set(.extended)
        check("записи помнятся", again.records == base.records)
        again.set(.basic)
        check("вернулись к базовой: подробности стёрты", again.records.count == 4 && again.records.allSatisfy { $0.details == nil })
        again.set(.off); Diagnostics.flush()
        check("выключили: всё стёрто", again.records.isEmpty && !FileManager.default.fileExists(atPath: file.path))
        again.set(.basic)
        for number in 0..<250 { again.failed("проверка", "\(number)", nil) }
        check("записей не больше двухсот", again.records.count == Diagnostics.limit)
        check("старые записи удаляются", { Diagnostics.flush(); let late = Diagnostics(file: file); late.set(.basic, now: now + 40 * 86_400); return late.records.isEmpty }())
        let settings = Settings()
        check("по умолчанию базовая включена, расширенная выключена", settings.basicDiagnostics && !settings.extendedDiagnostics && Diagnostics.level(settings) == .basic)
        check("проверки не трогают настоящие записи", Diagnostics.shared.level == .off)
    }

    /// Подсказки параметров запуска: общие, из списка и то, что из плохого списка ничего не проходит.
    private static func checkTips(_ check: (String, Bool) -> Void) async {
        let folder = FileManager.default.temporaryDirectory.appending(path: "tips-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "tips.json"), tips = Tips(file: file, bundled: nil)
        var asked: [URL] = []
        tips.fetch = { url in
            asked.append(url)
            return Data(#"{"version":2,"games":{"10":[{"arguments":"-nojoy","en":"No joystick"},{"arguments":"+exec evil","en":"Bad"},{"arguments":"-x http://a.b","en":"Bad"}]}}"#.utf8)
        }
        check("без списка есть общие подсказки", !tips.tips(for: 10, kind: .goldSource).isEmpty && tips.tips(for: 10, kind: nil).isEmpty)
        await tips.refresh(); await tips.refresh()
        check("список скачивается целиком и раз в сутки", asked == [Tips.source])
        check("опасное из списка отброшено", tips.tips(for: 10, kind: nil).map(\.arguments) == ["-nojoy"])
        check("список помнится", Tips(file: file, bundled: nil).tips(for: 10, kind: nil).count == 1)
        tips.fetch = { _ in Data("<html>".utf8) }
        await tips.refresh(now: Date().addingTimeInterval(90_000))
        check("испорченный ответ список не портит", tips.tips(for: 10, kind: nil).count == 1)
        check("все общие подсказки сами проходят проверку", [GameKind.unity, .source, .goldSource, .unreal].allSatisfy { kind in tips.tips(for: 0, kind: kind).allSatisfy { LaunchArguments.isSafe($0.arguments) } })
        var settings = Settings()
        settings.launchArguments[10] = "-novid"
        settings.showsOverlay = true
        let saved = (try? JSONEncoder().encode(settings)).flatMap(Settings.decode)
        check("параметры и оверлей сохраняются", saved?.launchArguments == [10: "-novid"] && saved?.showsOverlay == true)
        let preferences = freshPreferences()
        preferences.launchArguments[10] = "-novid"
        preferences.frameLimits[10] = 30
        preferences.reset()
        check("сброс вида параметры не трогает", preferences.launchArguments == [10: "-novid"] && preferences.frameLimits == [10: 30])
    }

    /// Basalt прячется на время игры и возвращается, но только если спрятался сам.
    private static func checkHiding(_ check: (String, Bool) -> Void) async {
        let hiding = Hiding()
        var isHidden = false, log = ""
        hiding.hide = { isHidden = true; log += "h" }
        hiding.show = { isHidden = false; log += "s" }
        hiding.isHidden = { isHidden }
        let short = Duration.milliseconds(60)
        func pause() async { try? await Task.sleep(for: .milliseconds(160)) }
        let late = Hiding()
        (late.hide, late.show, late.isHidden) = ({ log += "x" }, {}, { false })
        late.update(isPlaying: true, after: short); await pause()
        check("открыли Basalt посреди игры: не прячется", log.isEmpty)
        hiding.update(isPlaying: false)
        hiding.update(isPlaying: true, after: short); hiding.update(isPlaying: false); await pause()
        check("игра закрылась раньше пяти секунд: Basalt не мелькает", log.isEmpty)
        hiding.update(isPlaying: true, after: short); await pause(); hiding.update(isPlaying: false)
        check("прячется на время игры и возвращается", log == "hs")
        isHidden = true
        hiding.update(isPlaying: true, after: short); await pause(); hiding.update(isPlaying: false)
        check("спрятал сам человек: не показываем", log == "hs" && isHidden)
        isHidden = false
        hiding.update(isPlaying: true, after: short); await pause(); isHidden = false; hiding.update(isPlaying: false)
        check("открыл Basalt посреди игры: больше не прячем", log == "hsh")
        for _ in 0..<3 { hiding.update(isPlaying: false) }
        hiding.update(isPlaying: true, after: short); await pause(); hiding.callAttention()
        check("игра зависла: Basalt показывается", log == "hshhs" && !isHidden)
        hiding.update(isPlaying: false)
        hiding.isOn = false
        hiding.update(isPlaying: true, after: short); await pause()
        check("скрытие выключается", log == "hshhs")
    }

    /// Сама замена программы проверяется отдельно: scripts/check-updates.sh.
    private static func checkUpdates(_ check: (String, Bool) -> Void) {
        let text = "\n[en]\n- One\n- Two\n[ru]\n- Раз\n"
        check("новости на своём языке", Release.notes(in: text, language: "ru") == ["Раз"] && Release.notes(in: text, language: "de") == ["One", "Two"])
        check("программа из временной папки не обновляется", Updates.isTemporary("/private/var/folders/x/AppTranslocation/1/d/Basalt.app") && !Updates.isTemporary("/Applications/Basalt.app"))
        func said(_ domain: String, _ code: Int, under: NSError? = nil) -> String { Updates.explain(NSError(domain: domain, code: code, userInfo: under.map { [NSUnderlyingErrorKey: $0] } ?? [:])) }
        check("про интернет говорим, только если дело в нём", said("SUSparkleErrorDomain", 1005).contains("«Программы»") && said("SUSparkleErrorDomain", 3001).contains("подписи")
            && said("SUSparkleErrorDomain", 4005, under: NSError(domain: "SUSparkleErrorDomain", code: 1003)).contains("«Программы»")
            && said("SUSparkleErrorDomain", 2001, under: URLError(.notConnectedToInternet) as NSError).contains("интернет") && !said("SUSparkleErrorDomain", 4005).contains("интернет"))
        check("сборка без ключа обновлений не предлагает", !Updates.shared.isAvailable)
        Updates.shared.preview(.found(Release(version: "0.3", notes: [], size: 1)))
        Updates.shared.later()
        check("«Позже» убирает плашку", Updates.shared.state == .idle)
        var settings = Settings()
        settings.checksUpdates = false
        check("выключатель проверки сохраняется", (try? JSONEncoder().encode(settings)).flatMap(Settings.decode)?.checksUpdates == false)
    }

    /// Падение отличаем от принудительного закрытия по отчёту macOS.
    private static func checkHealth(_ check: (String, Bool) -> Void) {
        let folder = URL.temporaryDirectory.appending(path: "basalt-check-health-\(UUID().uuidString)"), files = FileManager.default
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        let marker = folder.appending(path: "running.txt"), report = folder.appending(path: "Basalt-2026.ips")
        Problems.shared.current = nil
        Health.checkLastRun(marker, folder)
        check("обычный выход: сообщений нет", Problems.shared.current == nil)
        try? "999993".write(to: marker, atomically: true, encoding: .utf8)
        Health.checkLastRun(marker, folder)
        check("принудительное закрытие: не пугаем", Problems.shared.current == nil && Health.lastCrash == nil)
        try? "{}".write(to: report, atomically: true, encoding: .utf8)
        Health.checkLastRun(marker, folder)
        check("после падения говорим и предлагаем отчёт", Problems.shared.current != nil && Health.lastCrash?.lastPathComponent == report.lastPathComponent)
        Problems.shared.current = nil
        let system = Health.system(engine)
        check("в сведениях о Mac нет имени", system.contains("macOS") && !system.contains(NSUserName()))
    }

    /// Проценты загрузки игры: везде одни, назад не идут и не пропадают.
    private static func checkLoads(_ check: (String, Bool) -> Void) {
        let loads = Loads(), start = Date(), gigabyte: Int64 = 1_000_000_000
        func see(_ second: Double, _ windows: [Int: SteamDownload], mac: [Int: SteamDownload] = [:], installed: Set<Int> = []) -> Set<Int> { loads.update(mac: mac, windows: windows, macReady: [77], windowsReady: installed, now: start + second) }
        func going(_ part: Double) -> SteamDownload { SteamDownload(stage: .downloading, received: Int64(part * 4_000_000_000), total: 4 * gigabyte) }
        let stopped = SteamDownload(stage: .stopped, received: gigabyte, total: 4 * gigabyte), waiting = SteamDownload(stage: .preparing, received: 0, total: 0)
        _ = see(0, [1: waiting])
        check("пока размера нет, процентов тоже", loads.item(1)?.stage == .preparing && loads.item(1)?.part == nil && loads.item(1)?.shortText(others: 0) == "Готовится")
        for second in 0..<30 { _ = see(Double(second), [1: going(0.25 + Double(second) * 0.002)]) }
        let item = loads.item(1)
        check("скорость и время: \(item?.shortText(others: 0) ?? "")", item.map { abs(($0.speed ?? 0) - 8_000_000) < 300_000 && $0.shortText(others: 0) == "30% · около 6 мин" } == true)
        check("подробная строка: \(item?.longText ?? "")", item?.longText.contains("из 4 ГБ") == true && item?.longText.contains("МБ/с") == true)
        _ = see(30, [1: going(0.1)])
        check("назад проценты не идут", loads.item(1)?.percentText == "30%")
        _ = see(31, [:]); _ = see(36, [:])
        check("запись на миг не прочиталась: загрузка на месте", loads.item(1)?.percentText == "30%" && loads.items.count == 1)
        _ = see(38, [1: going(0.32), 2: SteamDownload(stage: .stopped, received: 0, total: 0)])
        check("вторая игра ждёт в очереди", loads.items.map(\.id) == [1, 2] && loads.item(2)?.stage == .queued && loads.item(1)?.shortText(others: 1) == "32% · ещё 1")
        _ = see(40, [1: stopped])
        check("остановилась: пауза, проценты остались", loads.item(1)?.stage == .paused && loads.item(1)?.shortText(others: 0) == "32% · на паузе" && !loads.items.filter { $0.id == 1 }.contains(where: \.isMoving))
        _ = see(60, [1: SteamDownload(stage: .preparing, received: 0, total: 0)])
        check("после паузы Steam готовится, доля не сбрасывается", loads.item(1)?.percentText == "32%" && loads.item(2) == nil)
        _ = see(61, [1: SteamDownload(stage: .installing, received: 4 * gigabyte, total: 4 * gigabyte)])
        check("после ста процентов пишем словами", loads.item(1)?.shortText(others: 0) == "Устанавливается")
        let finished = see(62, [:], installed: [1]), again = see(63, [:], installed: [1])
        check("докачалась: сообщаем один раз", finished == [1] && again.isEmpty && loads.item(1)?.stage == .done && loads.isMoving == false)
        _ = see(69, [:], installed: [1])
        check("«Готово» уходит само", loads.items.isEmpty)
        for second in stride(from: 100.0, through: 160, by: 1) { _ = see(second, [3: going(0.5 + floor((second - 100) / 10) * 0.02)]) }
        check("Steam сообщает раз в 10 секунд, а скорость ровная: \(loads.item(3)?.longText ?? "")", loads.item(3)?.speed.map { $0 > 6_000_000 && $0 < 10_000_000 } == true)
        // Запись Steam стоит на месте, а файлы растут: 5 ГБ распакованной игры, 4 ГБ загрузки.
        func disk(_ received: Double, _ staged: Double, _ written: Double) -> SteamDownload { SteamDownload(stage: .downloading, received: Int64(received * 1e9), total: 4 * gigabyte, staged: Int64(staged * 1e9), stageTotal: 5 * gigabyte, written: Int64(written * 1e9)) }
        for second in 200...230 { _ = see(Double(second), [4: disk(0, 0, Double(second - 200) * 0.05)]) }
        check("Steam молчит, а проценты идут по диску: \(loads.item(4)?.longText ?? "")", loads.item(4)?.percentText == "30%" && loads.item(4)?.speed.map { abs($0 - 40_000_000) < 4_000_000 } == true)
        // Steam назвал число: на 1,55 ГБ файлов пришлось 1,4 ГБ загрузки. Дальше считаем с этой плотностью.
        _ = see(231, [4: disk(1.4, 1.6, 1.55)]); let jumped = loads.item(4)?.percentText
        _ = see(232, [4: disk(1.4, 1.6, 2.4)])
        check("Steam назвал число: идём от него и учитываем сжатие", jumped == "35%" && loads.item(4)?.percentText == "54%")
        _ = see(233, [4: disk(1.4, 1.6, 5.2)])
        check("по диску ста процентов не обещаем", loads.item(4)?.percentText == "99%")
        // Пауза и продолжение: дальше считаем от точного числа Steam.
        let halted = SteamDownload(stage: .stopped, received: 1_400_000_000, total: 4 * gigabyte)
        _ = see(300, [5: halted])
        loads.ask(true, now: start + 301)
        _ = see(302, [5: halted]); let isAsking = loads.asked
        _ = see(304, [5: disk(1.4, 1.6, 1.7)])
        check("«Продолжить» ждёт ответа Steam", isAsking == true && loads.asked == nil && loads.item(5)?.stage == .downloading)
        _ = see(306, [5: disk(1.4, 1.6, 2.55)])
        check("после паузы лишнее на диске за загрузку не считаем", loads.item(5)?.percentText == "52%")
        _ = see(312, [5: disk(1.4, 1.6, 2.55)]); let calm = loads.item(5)?.isStarving
        _ = see(320, [5: disk(1.4, 1.6, 2.55)])
        check("тишина: Steam ждёт сервер, время не выдумываем", calm == false && loads.item(5)?.shortText(others: 0) == "52% · ждёт сервер" && loads.item(5)?.longText.contains("Steam ждёт ответа сервера") == true)
        _ = see(322, [5: disk(1.4, 1.6, 2.6)])
        check("пошло дальше: пометка ушла", loads.item(5)?.isStarving == false)
        loads.ask(false, now: start + 323)
        _ = see(364, [5: disk(1.4, 1.6, 2.8)])
        check("Steam не ответил: кнопка снова обычная", loads.asked == nil)
        _ = see(366, [5: SteamDownload(stage: .downloading, received: 2_100_000_000, total: 4_100_000_000)])
        check("прибавились общие библиотеки: проценты не падают", (loads.item(5)?.part ?? 0) >= 0.565 && loads.item(5)?.total == 4_100_000_000)
        // Скорость известна: плотно сжатые файлы не уносят проценты вперёд.
        func fast(_ written: Double) -> SteamDownload { var load = disk(1.0, 1.1, written); (load.rate, load.heard) = (6_500_000, start + 400); return load }
        _ = see(399, [6: SteamDownload(stage: .stopped, received: gigabyte, total: 4 * gigabyte)])
        _ = see(400, [6: fast(1.1)])
        for second in 1...60 { _ = see(400 + Double(second), [6: fast(1.1 + Double(second) * 0.03)]) }
        check("файлы растут быстрее загрузки: проценты держатся скорости и не врут о тишине", loads.item(6).map { $0.received < 1_500_000_000 && !$0.isStarving } == true)
        // Диск ничего не показывает: ведём по одной скорости.
        var blind = fast(0); blind.written = nil
        _ = see(500, [8: SteamDownload(stage: .stopped, received: gigabyte, total: 4 * gigabyte)])
        for second in 1...60 { _ = see(500 + Double(second), [8: blind]) }
        check("диск молчит: считаем по скорости", loads.item(8).map { $0.received > 1_350_000_000 && $0.received < 1_450_000_000 && !$0.isStarving } == true)
        _ = see(600, [77: SteamDownload(stage: .stopped, received: 0, total: 0)]); _ = see(601, [:])
        check("игра стоит в другом Steam: отменённая загрузка не «Готово»", loads.item(77).map { $0.stage != .done } ?? true)
        check("слова вместо 0% и 100%", Loads.Item(id: 1, place: .windows, stage: .queued, total: 10).badgeText == "В очереди" && Loads.Item(id: 1, place: .windows, stage: .installing, received: 10, total: 10).badgeText == "Устанавливается" && Loads.Item(id: 1, place: .windows, stage: .downloading, total: 10).badgeText == "Скачивается")
        Loads.shared.preview([.init(id: 7, place: .windows, stage: .downloading, received: 28, total: 100)])
        check("цифра одна на всех", InstallState.downloading(0.9).counted(7) == .downloading(0.28) && InstallState.installed.counted(7) == .installed && InstallState.downloading(0.9).counted(8) == .downloading(0.9))
        Loads.shared.preview([])
    }

    private static func checkDownloads(_ check: (String, Bool) -> Void) {
        func text(_ received: Int64, _ total: Int64, _ speed: Double?) -> String { DownloadProgress(received: received, total: total, speed: speed).detailText.replacingOccurrences(of: "\u{A0}", with: " ") }
        check("ход загрузки словами: \(text(112_000_000, 266_000_000, 6_700_000))", text(112_000_000, 266_000_000, 6_700_000) == "112 МБ из 266 МБ · 6,7 МБ/с · осталось 20 с")
        check("медленный интернет: \(text(0, 266_000_000, 640_000))", text(0, 266_000_000, 640_000) == "1 МБ из 266 МБ · 0,6 МБ/с · осталось 7 мин")
        check("без скорости время не выдумываем", text(1_000_000, 266_000_000, nil) == "1 МБ из 266 МБ")
        var asked: [EngineStore.Action] = []
        engine.perform = { asked.append($0) }
        engine.installEngine()
        engine.installDirectX12(from: URL(filePath: "/tmp/x.dmg"))
        check("кнопки загрузки", asked == [.installEngine, .installDirectX12])
    }

    /// Индикатор Steam во всех состояниях, вход и выход.
    private static func checkConnection(_ check: (String, Bool) -> Void) {
        let now = Date()
        var steam = WindowsSteam.Status()
        func see(_ seconds: TimeInterval = 0) -> EngineStore.Connection {
            engine.update(status: steam, installs: [:], folders: [:], now: now + seconds)
            return engine.connection
        }
        engine.preview(EngineStore.Phase.missing)
        check("без движка видна библиотека", see() == .library)
        engine.preview(.ready)
        check("нет сохранённого входа: красный", see() == .signedOut)
        steam.hasSavedLogin = true
        check("Steam закрыт, вход сохранён: зелёный", see() == .saved)
        steam.isRunning = true
        check("Steam подключается: жёлтый", see() == .connecting && see(50) == .connecting)
        check("за минуту не подключился: красный", see(70) == .offline)
        steam.isSignedIn = true
        check("вошёл: зелёный", see(80) == .signedIn)
        var asked: [EngineStore.Action] = []
        engine.perform = { asked.append($0) }
        steam.runningFolder = "inside"
        _ = see(90)
        engine.signOut()
        check("во время игры выйти нельзя", !engine.canSignOut && !asked.contains(.signOut))
        steam = WindowsSteam.Status()
        _ = see(400)
        engine.showSteam(Settings())
        check("после «Войти» ждём Steam", asked.last == .showSteam && engine.connection == .connecting)
        steam.isRunning = true
        check("Steam открывается, окна входа ещё нет: жёлтый", see(405) == .connecting)
        steam.window = .shown
        check("Steam просит пароль: красный", see(410) == .signedOut)
        steam = WindowsSteam.Status()
        _ = see(900)
    }

    /// Экран запуска и итог игры от нажатия «Играть» до выхода.
    private static func checkLaunch(_ store: LibraryStore, _ game: Game, _ check: (String, Bool) -> Void) {
        let now = Date(), folders = [game.id: "INSIDE"], installed: [Int: InstallState] = [game.id: .installed]
        engine.perform = { _ in }
        engine.hideLaunch()
        engine.update(status: WindowsSteam.Status(), installs: installed, folders: folders, now: now)
        engine.play(game, games: store.games, settings: Settings())
        check("сначала открывается Steam", engine.launch?.stage == .steam && engine.isLaunching)
        engine.update(status: WindowsSteam.Status(), installs: installed, folders: folders, now: now + 200)
        check("долгий старт Steam не считается ошибкой", engine.launch?.stage == .steam)
        engine.update(status: signedIn(), installs: installed, folders: folders, now: now + 210)
        engine.update(status: signedIn(), installs: installed, folders: folders, now: now + 290)
        check("потом игра, время считается от входа", engine.launch?.stage == .game)
        engine.update(status: signedIn(playing: "inside"), installs: installed, folders: folders, now: now + 295)
        check("игра открылась", engine.launch?.stage == .running && engine.isPlaying && !engine.isLaunching)
        engine.hideLaunch()
        engine.update(status: signedIn(), installs: installed, folders: folders, now: now + 300)
        check("после падения экран возвращается с советом", engine.launch?.stage == .closedEarly)
        engine.play(game, games: store.games, settings: Settings())
        engine.update(status: signedIn(), installs: installed, folders: folders, now: Date() + 100)
        check("игра так и не открылась", engine.launch?.stage == .timedOut)
        engine.play(game, games: store.games, settings: Settings())
        engine.update(status: signedIn(), installs: [game.id: .downloading(0.1)], folders: folders)
        check("обновление игры убирает экран запуска", engine.launch == nil)
        engine.update(status: signedIn(), installs: installed, folders: folders)
        let history = engine.history
        history.add(game.id, seconds: 40, fps: 60)
        check("короткий запуск без итога", history.latest == nil && history.fps(of: game.id) == nil)
        history.add(game.id, seconds: 2560, fps: 58, slowShare: 0.01)
        check("итог игры: \(history.latest?.record.timeText ?? "")", history.latest?.record.mood == .smooth && history.latest?.record.timeText == "42 мин")
        check("дальше показываем настоящий FPS", speed.verdict(for: game, isNative: false, hasDirectX12: true, measured: history.fps(of: game.id)) == .measured(58))
        history.add(game.id, seconds: 5400, ended: Date() - 7200)
        check("игра без счёта кадров не стирает измерение", history.fps(of: game.id) == 58 && history.latest?.record.seconds == 2560)
        history.add(game.id, seconds: 600, fps: 55, slowShare: 0.2)
        check("рывки заметны и при хорошем среднем", history.latest?.record.mood == .hitches)
        check("папка игры для Mac", MacGames.folder(of: "/Users/a/Steam/steamapps/common/LIMBO/LIMBO.app") == "LIMBO" && MacGames.folder(of: "/Applications/Steam.app") == nil)
        history.latest = nil
    }

    /// Steam открылся, а войти негде: Basalt открывает его заново сам, но не бесконечно.
    private static func checkWindow(_ store: LibraryStore, _ game: Game, _ check: (String, Bool) -> Void) {
        let own = EngineStore(home: EngineHome(root: .temporaryDirectory.appending(path: "basalt-window-\(ProcessInfo.processInfo.processIdentifier)"))), now = Date()
        var asked: [EngineStore.Action] = [], steam = WindowsSteam.Status()
        own.perform = { asked.append($0) }
        own.preview(EngineStore.Phase.ready)
        func see(_ seconds: TimeInterval) { own.update(status: steam, installs: [game.id: .installed], folders: [game.id: "INSIDE"], now: now + seconds) }
        see(0)
        own.play(game, games: store.games, settings: Settings())
        steam.isRunning = true
        see(2)
        check("Steam обновляется: ждём, а не просим войти", own.state(of: game) == .opening && own.connection == .connecting && asked == [.play(game.id)])
        steam.window = .loading(since: now + 5)
        see(64)
        check("минуту даём ему самому", asked == [.play(game.id)] && own.connection == .connecting)
        see(65)
        see(67)
        check("окна нет: открываем заново один раз", asked == [.play(game.id), .restartSteam] && own.reopened == 1 && own.connection == .connecting)
        steam.window = .loading(since: now + 80)
        see(165)
        check("во второй раз ждём дольше", asked.count == 2 && own.connection == .connecting)
        see(170)
        steam.window = .loading(since: now + 180)
        see(600)
        check("после двух попыток решает человек", asked.filter { $0 == .restartSteam }.count == 2 && own.connection == .signedOut)
        steam.window = .shown
        see(601)
        check("окно появилось: пора войти", own.state(of: game) == .signIn && own.connection == .signedOut)
        (steam.isSignedIn, steam.hasSavedLogin) = (true, true)
        see(630)
        check("после входа запускается то, ради чего открывали", asked.last == .play(game.id) && asked.filter { $0 == .play(game.id) }.count == 2 && own.reopened == 0)
        see(632)
        check("и только один раз", asked.filter { $0 == .play(game.id) }.count == 2)
        // Пока Steam открывался ради установки, нажали ещё и «Войти».
        steam = WindowsSteam.Status()
        steam.hasSavedLogin = true
        own.update(status: steam, installs: [:], folders: [:], now: now + 700)
        asked = []
        own.install(game)
        own.signIn(for: game, Settings())
        (steam.isRunning, steam.isSignedIn) = (true, true)
        for second in [720.0, 727, 735] { own.update(status: steam, installs: [:], folders: [:], now: now + second) }
        check("установку просим один раз, даже если нажать «Войти»", asked == [.showSteam, .install(game.id)] && own.wanted == nil)
    }

    /// Очередь установки не мешает запуску другой игры, а старые отметки не возвращаются.
    private static func checkQueue(_ store: LibraryStore, _ game: Game, _ check: (String, Bool) -> Void) {
        let own = EngineStore(home: EngineHome(root: .temporaryDirectory.appending(path: "basalt-queue-\(ProcessInfo.processInfo.processIdentifier)"))), now = Date()
        guard let other = store.games.first(where: { $0.id == 48000 }) else { return }
        var asked: [EngineStore.Action] = []
        own.perform = { asked.append($0) }
        own.preview(EngineStore.Phase.ready)
        let installs: [Int: InstallState] = [other.id: .installed], folders = [other.id: "Limbo"]
        func see(_ second: TimeInterval, playing: String? = nil) { own.update(status: signedIn(playing: playing), installs: installs, folders: folders, now: now + second) }
        see(0)
        own.preview(wanted: game.id)
        own.play(other, games: store.games, settings: Settings())
        see(10)
        see(12, playing: "limbo")
        see(40, playing: "limbo")
        check("установка ждёт, пока идёт другая игра", !asked.contains(.install(game.id)) && own.launch?.stage != .timedOut && own.wanted == game.id)
        see(100)
        check("а потом продолжается", asked.last == .install(game.id))
        // Игра сразу закрылась, потом её открыли из окна Steam и играли час.
        see(200, playing: "limbo"); see(205)
        let early = own.state(of: other) == .closedEarly
        own.hideLaunch()
        see(300, playing: "limbo"); see(3900)
        check("прошлый быстрый конец не вспоминаем после часа игры", early && own.state(of: other) != .closedEarly && own.launch == nil)
        Notices.shared.follow([:], [:], now: .distantFuture)
        Notices.shared.expect(game.id, now: now)
        for minute in stride(from: 0.0, through: 3600, by: 60) { Notices.shared.follow([game.id: .downloading(0.1)], [game.id: .downloading(0.2)], now: now + minute); Notices.shared.follow([:], [:], now: now + minute + 1) }
        check("большая игра качается час: уведомление не забыто", Notices.shared.isWaiting)
        Notices.shared.follow([:], [:], now: .distantFuture)
    }

    /// Зависание, сбой и отчёт о них.
    private static func checkEnding(_ store: LibraryStore, _ game: Game, _ check: (String, Bool) -> Void) {
        let now = Date(), folders = [game.id: "INSIDE"], installed: [Int: InstallState] = [game.id: .installed]
        engine.perform = { _ in }
        engine.update(status: signedIn(playing: "inside"), installs: installed, folders: folders, now: now)
        for second in stride(from: 0.0, through: 20, by: 5) { engine.watch(frames: 900, isInFront: true, now: now + second) }
        check("картинка стоит: игра не отвечает", engine.isHung && GameStatus.of(game, store, engine, Settings()).title == tr("Игра не отвечает"))
        engine.keepWaiting()
        check("«Подождать» убирает вопрос", !engine.isHung)
        engine.update(status: signedIn(), installs: installed, folders: folders, now: now + 600)
        engine.gameEnded(game.id, codes: [0, 1], seconds: 600)
        check("обычный выход отчёта не просит", engine.trouble == nil)
        engine.gameEnded(game.id, codes: [0, -1_073_741_819], seconds: 600)
        check("после падения предлагаем отчёт", engine.trouble == EngineStore.Trouble(game: game.id, kind: .crashed, codes: [0, -1_073_741_819], seconds: 600))
        let text = ReportDialog.text(ReportDraft(game: game, kind: .crashed, codes: [-1_073_741_819], seconds: 600), "на заставке", engine, store, Settings())
        check("в отчёте есть игра, слова игрока и код ошибки", text.contains(game.name) && text.contains("на заставке") && text.contains("0xc0000005") && text.contains("crashed"))
        engine.play(game, games: store.games, settings: Settings())
        check("новый запуск убирает старый сбой", engine.trouble == nil)
        engine.hideLaunch()
        engine.update(status: signedIn(playing: "inside"), installs: installed, folders: folders, now: now + 610)
        engine.update(status: signedIn(), installs: installed, folders: folders, now: now + 900)
    }

    /// Путь до первой игры, оставленные игры, уведомления и большая картинка.
    private static func checkPath(_ store: LibraryStore, _ game: Game, _ check: (String, Bool) -> Void) {
        let now = Date()
        var asked: [EngineStore.Action] = [], told: [Int] = []
        engine.perform = { asked.append($0) }
        defer { engine.perform = { _ in }; Notices.shared.send = nil }
        Notices.shared.send = { told.append($0) }
        // Прошлые проверки уже просили ставить другие игры.
        Notices.shared.follow([:], [:], now: .distantFuture)
        Notices.shared.expect(game.id)
        check("очередь помнится после перезапуска", EngineStore(home: EngineHome(root: .temporaryDirectory.appending(path: "basalt-no-engine-\(ProcessInfo.processInfo.processIdentifier)"))).wanted == game.id)
        engine.preview(EngineStore.Phase.ready)
        var steam = WindowsSteam.Status()
        (steam.isRunning, steam.window) = (true, .shown)
        engine.update(status: steam, installs: [:], folders: [:], now: now)
        check("пока не вошёл, ждём и ничего не ставим", asked.isEmpty && engine.isExpecting && engine.state(of: game) == .signIn)
        engine.update(status: signedIn(), installs: [:], folders: [:], now: now + 10)
        check("сразу после входа даём Steam открыться", asked.isEmpty && engine.state(of: game) == .starting)
        engine.update(status: signedIn(), installs: [:], folders: [:], now: now + 16)
        engine.update(status: signedIn(), installs: [:], folders: [:], now: now + 18)
        check("потом установка начинается сама и один раз", asked == [.install(game.id)] && engine.wanted == nil && Notices.shared.isWaiting)
        engine.update(status: signedIn(), installs: [game.id: .downloading(0.5)], folders: [game.id: "INSIDE"], now: now + 30)
        check("пока качается, молчим", told.isEmpty)
        for _ in 0..<2 { engine.update(status: signedIn(), installs: [game.id: .installed], folders: [game.id: "INSIDE"], now: now + 60) }
        check("скачалась: одно уведомление", told == [game.id] && !Notices.shared.isWaiting)
        engine.update(status: signedIn(), installs: [game.id: .downloading(0.5)], folders: [game.id: "INSIDE"], now: now + 70)
        engine.update(status: signedIn(), installs: [game.id: .installed], folders: [game.id: "INSIDE"], now: now + 80)
        check("об обновлении не сообщаем", told == [game.id])
        Notices.shared.expect(1, now: now)
        Notices.shared.follow([:], [:], now: now + 700)
        check("передумал ставить: ждать перестаём", !Notices.shared.isWaiting)
        // Steam закрыт и сам не войдёт: сначала вход, потом установка.
        engine.update(status: signedIn(), installs: [:], folders: [:], now: now + 90)
        engine.update(status: WindowsSteam.Status(), installs: [:], folders: [:], now: now + 400)
        asked = []
        engine.install(game)
        check("без входа сначала открываем Steam", asked == [.showSteam] && engine.wanted == game.id)
        engine.update(status: signedIn(), installs: [:], folders: [:], now: now + 500)
        engine.update(status: signedIn(), installs: [:], folders: [:], now: now + 506)
        check("а игру просим после входа", asked == [.showSteam, .install(game.id)])
        engine.installWithSteam(game)
        engine.cancelInstallation()
        check("отменил загрузку Steam: игра больше не на очереди", engine.wanted == nil)
        Notices.shared.follow([:], [:], now: .distantFuture)
        // Steam удалён, игра осталась.
        engine.update(status: signedIn(), installs: [:], folders: [:], now: now + 900)
        engine.preview(EngineStore.Phase.missing)
        engine.update(status: WindowsSteam.Status(), installs: [:], folders: [:], now: now + 1500)
        engine.preview(kept: [game.id: .installed], sizes: [game.id: 4_700_000_000])
        check("оставленная игра видна в «Скачанных» и ждёт Steam", store.installed(engine).contains(game.id) && store.needsSteam(game, engine) && !store.canRemove(game, engine) && !Play.isReady(game, store, engine)
            && GameStatus.of(game, store, engine, Settings()).title == tr("Нужен Steam"))
        asked = []
        engine.installWithSteam(game)
        check("«Вернуть Steam» не ставит игру заново", asked == [.installEngine] && engine.wanted == nil)
        // Большая картинка.
        let all = Settings(), before = store.installs
        store.preview(installs: [:])
        check("из скачанного только оставленная: она и на главной", store.banner(all, engine) == game)
        engine.preview(kept: [:])
        let random = store.banner(all, engine)
        check("ничего не скачано: случайная, но на месте не меняется", random != nil && store.banner(all, engine) == random && random.map { store.runsNatively($0, engine) || $0.antiCheat != .blocking } == true)
        let played = store.visible(.played, sort: .recent, settings: all).filter { $0.platform == .mac }
        if played.count > 2 {
            store.preview(installs: [played[1].id: .installed, played[2].id: .installed])
            check("скачанное есть: последняя, в которую играл", store.banner(all, engine) == played[1])
            var chance = all
            chance.banner = .random
            check("«Случайная» выбирает из скачанных", [played[1], played[2]].contains(store.banner(chance, engine)))
            check("рядом с большой картинкой игра не повторяется", !store.games(for: .recent, settings: all, banner: played[1]).contains(played[1]))
        }
        if let fresh = store.games.first(where: { !$0.wasPlayed && $0.platform == .mac }) {
            store.preview(installs: [fresh.id: .installed])
            check("скачанную, но не начатую игру тоже предлагаем", store.banner(all, engine) == fresh)
        }
        store.preview(installs: before)
        engine.update(status: WindowsSteam.Status(), installs: [:], folders: [:], now: now + 1600)
    }

    /// Папки, кнопки Mac и Windows, история по дням, быстрый поиск.
    private static func checkFolders(_ window: NSWindow, _ store: LibraryStore, _ preferences: Preferences, _ navigator: Navigator, _ game: Game, _ check: (String, Bool) -> Void) async {
        func pause() async { try? await Task.sleep(for: .milliseconds(600)) }
        let all = store.visible(.all, sort: .name, settings: preferences.values)
        let mac = store.visible(.all, platform: .mac, sort: .name, settings: preferences.values), windows = store.visible(.all, platform: .windows, sort: .name, settings: preferences.values)
        check("Mac и Windows вместе дают всю библиотеку", !mac.isEmpty && !windows.isEmpty && mac.count + windows.count == all.count)

        let played = store.visible(.played, sort: .name, settings: preferences.values), days = HistoryDay.split(played)
        let order = days.flatMap(\.games).map { $0.lastPlayed ?? .distantPast }
        check("история идёт от последней игры к первой", order.count == played.count && order == order.sorted(by: >) && Set(days.map(\.id)).count == days.count)

        let settings = preferences.values
        let folder = Folder(name: "Проверка", symbol: "moon", games: [game.id])
        preferences.save(folder)
        await pause()
        await click(window, x: 115, y: 390)
        check("папка открывается из меню", navigator.screen == .folder(folder.id))
        check("в папке только её игры", store.visible(.all, folder: folder, sort: .name, settings: preferences.values).map(\.id) == [game.id])
        await click(window, x: 60, y: 352)
        await pause()
        check("раздел «Папки» сворачивается", !preferences.showsFolderList)
        await click(window, x: 60, y: 352)
        await pause()
        check("и раскрывается обратно", preferences.showsFolderList)
        await click(window, x: 208, y: 352)
        await pause()
        check("плюс создаёт папку", navigator.folder?.isNew == true)
        navigator.folder = nil
        preferences.remove(folder)
        navigator.forget(.folder(folder.id))
        await pause()
        check("после удаления папки открыты все игры", navigator.screen == .library(.all) && navigator.game == nil)
        preferences.showsFolders = false
        preferences.hiddenFilters = [.played]
        await pause()
        await click(window, x: 115, y: 300)
        check("историю и папки можно убрать из меню", navigator.screen == .library(.all))
        preferences.values = settings

        let narrow = CardGrid<EmptyView>.columns(100, 160, 20), usual = CardGrid<EmptyView>.columns(976, 160, 20)
        check("сетка: колонки по ширине окна", narrow.count == 1 && usual.count == 5 && abs(usual.width - 179.2) < 0.1 && CardGrid<EmptyView>.columns(600, 500, 20).count == 1)
        navigator.show(.home); navigator.show(.library(.all)); navigator.show(.library(.played)); navigator.show(.settings)
        check("картинки держат только соседние страницы", navigator.isNear(.settings) && navigator.isNear(.library(.played)) && !navigator.isNear(.home) && navigator.liveScreens.contains(.home))
        let sample = all.first { $0.name.lowercased().hasPrefix("dota") }
        if let sample {
            check("поиск находит по началу", QuickMatch.find("dot", in: all, installed: []).first?.id == sample.id)
            check("поиск понимает забытую раскладку", QuickMatch.find("вщеф", in: all, installed: []).first?.id == sample.id)
        }
        check("поиск понимает первые буквы слов", QuickMatch.score("Resident Evil Village", QuickMatch.variants("rev")) == 2 && QuickMatch.score("Resident Evil Village", QuickMatch.variants("zzz")) == nil)
        check("поиск не обрывается на семи играх", QuickMatch.find("a", in: all, installed: []).count > 7)
        check("пустой поиск показывает недавние", QuickMatch.find("", in: all, installed: []).map(\.id) == Array(store.visible(.played, sort: .recent, settings: preferences.values).prefix(7)).map(\.id))
        navigator.hide(game, preferences)
        await pause()
        check("скрытая игра пропадает отовсюду, плашка появляется", navigator.hidden == game && !store.visible(.all, sort: .name, settings: preferences.values).contains(game))
        for _ in 0..<60 where navigator.hidden != nil { try? await Task.sleep(for: .milliseconds(200)) }
        await pause()
        check("плашка уходит сама, игра остаётся скрытой", navigator.hidden == nil && preferences.hiddenGames.contains(game.id))
        navigator.hide(game, preferences)
        await pause()
        await click(window, x: 700, y: 760)
        check("щелчок по плашке не открывает игру под ней", navigator.hidden == game && navigator.game == nil)
        // Ровно середина кнопки: раньше эта линия не нажималась.
        await click(window, x: 945, y: 768)
        check("«Отменить» возвращает игру", navigator.hidden == nil && !preferences.hiddenGames.contains(game.id) && store.visible(.all, sort: .name, settings: preferences.values).contains(game))
        navigator.isSearching = true
        await pause()
        await click(window, x: 100, y: 700)
        check("щелчок мимо закрывает поиск", !navigator.isSearching)
        navigator.show(.library(.all))
        await pause()
        await click(window, x: 1090, y: 52)
        await pause()
        check("поле поиска открывает поиск по всем играм", navigator.isSearching)
        navigator.isSearching = true
        await pause()
        store.openURL = { _ in true }
        let first = QuickMatch.find("", in: all, installed: store.installed(engine)).first
        let starts = first.map { Play.isReady($0, store, engine) } ?? false
        await click(window, x: 640, y: 206)
        await pause()
        check("поиск выбирает игру", !navigator.isSearching && (starts || navigator.game?.id == first?.id))
        navigator.show(.home)
        await pause()
    }

    static var checksStores: URL? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--stores"), index + 1 < arguments.count else { return nil }
        return URL(filePath: arguments[index + 1])
    }

    /// «Магазины» от первого запуска до подключённого Steam.
    static func runStores(into folder: URL) {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let nothing = Steam(root: .temporaryDirectory.appending(path: "basalt-nothing")), name = "basalt-stores-\(ProcessInfo.processInfo.processIdentifier)"
            let nobody = LibraryStore(steam: nothing, engineSteam: nothing, defaults: UserDefaults(suiteName: name)!, findMacSteam: { false })
            let real = LibraryStore(), ready = LibraryStore(), preferences = freshPreferences()
            defer { UserDefaults.standard.removePersistentDomain(forName: name) }
            await nobody.start()
            real.findAccounts()
            ready.findAccounts()
            guard let account = ready.candidates.first else { exit(1) }
            await ready.connect(account)
            engine.perform = { _ in }
            let out = WindowsSteam.Status()
            @MainActor func shot(_ name: String, _ store: LibraryStore, _ phase: EngineStore.Phase, _ status: WindowsSteam.Status, _ screen: Screen = .stores, guided: Bool = true, size: NSSize = NSSize(width: 1100, height: 760)) async {
                engine.update(status: signedIn(), installs: [:], folders: [:])
                engine.preview(phase)
                engine.update(status: status, installs: [:], folders: [:])
                let navigator = Navigator()
                navigator.show(screen)
                navigator.isSettingUp = guided
                await shoot(name, folder, store, preferences, navigator, size: size)
            }
            let loading = EngineStore.Phase.installing(.download, DownloadProgress(received: 112_000_000, total: 265_819_790, speed: 6_700_000))
            for language in [AppLanguage.russian, .german] {
                preferences.language = language
                let tail = "-" + language.rawValue
                await shot("home" + tail, nobody, .missing, out, .home)
                await shot("missing" + tail, nobody, .missing, out)
                await shot("download" + tail, nobody, loading, out)
                await shot("paused" + tail, nobody, .paused(DownloadProgress(received: 93_000_000, total: 265_819_790)), out)
                await shot("signin" + tail, nobody, .ready, out)
                var waiting = WindowsSteam.Status()
                (waiting.isRunning, waiting.window) = (true, .shown)
                await shot("reopen" + tail, nobody, .ready, waiting)
                await shot("done" + tail, ready, .ready, signedIn())
                engine.preview(load: 1_130_000_000)
                await shot("connected" + tail, ready, .ready, signedIn(), guided: false)
                await shot("narrow" + tail, nobody, loading, out, size: NSSize(width: 960, height: 620))
            }
            preferences.language = .russian
            await shot("windows", nobody, .installing(.windows, nil), out)
            await shot("failed", nobody, .failed(tr("Что-то пошло не так. Попробуй ещё раз, а если не поможет, собери отчёт в настройках.")), out)
            await shot("collecting", nobody, .ready, signedIn())
            await shot("library-only", ready, .missing, out, guided: false)
            await shot("out", ready, .ready, out, guided: false)
            for language in [AppLanguage.russian, .german] {
                preferences.language = language
                engine.preview(EngineStore.Phase.ready)
                engine.update(status: signedIn(), installs: [:], folders: [:])
                engine.preview(weight: .init(program: 1_300_000_000, games: 7_300_000_000))
                let asks = Navigator()
                asks.show(.stores)
                asks.isRemovingStore = true
                await shoot("remove-\(language.rawValue)", folder, ready, preferences, asks, size: NSSize(width: 1100, height: 760))
            }
            preferences.language = .russian
            engine.preview(load: 1_130_000_000, isClosing: true)
            await shot("closing", ready, .ready, signedIn(), guided: false)
            engine.preview(load: nil)
            engine.preview(weight: .init(program: 1_300_000_000, games: 7_300_000_000), isRemoving: true)
            await shot("removing", ready, .ready, signedIn(), guided: false)
            engine.preview(weight: .init(program: 0, games: 7_300_000_000), keepsGames: true)
            await shot("kept", nobody, .missing, out)
            engine.preview(weight: nil)
            await shot("empty-library", nobody, .missing, out, .library(.all))
            await shot("empty-history", nobody, .missing, out, .library(.played))
            await shot("empty-history-account", ready, .ready, signedIn(), .library(.downloaded))
            engine.preview(EngineStore.Phase.missing)
            let page = Navigator()
            page.show(.settings)
            page.settingsTab = .general
            await shoot("settings-language", folder, ready, preferences, page)
            page.settingsTab = .games
            await shoot("settings-games", folder, ready, preferences, page)
            exit(0)
        }
        app.run()
    }

    static var signInFolder: [String]? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--signin"), index + 2 < arguments.count else { return nil }
        return Array(arguments[(index + 1)...])
    }

    /// Настоящий Steam в отдельной папке, от установки до окна входа: `--signin <папка> <библиотеки> [сколько секунд ждать окна]`.
    /// Проходит три раза: с нуля, снова с тем же Steam, а потом после удаления и возврата, как это делает человек.
    static func runSignIn(_ list: [String]) {
        NSApplication.shared.setActivationPolicy(.prohibited)
        Task {
            let home = EngineHome(root: URL(filePath: list[0])), started = Date()
            let store = EngineStore(home: home, support: URL(filePath: list[1]))
            if list.count > 2, let seconds = Double(list[2]) { store.windowPatience[0] = seconds }
            func time() -> Int { Int(-started.timeIntervalSinceNow) }
            func say(_ text: String) { print("\(time()) с:", text); fflush(stdout) }
            @MainActor func install() async -> Bool {
                store.installEngine()
                while true {
                    try? await Task.sleep(for: .milliseconds(500))
                    if store.phase == .ready { return true }
                    if case .failed(let text) = store.phase { say("ОШИБКА \(text)"); return false }
                }
            }
            @MainActor func signIn(_ name: String) async -> Bool {
                let from = Date()
                store.showSteam(Settings())
                var last = "", most = 0
                while -from.timeIntervalSinceNow < 420 {
                    try? await Task.sleep(for: .seconds(2))
                    await store.refresh()
                    most = max(most, store.reopened)
                    let now = "\(store.connection), Steam \(store.steam.isRunning ? "открыт" : "закрыт"), окно \(store.steam.window), открыт заново \(store.reopened)"
                    if now != last { say("  " + now); last = now }
                    guard store.steam.isRunning, store.steam.window == .shown else { continue }
                    // Окно могло пропасть вместе с перезапуском браузера: смотрим, держится ли оно.
                    try? await Task.sleep(for: .seconds(12))
                    await store.refresh()
                    if store.steam.window == .shown, store.connection == .signedOut {
                        say("OK     \(name): окно входа через \(Int(-from.timeIntervalSinceNow) - 12) с, открывали заново: \(most)")
                        return true
                    }
                }
                say("ОШИБКА \(name): окна входа нет")
                return false
            }
            @MainActor func quit() async {
                store.quitSteam()
                while store.isClosingSteam || store.steam.isRunning { try? await Task.sleep(for: .seconds(1)); await store.refresh() }
            }
            let isShort = store.phase == .ready
            var isFine = isShort ? true : await install()
            say(isShort ? "уже стоит, проверяю только повторное открытие" : "поставлен с нуля")
            isFine = await signIn("первый запуск") && isFine
            let isSeen = WindowsSteam(home: home).hasWindowOnScreen()
            say("\(isSeen ? "OK    " : "ОШИБКА") окно видно и на самом экране")
            isFine = isFine && isSeen
            await quit()
            if isShort { say(isFine ? "OK     всё прошло" : "ОШИБКА не всё прошло"); exit(isFine ? 0 : 1) }
            isFine = await signIn("второй запуск") && isFine
            await quit()
            // Файлы загрузки уходят вместе со Steam. Держим копию, чтобы не качать их ещё раз.
            let downloads = home.root.appending(path: "Downloads"), copy = URL(filePath: list[0] + "-downloads")
            try? FileManager.default.copyItem(at: downloads, to: copy)
            store.removeSteam(withGames: false)
            while store.isRemovingSteam { try? await Task.sleep(for: .milliseconds(500)) }
            try? FileManager.default.moveItem(at: copy, to: downloads)
            isFine = await install() && isFine
            say("удалён и поставлен снова")
            isFine = await signIn("после возврата") && isFine
            await quit()
            say(isFine ? "OK     всё прошло" : "ОШИБКА не всё прошло")
            exit(isFine ? 0 : 1)
        }
        NSApplication.shared.run()
    }

    static var checksPath: URL? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--path"), index + 1 < arguments.count else { return nil }
        return URL(filePath: arguments[index + 1])
    }

    /// Путь до первой игры и всё, что может с ней случиться.
    static func runPath(into folder: URL) {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let store = LibraryStore(), preferences = freshPreferences()
            store.findAccounts()
            guard let account = store.candidates.first else { exit(1) }
            await store.connect(account)
            guard let game = store.games.first(where: { $0.id == 304430 }), let twelve = store.games.first(where: { $0.id == 1196590 }) else { exit(1) }
            engine.perform = { _ in }
            preferences.tilt = 0
            let size = NSSize(width: 1100, height: 760), folders = [game.id: "INSIDE"]
            @MainActor func page(_ game: Game) -> Navigator { let n = Navigator(); n.open(game); return n }
            @MainActor func list(_ screen: Screen) -> Navigator { let n = Navigator(); n.show(screen); return n }
            store.preview(installs: [:])
            for language in [AppLanguage.russian, .english, .german] {
                preferences.language = language
                let tail = "-" + language.rawValue
                @MainActor func shot(_ name: String, _ navigator: Navigator) async { await shoot(name + tail, folder, store, preferences, navigator, size: size) }
                engine.update(status: signedIn(), installs: [:], folders: [:])
                engine.preview(EngineStore.Phase.missing)
                engine.update(status: WindowsSteam.Status(), installs: [:], folders: [:])
                await shot("1-missing", page(game))
                await shot("1-twelve", page(twelve))
                await shot("1-home", Navigator())
                engine.preview(wanted: game.id)
                engine.preview(EngineStore.Phase.installing(.download, DownloadProgress(received: 112_000_000, total: 265_819_790, speed: 6_700_000)))
                await shot("2-installing", page(game))
                let stores = list(.stores)
                stores.isSettingUp = true
                await shot("2-stores", stores)
                engine.preview(EngineStore.Phase.ready)
                var steam = WindowsSteam.Status()
                steam.isRunning = true
                engine.update(status: steam, installs: [:], folders: [:])
                await shot("3-opening", page(game))
                await shot("3-stores", stores)
                steam.window = .shown
                engine.update(status: steam, installs: [:], folders: [:])
                await shot("3-signin", page(game))
                engine.preview(wanted: nil)
                engine.preview(EngineStore.Phase.missing)
                engine.preview(kept: [game.id: .installed], sizes: [game.id: 4_700_000_000])
                await shot("4-kept", page(game))
                await shot("4-kept-list", list(.library(.downloaded)))
                await shot("4-kept-home", Navigator())
                engine.preview(EngineStore.Phase.ready)
                engine.update(status: signedIn(playing: "inside"), installs: [game.id: .installed], folders: folders, sizes: [game.id: 4_700_000_000])
                await shot("5-running", page(game))
                let ending = page(game)
                ending.ending = game
                await shot("5-ending", ending)
                engine.preview(trouble: nil, isHung: true)
                await shot("6-hung", list(.library(.all)))
                engine.update(status: signedIn(), installs: [game.id: .installed], folders: folders, now: Date() + 600)
                engine.preview(trouble: .init(game: game.id, kind: .crashed, codes: [-1_073_741_819], seconds: 600))
                await shot("6-crashed", Navigator())
                engine.preview(trouble: nil)
                let report = page(game)
                report.report = ReportDraft(game: game, kind: .crashed)
                await shot("7-report", report)
                engine.preview(EngineStore.Launch(game: game, stage: .closedEarly))
                await shot("7-closed", Navigator())
                engine.preview(EngineStore.Launch?.none)
                let options = page(game)
                options.options = game
                await shot("7-options", options)
                for width in [CardSize.small, .large] {
                    preferences.cardWidth = width.value
                    await shot("8-cards-\(width)", list(.library(.all)))
                }
                preferences.cardWidth = CardSize.medium.value
                for tab in [SettingsTab.general, .look, .games] {
                    let settings = list(.settings)
                    settings.settingsTab = tab
                    await shoot("9-\(tab.rawValue)\(tail)", folder, store, preferences, settings, size: NSSize(width: 1100, height: 900))
                }
            }
            exit(0)
        }
        app.run()
    }

    static var checksLiveLoads: Bool { CommandLine.arguments.contains("--live-loads") }

    /// Настоящая загрузка в Steam от Basalt: проценты каждые две секунды, а посередине пауза и продолжение. Только смотрит и просит Steam.
    static func runLiveLoads() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        Task {
            let store = LibraryStore(), engine = EngineStore(), start = Date()
            await engine.refresh()
            var last: Loads.Item?, lines: [String] = [], isSteady = true, paused = 0.0, resumed = 0.0
            for step in 0..<(CommandLine.arguments.contains("--watch") ? 30 : 24) {
                _ = await store.followLoads(engine)
                let item = Loads.shared.items.first
                if let part = item?.part, let old = last?.part, item?.id == last?.id, part < old { isSteady = false }
                print(String(format: "%3.0f с", -start.timeIntervalSinceNow), item.map { "\($0.id) \($0.shortText(others: 0)) | \($0.longText)" } ?? "нет загрузок", Loads.shared.asked.map { $0 ? "| просим продолжить" : "| просим паузу" } ?? "")
                fflush(stdout)
                if step == 7, !CommandLine.arguments.contains("--watch") { engine.enableDownloads(false); paused = -start.timeIntervalSinceNow }
                if step == 12, !CommandLine.arguments.contains("--watch") { engine.enableDownloads(true); resumed = -start.timeIntervalSinceNow }
                if step > 7, paused > 0, item?.stage == .paused { lines.append(String(format: "пауза через %.0f с", -start.timeIntervalSinceNow - paused)); paused = 0 }
                if step > 12, resumed > 0, item?.stage == .downloading { lines.append(String(format: "продолжение через %.0f с", -start.timeIntervalSinceNow - resumed)); resumed = 0 }
                last = item
                try? await Task.sleep(for: .seconds(2))
            }
            print(lines.joined(separator: ", "), isSteady ? "| назад проценты не шли" : "| ОШИБКА: проценты шли назад")
            exit(0)
        }
        NSApplication.shared.run()
    }

    static var loadsFolder: URL? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--loads"), index + 1 < arguments.count else { return nil }
        return URL(filePath: arguments[index + 1])
    }

    /// Загрузки в меню и в «Скачанных» во всех состояниях.
    static func runLoads(into folder: URL) {
        NSApplication.shared.setActivationPolicy(.prohibited)
        Task {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let store = LibraryStore(), preferences = freshPreferences(), size = NSSize(width: 1100, height: 760)
            store.findAccounts()
            guard let account = store.candidates.first else { exit(1) }
            await store.connect(account)
            store.preview(installs: [:])
            preferences.tilt = 0
            engine.perform = { _ in }
            engine.preview(.ready)
            engine.update(status: signedIn(), installs: [12120: .downloading(0.28), 48000: .downloading(nil), 223710: .installed, 489360: .installed], folders: [223710: "Cry of Fear", 489360: "CASE Animatronics"], sizes: [223710: 4_695_601_334, 489360: 1_403_128_378])
            let main = Loads.Item(id: 12120, place: .windows, stage: .downloading, received: 1_182_513_888, total: 4_136_302_096, speed: 6_500_000)
            func with(_ stage: Loads.Stage, _ received: Int64? = nil, total: Int64? = nil) -> Loads.Item { var item = main; (item.stage, item.speed) = (stage, stage == .downloading ? main.speed : nil); if let received { item.received = received }; if let total { item.total = total }; return item }
            let second = Loads.Item(id: 48000, place: .windows, stage: .queued, received: 0, total: 103_683_209)
            for language in [AppLanguage.russian, .english, .german] {
                preferences.language = language
                for (name, items) in [("going", [main]), ("two", [main, second]), ("paused", [with(.paused)]), ("starving", [{ var item = main; item.isStarving = true; return item }()]), ("preparing", [with(.preparing, 0, total: 0)]), ("installing", [with(.installing, 4_136_302_096)]), ("done", [with(.done, 4_136_302_096)])] where language == .russian || ["two", "paused", "starving"].contains(name) {
                    Loads.shared.preview(items)
                    let page = Navigator()
                    page.show(.library(.downloaded))
                    await shoot("\(name)-\(language.rawValue)", folder, store, preferences, page, size: size)
                }
            }
            preferences.language = .russian
            Loads.shared.preview([main])
            await shoot("home", folder, store, preferences, Navigator(), size: size)
            let page = Navigator()
            if let game = store.games.first(where: { $0.id == 12120 }) { page.open(game) }
            await shoot("page", folder, store, preferences, page, size: size)
            preferences.isSidebarCompact = true
            await shoot("compact", folder, store, preferences, Navigator(), size: size)
            preferences.isSidebarCompact = false
            engine.update(status: WindowsSteam.Status(), installs: engine.installs, folders: [:], sizes: engine.sizes)
            Loads.shared.preview([with(.paused)])
            let closed = Navigator()
            closed.show(.library(.downloaded))
            await shoot("closed", folder, store, preferences, closed, size: size)
            await shoot("narrow", folder, store, preferences, closed, size: NSSize(width: 960, height: 620))
            exit(0)
        }
        NSApplication.shared.run()
    }

    /// Настройки прошлых проверок: каждая заводит свой файл, и они копились в папке настроек macOS.
    static func sweep() {
        let folder = URL.libraryDirectory.appending(path: "Preferences")
        for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] where file.lastPathComponent.hasPrefix("app.basalt.checks.") {
            let changed = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .now
            // Соседняя проверка может ещё идти.
            if changed.timeIntervalSinceNow < -600 { try? FileManager.default.removeItem(at: file) }
        }
    }

    static var checksPause: Bool { CommandLine.arguments.contains("--pause") }

    /// Пауза на настоящей загрузке, но во временной папке. Качает несколько мегабайт.
    static func runPause() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        Task {
            let home = EngineHome(root: .temporaryDirectory.appending(path: "basalt-pause-\(ProcessInfo.processInfo.processIdentifier)"))
            var failures = 0
            func check(_ name: String, _ passed: Bool) { print(passed ? "OK    " : "ОШИБКА", name); failures += passed ? 0 : 1 }
            @MainActor func received(_ store: EngineStore) -> Int64? {
                switch store.phase {
                case .installing(.download, let progress): progress?.received
                case .paused(let progress): progress.received
                default: nil
                }
            }
            @MainActor func wait(_ condition: () -> Bool) async { for _ in 0..<200 where !condition() { try? await Task.sleep(for: .milliseconds(100)) } }
            @MainActor func isPaused(_ store: EngineStore) -> Bool { if case .paused = store.phase { true } else { false } }
            let store = EngineStore(home: home)
            store.installEngine()
            await wait { (received(store) ?? 0) > 2_000_000 }
            store.pauseInstallation()
            await wait { isPaused(store) }
            let stopped = received(store) ?? 0
            try? await Task.sleep(for: .seconds(1))
            check("пауза держит место: \(stopped / 1_000_000) МБ", isPaused(store) && stopped > 2_000_000 && received(store) == stopped)
            // Basalt закрыли и открыли снова.
            let again = EngineStore(home: home)
            check("после перезапуска предлагаем продолжить", again.phase == .paused(DownloadProgress(received: stopped, total: EngineInstaller.downloadSize)))
            again.installEngine()
            await wait { (received(again) ?? 0) > stopped + 1_000_000 }
            check("продолжили с того же места", (received(again) ?? 0) > stopped)
            again.cancelInstallation()
            await wait { again.phase == .missing }
            check("отмена убирает скачанное", again.phase == .missing && EngineStore(home: home).phase == .missing)
            try? FileManager.default.removeItem(at: home.root)
            exit(failures == 0 ? 0 : 1)
        }
        NSApplication.shared.run()
    }

    static var checksMemory: Bool { CommandLine.arguments.contains("--memory") }

    private static let keeper = ArtKeeper()

    /// Память при обычном просмотре: главная, вся библиотека до конца, остальные страницы и назад.
    static func runMemory() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task {
            let store = LibraryStore(), preferences = freshPreferences(), navigator = Navigator()
            store.findAccounts()
            guard let account = store.candidates.first else { exit(1) }
            await store.connect(account)
            engine.perform = { _ in }
            engine.preview(.ready)
            let window = makeWindow(store, preferences, navigator)
            @MainActor func scrolls(_ view: NSView) -> [NSScrollView] { if let own = view as? NSScrollView { return [own] }; return view.subviews.flatMap(scrolls) }
            @MainActor func note(_ name: String) async {
                try? await Task.sleep(for: .seconds(1.2))
                print(name, ArtKeeper.footprint, "МБ")
                fflush(stdout)
            }
            await note("главная:")
            navigator.show(.library(.all))
            await note("все игры:")
            for step in 1...24 {
                for scroll in scrolls(window.contentView!) where (scroll.documentView?.frame.height ?? 0) > 3000 {
                    let height = scroll.documentView!.frame.height - scroll.contentView.bounds.height
                    scroll.contentView.scroll(to: NSPoint(x: 0, y: height * CGFloat(step) / 24))
                    scroll.reflectScrolledClipView(scroll.contentView)
                    if step == 1 { print("  прокрутка на", Int(height)) }
                }
                try? await Task.sleep(for: .milliseconds(350))
            }
            await note("библиотека до конца:")
            for screen in [Screen.library(.favorites), .library(.played), .settings, .home] { navigator.show(screen); await note("\(screen):") }
            for _ in 0..<3 { navigator.goBack(); try? await Task.sleep(for: .milliseconds(500)) }
            await note("три раза назад:")
            keeper.update(isVisible: false, after: .zero)
            await note("окна не видно:")
            keeper.update(isVisible: true)
            await note("окно снова видно:")
            exit(0)
        }
        app.run()
    }

    private static func sampleFacts(_ fps: Int) -> PlayFacts {
        PlayFacts(FrameTrace(text: (4...13).map { "\($0 * 10)\t\(fps * 10)\t10000\t20\t90\t30\t25\t900\t1000\t1\t0\t0\t97" }.joined(separator: "\n")))!
    }

    static var checksMenu: URL? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--menu"), index + 1 < arguments.count else { return nil }
        return URL(filePath: arguments[index + 1])
    }

    /// Меню с папками, страница папки, история и поиск на трёх языках.
    static func runMenu(into folder: URL) {
        // --menu <папка> [языки и экраны]: разные языки можно снимать одновременно.
        let only = CommandLine.arguments.drop { $0 != "--menu" }.dropFirst(2)
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let store = LibraryStore(), preferences = freshPreferences()
            store.findAccounts()
            guard let account = store.candidates.first else { exit(1) }
            await store.connect(account)
            engine.perform = { _ in }
            engine.preview(.ready)
            engine.update(status: signedIn(), installs: [48000: .installed], folders: [48000: "Limbo"], sizes: [48000: 103_683_209])
            preferences.tilt = 0
            let all = AppLanguage.allCases.map(\.rawValue), languages = only.filter(all.contains), names = only.filter { !all.contains($0) }
            // Игра на движке GoldSrc, чтобы были видны подсказки.
            let fake = EngineHome(root: .temporaryDirectory.appending(path: "basalt-no-engine-\(ProcessInfo.processInfo.processIdentifier)")).gameFolder("Shot")
            try? FileManager.default.createDirectory(at: fake, withIntermediateDirectories: true)
            for file in ["hw.dll", "sw.dll"] { try? Data().write(to: fake.appending(path: file)) }
            let games = store.visible(.all, sort: .playtime, settings: preferences.values).map(\.id)
            let horror = Folder(name: "Хорроры", symbol: "moon", games: Array(games.prefix(9))), empty = Folder(name: "С друзьями", symbol: "person.2")
            preferences.folders = [horror, empty]
            preferences.favorites = Set(games.prefix(3))
            for language in [AppLanguage.russian, .english, .german] where languages.isEmpty || languages.contains(language.rawValue) {
                preferences.language = language
                let screens: [(String, (Navigator) -> Void)] = [
                    ("home", { _ in }), ("all", { $0.show(.library(.all)) }), ("history", { $0.show(.library(.played)) }), ("folder", { $0.show(.folder(horror.id)) }),
                    ("empty", { $0.show(.folder(empty.id)) }), ("editor", { $0.show(.library(.all)); $0.folder = FolderDraft(folder: horror, isNew: false) }),
                    ("hidden", { $0.show(.library(.all)); if let game = store.games.first(where: { $0.id == 48000 }) { $0.hide(game, preferences) } }),
                    ("restore", { preferences.hiddenGames = [48000, 570]; $0.show(.settings); $0.settingsTab = .games }),
                    ("options", { if let game = store.games.first(where: { $0.id == 48000 }) { preferences.launchArguments[48000] = "-windowed"; engine.update(status: signedIn(), installs: [48000: .installed], folders: [48000: "Shot"], sizes: [48000: 103_683_209]); $0.options = game } }),
                    ("diagnostics", { $0.options = nil; preferences.extendedDiagnostics = true; $0.show(.settings); $0.settingsTab = .general }),
                    ("records", { navigator in
                        let sample = Diagnostics(file: .temporaryDirectory.appending(path: "basalt-shot-\(ProcessInfo.processInfo.processIdentifier).json"))
                        sample.set(.extended)
                        sample.failed("Steam", "не запускается", "NSPOSIXErrorDomain 2") // журнал
                        sample.ended(48000, "crashed", seconds: 240, codes: [3])
                        Diagnostics.shared.preview(sample.records)
                        sample.set(.off)
                        navigator.isShowingDiagnostics = true
                    }),
                    ("memory", { navigator in
                        guard let game = store.games.first(where: { $0.id == 242760 }) ?? store.games.first else { return }
                        func app(_ id: pid_t, _ name: String, _ path: String, _ size: Int64) -> OpenProgram { OpenProgram(id: id, name: name, path: path, memory: size << 20) }
                        engine.memoryNow = { MemoryNow(free: 2200 << 20, programs: [app(2, "Safari", "/Applications/Safari.app", 2064), app(3, "Music", "/System/Applications/Music.app", 638), app(4, "Mail", "/System/Applications/Mail.app", 412)]) }
                        (engine.appetites, engine.closeProgram) = (Appetites([game.id: 5467]), { _ in })
                        engine.perform = { _ in }
                        navigator.show(.library(.all))
                        engine.play(game, games: store.games, settings: Settings())
                    }),
                    ("runs", { navigator in
                        guard let game = store.games.first(where: { $0.id == 489360 }), let facts = PlayFacts(FrameTrace(text: (4...13).map { "\($0 * 10)\t400\t10000\t20\t90\t30\t25\t900\t1000\t1\t0\t0\t97" }.joined(separator: "\n"))) else { return }
                        engine.update(status: signedIn(), installs: [489360: .installed], folders: [489360: "CASE Animatronics"], sizes: [489360: 1_403_128_378])
                        for (ago, seconds, fps, slow) in [(260_000.0, 1900, 38, 0.02), (90_000, 2520, 47, 0.09), (4000, 4300, 57, 0.01)] { engine.history.add(489360, seconds: seconds, fps: fps, slowShare: slow, note: .advice(.smaller, facts), ended: Date() - ago) }
                        engine.history.latest = nil
                        navigator.open(game)
                    }),
                    ("plain", { navigator in
                        guard let game = store.games.first(where: { $0.id == 48000 }) else { return }
                        preferences.launchArguments[48000] = nil
                        engine.update(status: signedIn(), installs: [48000: .installed], folders: [48000: "Shot"], sizes: [48000: 103_683_209])
                        navigator.options = game
                    }),
                    ("removing", { navigator in navigator.show(.library(.all)); navigator.removing = store.games.first { $0.id == 48000 } }),
                    ("advice", { _ in engine.history.latest = .init(game: 48000, record: .init(fps: 38, seconds: 2560, ended: Date()), note: .advice(.smaller, sampleFacts(38))) }),
                    ("memory", { _ in engine.history.latest = .init(game: 48000, record: .init(fps: 31, slowShare: 0.1, seconds: 2560, ended: Date()), note: .advice(.memory, sampleFacts(31))) }),
                    ("useless", { _ in engine.history.latest = .init(game: 48000, record: .init(fps: 39, seconds: 2560, ended: Date()), note: .useless(.init(advice: .smaller, before: sampleFacts(38), size: .full, limit: nil), now: sampleFacts(39))) }),
                    ("search", { engine.history.latest = nil; $0.options = nil; preferences.hiddenGames = []; $0.isSearching = true }), ("page", { if let game = store.games.first(where: { $0.id == 48000 }) { $0.open(game) } }),
                ]
                for (name, prepare) in screens where names.isEmpty || names.contains(name) {
                    let navigator = Navigator()
                    prepare(navigator)
                    await shoot("\(name)-\(language.rawValue)", folder, store, preferences, navigator, size: NSSize(width: 1100, height: name == "restore" || name == "diagnostics" ? 1500 : name == "runs" ? 900 : 760))
                    if name == "options" { await shoot("small-\(language.rawValue)", folder, store, preferences, navigator, size: NSSize(width: 960, height: 620)) }
                }
            }
            preferences.language = .russian
            preferences.isSidebarCompact = true
            let compact = Navigator()
            compact.show(.folder(horror.id))
            await shoot("compact", folder, store, preferences, compact, size: NSSize(width: 1100, height: 760))
            exit(0)
        }
        app.run()
    }

    private static func checkLook(_ check: (String, Bool) -> Void) {
        var settings = Settings()
        settings.cornerRadius = 15.87
        check("старые числа попадают в ближайший вариант", Corners.nearest(to: settings.cornerRadius) == .soft && Density.nearest(to: 10) == .tight && CardSize.nearest(to: 240) == .large)
        settings.hasRainbow = false
        settings.motion = .vivid
        Preset.neon.apply(to: &settings)
        check("перелив выключается отдельно, стили его не возвращают", !HoloStyle(settings: settings).hasRainbow && HoloStyle(settings: settings).strength > 0 && (try? JSONEncoder().encode(settings)).flatMap(Settings.decode)?.hasRainbow == false)
        settings.motion = .off
        check("анимация меняется целиком", settings.tilt == 0 && !settings.glows && settings.effects == .off)
        let before = settings
        var isNew = true, isCareful = true
        for _ in 0..<20 {
            let last = settings
            Preset.surprise(&settings)
            isNew = isNew && settings.theme != last.theme && settings.accent != last.accent
            isCareful = isCareful && settings.favorites == before.favorites && settings.cardWidth == before.cardWidth && settings.homeSections == before.homeSections
        }
        check("«Удиви меня» каждый раз меняет цвета, но не трогает игры и карточки", isNew && isCareful)
        func fill(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> CGImage {
            let context = CGContext(data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            context.setFillColor(CGColor(srgbRed: red, green: green, blue: blue, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
            return context.makeImage()!
        }
        let green = GameTint.main(of: fill(0.1, 0.5, 0.15))
        check("цвет игры зелёный и яркий", green.map { $0.green > 0.9 && $0.green > $0.red * 1.5 && $0.prefersBlackText } == true)
        check("у серого арта цвета нет", GameTint.main(of: fill(0.5, 0.5, 0.5)) == nil)
    }

    /// Отдельное хранилище, чтобы проверки не трогали настройки пользователя.
    private static func freshPreferences() -> Preferences {
        let suite = "app.basalt.checks.\(ProcessInfo.processInfo.processIdentifier)"
        UserDefaults().removePersistentDomain(forName: suite)
        let preferences = Preferences(defaults: UserDefaults(suiteName: suite)!)
        preferences.language = .russian
        return preferences
    }

    private static func checkStorage(_ check: (String, Bool) -> Void) {
        let suite = "app.basalt.checks.storage"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defaults.set("cyan", forKey: "accent")
        defaults.set("soft", forKey: "effects")
        defaults.set(171.5, forKey: "cardWidth")
        defaults.set([10, 20], forKey: "hiddenGames")
        let old = Preferences(defaults: defaults)
        check("старые настройки переносятся", old.accent == .cyan && old.effects == .soft && old.cardWidth == 171.5 && old.hiddenGames == [10, 20])
        check("старые пользователи остаются на русском", partialLanguage(#"{"theme":"plum"}"#) == .russian && partialLanguage(#"{"language":"german"}"#) == .german && partialLanguage(nil) == .system)
        // Как при первом запуске новой версии: старые настройки без языка, дважды созданный Preferences, потом правка.
        defaults.set(Data(#"{"theme":"plum"}"#.utf8), forKey: "settings")
        Preferences(defaults: defaults).saveMenuLanguage()
        let updated = Preferences(defaults: defaults)
        updated.tilt = 5
        check("после обновления язык и меню остаются русскими", Preferences(defaults: defaults).language == .russian && defaults.stringArray(forKey: "AppleLanguages") == ["ru"])
        updated.language = .system
        check("«Как в системе» возвращает меню системе", defaults.persistentDomain(forName: suite)?["AppleLanguages"] == nil && Preferences(defaults: defaults).language == .system)
        old.language = .german
        old.theme = .plum
        old.customAccent = RGB(0.1, 0.2, 0.3)
        old.homeSections = [.mostPlayed, .recent]
        old.hiddenFilters = [.played]
        let horror = Folder(name: "Хорроры", symbol: "moon", games: [570])
        old.save(horror)
        old.toggleFavorite(570)
        check("настройки сохраняются", Preferences(defaults: defaults).values == old.values)
        defaults.set(Data(#"{"theme":"нет такой","accent":"rose","tilt":7}"#.utf8), forKey: "settings")
        let partial = Preferences(defaults: defaults)
        check("испорченное значение не стирает остальные", partial.theme == .basalt && partial.accent == .rose && partial.tilt == 7)
        defaults.set(Data(#"{"hiddenFilters":["windows","mac","played"],"tilt":7}"#.utf8), forKey: "settings")
        let menu = Preferences(defaults: defaults)
        check("старые разделы Mac и Windows не ломают меню", menu.hiddenFilters == [.played] && menu.tilt == 7 && menu.showsFolders)
        check("история по умолчанию в меню и на главной", !Settings().hiddenFilters.contains(.played) && Settings().homeSections.contains(.recent))
        old.add(10, to: horror.id); old.add(10, to: horror.id); old.toggle(570, in: horror.id)
        check("игра в папке не повторяется", old.folder(horror.id)?.games == [10])
        let second = Folder(name: "Вторая")
        old.save(second); old.move(second, by: -1); old.move(second, by: -1)
        check("папки меняются местами", old.folders.map(\.id) == [second.id, horror.id])
        old.remove(second)
        check("папка удаляется", old.folders.map(\.id) == [horror.id])
        old.reset()
        check("сброс оставляет папки", old.folders.map(\.id) == [horror.id])
        check("сброс оставляет избранное и скрытые", old.theme == .basalt && old.favorites == [570] && old.hiddenGames == [10, 20] && old.language == .german)
        check("язык системы", AppLanguage.system.resolved(preferred: ["uk-DE", "de-DE", "en-US"]) == .german && AppLanguage.system.resolved(preferred: ["fr-FR"]) == .english)
        if let icon = NSImage(systemSymbolName: "photo", accessibilityDescription: nil)?.tiffRepresentation {
            let source = URL.temporaryDirectory.appending(path: "basalt-check-\(UUID().uuidString).tiff")
            try? icon.write(to: source)
            try? old.setWallpaper(from: source)
            try? FileManager.default.removeItem(at: source)
            let copy = old.wallpaperURL
            check("своя картинка копируется", old.backdrop == .wallpaper && copy.map { FileManager.default.fileExists(atPath: $0.path) } == true)
            old.reset()
            check("сброс удаляет копию картинки", old.wallpaper == nil && copy.map { FileManager.default.fileExists(atPath: $0.path) } == false)
        }
        var styled = old.values
        Preset.neon.apply(to: &styled)
        check("стиль не трогает избранное", styled.theme == .oled && styled.favorites == [570])
    }

    private static func partialLanguage(_ saved: String?) -> AppLanguage {
        let suite = "app.basalt.checks.language"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        if let saved { defaults.set(Data(saved.utf8), forKey: "settings") }
        defer { defaults.removePersistentDomain(forName: suite) }
        return Preferences(defaults: defaults).values.language
    }

    private static func checkLanguages(_ check: (String, Bool) -> Void) {
        let texts: [(AppLanguage, String, String, String)] = [
            (.russian, "Удалить «A{1}B»?", "1,4 ГБ", "7 мин"), (.english, "Delete “A{1}B”?", "1.4 GB", "7 min"), (.german, "„A{1}B“ löschen?", "1,4 GB", "7 Min."),
        ]
        for (language, question, size, time) in texts {
            Translator.shared.use(language)
            check("\(language.title): подстановки и числа", tr("Удалить «\("A{1}B")»?") == question && Int64(1_403_128_378).shortSizeText == size && tr("\(7) мин") == time)
        }
        Translator.shared.use(.russian)
        check("у каждого шага установки есть перевод", EngineStep.allCases.allSatisfy { Translations.table[$0.rawValue] != nil } && Translations.table.count > 280)
    }

    /// Загрузка требований без настоящего магазина.
    private static func checkSpeed(_ store: LibraryStore, _ check: (String, Bool) -> Void) async {
        let file = URL.temporaryDirectory.appending(path: "basalt-check-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        var asked: [Int] = []
        let speed = SpeedStore(file: file, pause: .milliseconds(1))
        speed.fetch = { asked.append($0); return Requirements(recommended: $0 == 3 ? nil : "GTX 660 Ti") }
        if let page = store.games.first(where: { $0.id == 304430 }) { speed.open(page) }
        await speed.load([1, 2, 3, 304430])
        check("открытая игра спрашивается первой", asked == [304430, 1, 2, 3])
        check("нет требований: нет и оценки", speed.entries[3] != nil && speed.entries[3]?.need == nil && speed.entries[1]?.need != nil)
        let again = SpeedStore(file: file, pause: .milliseconds(1))
        again.fetch = { asked.append($0); return Requirements() }
        await again.load([1, 2, 3, 304430])
        check("требования хранятся и не спрашиваются дважды", asked.count == 4 && again.entries == speed.entries)
        var attempts = 0
        again.fetch = { _ in attempts += 1; throw Requirements.Failure.unavailable }
        await again.load([7, 8])
        check("без сети попытки прекращаются", attempts == 5 && again.entries[7] == nil)
        if let guarded = store.games.first(where: { $0.id == 1172470 }) { check("игре с античитом FPS не обещаем", again.verdict(for: guarded, isNative: false, hasDirectX12: true, measured: nil) == .blocked) }
        check("размер коротко", Int64(82_883_660_586).shortSizeText == "83 ГБ" && Int64(1_403_128_378).shortSizeText == "1,4 ГБ" && Int64(103_683_209).shortSizeText == "104 МБ")
        check("размеры есть у большинства игр", store.games.count { $0.size != nil } * 10 > store.games.count * 9)
    }

    static var checksClicks: Bool { CommandLine.arguments.contains("--check-clicks") }

    /// Нажимает настоящими событиями мыши в невидимом окне и сверяет, куда попал клик.
    static func runClickChecks() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task {
            let store = LibraryStore(), preferences = freshPreferences()
            store.findAccounts()
            guard let account = store.candidates.first else { print("нет аккаунта Steam"); exit(1) }
            await store.connect(account)
            guard let game = store.games.first(where: { $0.id == 570 }) ?? store.featured else { exit(1) }
            let navigator = Navigator()
            let window = makeWindow(store, preferences, navigator)
            try? await Task.sleep(for: .seconds(1.5))
            var failures = 0
            func check(_ name: String, _ passed: Bool) {
                print(passed ? "OK    " : "ОШИБКА", name)
                if !passed { failures += 1 }
            }
            checkStorage(check)
            Translator.shared.use(.russian)
            checkLanguages(check)
            await checkSpeed(store, check)
            checkLook(check)
            checkConnection(check)
            checkDownloads(check)
            checkLoads(check)
            checkHealth(check)
            checkUpdates(check)
            await checkHiding(check)
            await checkTips(check)
            await checkDiagnostics(check)
            checkAdvice(check)
            checkPending(check)
            checkSessions(check)
            if let game = store.games.first(where: { $0.id == 304430 }) { checkMemory(game, check) } else { check("игра для проверки памяти", false) }
            await checkSources(store, check)
            engine.preview(EngineStore.Phase.missing)
            engine.update(status: WindowsSteam.Status(), installs: [:], folders: [:])
            engine.perform = nil
            let rows: [(String, CGFloat, Screen)] = [
                ("Все игры", 174, .library(.all)), ("Скачанные", 216, .library(.downloaded)), ("Избранное", 258, .library(.favorites)), ("История", 300, .library(.played)), ("Магазины", 689, .stores),
                ("Настройки", 731, .settings), ("Главная", 132, .home),
            ]
            for (title, y, screen) in rows {
                await click(window, x: 115, y: y)
                check("панель без игры: \(title)", navigator.screen == screen)
            }
            for (title, y, screen) in rows {
                navigator.open(game)
                try? await Task.sleep(for: .milliseconds(700))
                await click(window, x: 115, y: y)
                check("панель при открытой игре: \(title)", navigator.screen == screen && navigator.game == nil)
            }
            await checkFolders(window, store, preferences, navigator, game, check)
            var opened: [String] = []
            store.openURL = { opened.append($0.absoluteString); return true }
            navigator.open(game)
            try? await Task.sleep(for: .milliseconds(700))
            await click(window, x: 333, y: 402)
            check("кнопка Mac-игры открывает Steam: \(opened)", opened == ["steam://install/\(game.id)"] || opened == ["steam://rungameid/\(game.id)"])
            if let windowsGame = store.games.first(where: { $0.id == 304430 }) {
                navigator.open(windowsGame)
                try? await Task.sleep(for: .milliseconds(700))
                var actions: [EngineStore.Action] = []
                engine.perform = { actions.append($0) }
                await click(window, x: 333, y: 402)
                check("одна кнопка: сначала ставится Steam, игра на очереди", actions == [.installEngine] && engine.wanted == windowsGame.id)
                checkPath(store, windowsGame, check)
                engine.preview(.ready)
                checkEngine(store, windowsGame, check)
                engine.perform = { actions.append($0) }
                engine.update(status: signedIn(), installs: [:], folders: [:])
                try? await Task.sleep(for: .milliseconds(300))
                await click(window, x: 333, y: 402)
                check("кнопка ставит игру", actions.last == .install(304430))
                check("после «Установить» ждём Steam", engine.state(of: windowsGame) == .starting)
                engine.update(status: signedIn(), installs: [304430: .downloading(0.1)], folders: [304430: "INSIDE"])
                check("загрузка видна сразу", engine.state(of: windowsGame) == .downloading(0.1))
                engine.update(status: signedIn(), installs: [304430: .installed], folders: [304430: "INSIDE"])
                try? await Task.sleep(for: .milliseconds(300))
                await click(window, x: 333, y: 402)
                check("кнопка запускает игру", actions.last == .play(304430))
                check("Mac-Steam при этом не трогаем", opened.count == 1)
                try? await Task.sleep(for: .milliseconds(600))
                await click(window, x: 115, y: 174)
                check("экран запуска закрывает окно", engine.launch?.game == windowsGame && navigator.game == windowsGame)
                await click(window, x: 90, y: 750)
                check("«Скрыть» убирает экран запуска", engine.launch == nil)
                try? await Task.sleep(for: .milliseconds(600))
                engine.update(status: signedIn(), installs: [304430: .installed], folders: [304430: "INSIDE"], now: Date() + 95)
                await click(window, x: 495, y: 402)
                check("«Настройки игры» открываются", navigator.options == windowsGame)
                try? await Task.sleep(for: .milliseconds(400))
                await click(window, x: 60, y: 60)
                check("клик мимо закрывает настройки игры", navigator.options == nil && navigator.game == windowsGame)
                try? await Task.sleep(for: .milliseconds(400))
                engine.update(status: signedIn(), installs: [304430: .installed], folders: [304430: "INSIDE"], sizes: [304430: 4_700_000_000])
                try? await Task.sleep(for: .milliseconds(300))
                // Вопрос о памяти: настоящие щелчки по его кнопкам.
                var asked: [pid_t] = []
                func program(_ id: pid_t) -> OpenProgram { OpenProgram(id: id, name: "App \(id)", path: "/Applications", memory: 900 << 20) }
                (engine.memoryNow, engine.closeProgram) = ({ MemoryNow(free: 2000 << 20, programs: [program(7), program(8), program(9)]) }, { asked.append($0) })
                engine.appetites = Appetites([304430: 5467])
                let quiet = actions.count
                await click(window, x: 333, y: 402)
                check("мало памяти: «Играть» сначала спрашивает", engine.tight?.game == windowsGame && engine.launch == nil && actions.count == quiet)
                try? await Task.sleep(for: .milliseconds(400))
                await click(window, x: 802, y: 366)
                check("«Закрыть» просит закрыться именно эту программу", asked == [7] && engine.tight != nil)
                await click(window, x: 734, y: 571)
                check("«Отмена» закрывает вопрос о памяти", engine.tight == nil && actions.count == quiet)
                try? await Task.sleep(for: .milliseconds(400))
                await click(window, x: 333, y: 402)
                try? await Task.sleep(for: .milliseconds(400))
                await click(window, x: 825, y: 571)
                check("«Играть» в вопросе о памяти запускает игру", engine.tight == nil && engine.launch?.game == windowsGame && actions.last == .play(304430))
                engine.appetites = Appetites()
                engine.hideLaunch()
                engine.update(status: signedIn(), installs: [304430: .installed], folders: [304430: "INSIDE"], sizes: [304430: 4_700_000_000], now: Date() + 95)
                try? await Task.sleep(for: .milliseconds(600))
                let before = actions.count
                await click(window, x: 1226, y: 402)
                check("корзина на странице сначала спрашивает", navigator.removing == windowsGame && actions.count == before)
                try? await Task.sleep(for: .milliseconds(400))
                await click(window, x: 705, y: 551)
                check("«Отмена» ничего не удаляет", navigator.removing == nil && actions.count == before)
                navigator.show(.library(.downloaded))
                try? await Task.sleep(for: .milliseconds(600))
                await click(window, x: 435, y: 396)
                check("корзина на карточке спрашивает, а не открывает игру", navigator.removing == windowsGame && navigator.game == nil)
                try? await Task.sleep(for: .milliseconds(400))
                await click(window, x: 115, y: 174)
                check("под вопросом ничего не нажимается", navigator.screen == .library(.downloaded))
                navigator.removing = windowsGame
                try? await Task.sleep(for: .milliseconds(400))
                await click(window, x: 811, y: 551)
                check("«Удалить» просит Steam удалить игру", actions.last == .uninstall(304430) && actions.count == before + 1 && navigator.removing == nil)
                check("ждём подтверждения в Steam", engine.removing == 304430)
                engine.update(status: signedIn(), installs: [:], folders: [:])
                check("после удаления игра пропадает из скачанных", engine.removing == nil && store.copy(of: windowsGame, engine) == nil && !store.installed(engine).contains(304430))
                engine.update(status: signedIn(playing: "inside"), installs: [304430: .installed], folders: [304430: "INSIDE"])
                let playing = actions.count
                engine.uninstall(windowsGame)
                check("запущенную игру удалить нельзя", actions.count == playing && engine.removing == nil)
                engine.update(status: signedIn(), installs: [:], folders: [:], now: Date() + 900)
                navigator.show(.home)
                store.preview(installs: [570: .installed], sizes: [570: 1000])
                store.uninstall(game, engine)
                check("Mac-игру удаляет Steam для Mac", game.id != 570 || opened.last == "steam://uninstall/570")
                store.preview(installs: [:])
                // Steam закрыт: первая кнопка его запускает, следующие ждут, а не открывают ещё одну копию.
                actions = []
                var saved = WindowsSteam.Status()
                saved.hasSavedLogin = true
                engine.update(status: saved, installs: [:], folders: [:])
                engine.install(windowsGame)
                engine.showSteam(Settings())
                engine.install(windowsGame)
                check("Steam запускается один раз", actions == [.showSteam] && engine.state(of: windowsGame) == .opening)
                for second in [0.0, 6, 8] { engine.update(status: signedIn(), installs: [:], folders: [:], now: Date() + second) }
                check("отложенная просьба выполняется один раз после входа", actions == [.showSteam, .install(304430)])
                // Загрузка: карточка в меню ведёт в «Скачанные», а там она отдельно от готовых.
                navigator.show(.home)
                engine.update(status: signedIn(), installs: [304430: .downloading(0.28), 48000: .installed], folders: [304430: "INSIDE", 48000: "Limbo"])
                Loads.shared.preview([.init(id: 304430, place: .windows, stage: .downloading, received: 1_200_000_000, total: 4_100_000_000, speed: 6_500_000)])
                try? await Task.sleep(for: .milliseconds(700))
                await click(window, x: 120, y: 635)
                check("карточка загрузки открывает «Скачанные»", navigator.screen == .library(.downloaded))
                check("в «Скачанных» готовые и загрузка не смешиваются", store.ready(engine) == [48000] && store.installed(engine).contains(304430) && store.count(.downloaded, settings: preferences.values, installed: store.ready(engine)) == 1)
                try? await Task.sleep(for: .milliseconds(500))
                actions = []
                await click(window, x: 455, y: 256)
                check("«Пауза» останавливает загрузку, второй раз не нажимается", actions == [.enableDownloads(false)] && Loads.shared.asked == false)
                await click(window, x: 455, y: 256)
                check("пока Steam отвечает, кнопка ждёт", actions == [.enableDownloads(false)])
                Loads.shared.preview([.init(id: 304430, place: .windows, stage: .paused, received: 1_200_000_000, total: 4_100_000_000)])
                try? await Task.sleep(for: .milliseconds(400))
                await click(window, x: 455, y: 256)
                check("«Продолжить» продолжает", actions.last == .enableDownloads(true))
                Loads.shared.preview([.init(id: 304430, place: .windows, stage: .paused, received: 1_200_000_000, total: 4_100_000_000)])
                try? await Task.sleep(for: .milliseconds(400))
                await click(window, x: 600, y: 256)
                check("«Показать в Steam» открывает его загрузки", actions.last == .showDownloads)
                // Steam закрыт: пауза ни к чему, а «Продолжить» откроет его.
                engine.update(status: signedIn(), installs: [304430: .downloading(0.28)], folders: [304430: "INSIDE"])
                var asleep = WindowsSteam.Status()
                asleep.hasSavedLogin = true
                engine.update(status: asleep, installs: [304430: .downloading(0.28)], folders: [304430: "INSIDE"])
                actions = []
                engine.enableDownloads(false)
                engine.enableDownloads(true)
                check("закрытый Steam: «Продолжить» открывает его один раз", actions == [.enableDownloads(true)] && engine.connection == .connecting)
                engine.enableDownloads(true)
                check("и второй раз не открывает", actions.count == 1)
                engine.update(status: signedIn(), installs: [304430: .downloading(0.28), 48000: .installed], folders: [304430: "INSIDE", 48000: "Limbo"])
                Loads.shared.preview([])
                // Идёт игра: на странице кнопка завершает её, но сначала спрашивает.
                navigator.open(windowsGame)
                engine.update(status: signedIn(playing: "inside"), installs: [304430: .installed], folders: [304430: "INSIDE"])
                try? await Task.sleep(for: .milliseconds(700))
                actions = []
                await click(window, x: 333, y: 402)
                check("«Завершить игру» сначала спрашивает", navigator.ending == windowsGame && actions.isEmpty)
                try? await Task.sleep(for: .milliseconds(400))
                await click(window, x: 780, y: 466)
                check("«Завершить» закрывает игру", navigator.ending == nil && actions == [.endGame] && engine.state(of: windowsGame) == .ending)
                engine.update(status: signedIn(), installs: [304430: .installed], folders: [304430: "INSIDE"])
                engine.endingDone()
                check("закрыли сами: на сбой не жалуемся", engine.state(of: windowsGame) == .ready && engine.launch == nil && engine.trouble == nil)
                engine.update(status: signedIn(), installs: [:], folders: [:])
                navigator.goBack()
                engine.showSteam(Settings())
                check("после входа окно Steam открывается", actions.last == .showSteam)
            }
            // Под страницей игры лежит главная с карточками: клик не должен проваливаться на них.
            navigator.show(.home)
            navigator.open(game)
            try? await Task.sleep(for: .milliseconds(700))
            for point in [(430.0, 600.0), (1100.0, 600.0), (430.0, 780.0), (1000.0, 780.0)] {
                await click(window, x: point.0, y: point.1)
            }
            check("клик по странице игры не открывает карточку под ней", navigator.game == game)
            await click(window, x: 310, y: 42)
            check("кнопка «Назад»", navigator.game == nil)
            try? await Task.sleep(for: .milliseconds(500))
            await click(window, x: 780, y: 600)
            check("карточка на главной открывается", navigator.game != nil)
            check("страница помнит свою карточку", navigator.localOrigin.map { $0.width > 200 && $0.minX > 0 } == true)
            navigator.show(.home)
            check("из меню страница просто исчезает", navigator.localOrigin == nil)
            try? await Task.sleep(for: .milliseconds(600))
            let banner = store.banner(Settings(), engine), count = opened.count
            await click(window, x: 501, y: 376)
            check("«Подробнее» на главной", navigator.game == banner)
            navigator.show(.home)
            try? await Task.sleep(for: .milliseconds(600))
            if banner?.platform == .mac {
                await click(window, x: 340, y: 376)
                check("главная кнопка баннера сразу действует: \(opened.last ?? "")", opened.count == count + 1 && opened.last?.hasSuffix("/\(banner!.id)") == true && navigator.game == nil)
            }
            navigator.show(.settings)
            try? await Task.sleep(for: .milliseconds(500))
            await click(window, x: 530, y: 101)
            check("вкладка «Главная и меню» в настройках", navigator.settingsTab == .home)
            navigator.settingsTab = .general
            try? await Task.sleep(for: .milliseconds(500))
            // «Как в системе», «Русский», English, Deutsch стоят в ряд.
            engine.preview(EngineStore.Phase.ready)
            engine.update(status: signedIn(), installs: [:], folders: [:])
            try? await Task.sleep(for: .milliseconds(400))
            await click(window, x: 543, y: 207)
            check("выбор языка нажатием: \(preferences.language)", preferences.language == .english && Translator.shared.language == .english && tr("Настройки") == "Settings")
            await checkGestures(store, window, navigator, check)
            // Спрятанные страницы живут, но процессор тратить не должны.
            navigator.restart(at: .settings)
            try? await Task.sleep(for: .seconds(1))
            navigator.show(.home)
            try? await Task.sleep(for: .seconds(2))
            let before = processorTime()
            try? await Task.sleep(for: .seconds(4))
            let load = (processorTime() - before) / 4 * 100
            check("спрятанные настройки не нагружают Mac: \(Int(load.rounded()))%", navigator.liveScreens.contains(.settings) && load < 6)
            // То же с летающими шариками: на виду им хватает малого, а спрятанные стоят.
            engine.preview(EngineStore.Phase.installing(.windows, nil))
            navigator.restart(at: .stores)
            try? await Task.sleep(for: .seconds(1))
            let shown = processorTime()
            try? await Task.sleep(for: .seconds(2))
            let busy = (processorTime() - shown) / 2 * 100
            navigator.show(.home)
            try? await Task.sleep(for: .seconds(1))
            let quiet = processorTime()
            try? await Task.sleep(for: .seconds(2))
            let rest = (processorTime() - quiet) / 2 * 100
            check("шарики не нагружают Mac: на виду \(Int(busy.rounded()))%, спрятанные \(Int(rest.rounded()))%", busy < 25 && rest < 6)
            engine.preview(EngineStore.Phase.ready)
            navigator.restart(at: .home)
            // Первый экран: одна кнопка на каждом шаге.
            let nobody = LibraryStore(steam: nothing, engineSteam: nothing, defaults: suite("nobody"), findMacSteam: { false }), guide = Navigator()
            await nobody.start()
            var steps: [EngineStore.Action] = []
            preferences.language = .russian
            engine.perform = { steps.append($0) }
            // Вход и выход снимают ожидание Steam, оставшееся от прошлых проверок.
            engine.update(status: signedIn(), installs: [:], folders: [:])
            engine.preview(EngineStore.Phase.missing)
            engine.update(status: WindowsSteam.Status(), installs: [:], folders: [:])
            let welcome = makeWindow(nobody, preferences, guide)
            try? await Task.sleep(for: .seconds(1))
            check("сам Basalt ничего не качает", steps.isEmpty && SteamSetup.current(nobody, engine, isGuided: true) == nil)
            await click(welcome, x: 760, y: 587)
            check("«Подключить магазин» ведёт в магазины", guide.screen == .stores)
            try? await Task.sleep(for: .milliseconds(500))
            await click(welcome, x: 396, y: 248)
            check("«Установить Steam» ставит Steam", steps == [.installEngine] && guide.isSettingUp)
            engine.preview(EngineStore.Phase.installing(.windows, nil))
            check("ход установки виден по шагам", SteamSetup.current(nobody, engine, isGuided: true)?.step == .windows && SteamSetup.current(nobody, engine, isGuided: false)?.level == 3.45)
            // Пауза, продолжение и отмена загрузки.
            let half = DownloadProgress(received: 93_000_000, total: 265_819_790, speed: 6_700_000)
            steps = []
            engine.preview(EngineStore.Phase.installing(.download, half))
            try? await Task.sleep(for: .milliseconds(500))
            await click(welcome, x: 599, y: 272)
            engine.preview(EngineStore.Phase.paused(half))
            try? await Task.sleep(for: .milliseconds(500))
            check("«Пауза» останавливает загрузку, проценты остаются", steps == [.pauseInstallation] && SteamSetup.current(nobody, engine, isGuided: false)?.isPaused == true && SteamSetup.current(nobody, engine, isGuided: false)?.progress == half)
            await click(welcome, x: 634, y: 276)
            check("«Продолжить» качает дальше", steps == [.pauseInstallation, .installEngine])
            await click(welcome, x: 816, y: 276)
            check("«Отменить загрузку» отменяет", steps.last == .cancelInstallation && !guide.isSettingUp)
            guide.isSettingUp = true
            steps = []
            engine.preview(EngineStore.Phase.failed("нет места"))
            check("ошибка установки видна", SteamSetup.current(nobody, engine, isGuided: false)?.problem == "нет места")
            steps = []
            engine.preview(EngineStore.Phase.ready)
            engine.update(status: WindowsSteam.Status(), installs: [:], folders: [:])
            try? await Task.sleep(for: .seconds(1))
            await click(welcome, x: 643, y: 275)
            check("после установки кнопка открывает вход", steps == [.showSteam])
            engine.update(status: signedIn(), installs: [:], folders: [:])
            check("после входа ждём библиотеку, потом итог", SteamSetup.current(nobody, engine, isGuided: true)?.step == .library
                && SteamSetup.current(store, engine, isGuided: true).map { $0.step == nil } == true && SteamSetup.current(store, engine, isGuided: false) == nil)
            welcome.close()
            engine.update(status: signedIn(), installs: [:], folders: [:])
            engine.update(status: WindowsSteam.Status(), installs: [:], folders: [:], now: Date() + 300)
            // Вход и выход из Steam.
            preferences.language = .russian
            var asked: [EngineStore.Action] = []
            engine.perform = { asked.append($0) }
            engine.preview(EngineStore.Phase.ready)
            engine.update(status: signedIn(), installs: [:], folders: [:])
            navigator.show(.home)
            try? await Task.sleep(for: .milliseconds(500))
            await click(window, x: 120, y: 779)
            check("нажатие на аккаунт открывает магазины", navigator.screen == .stores)
            try? await Task.sleep(for: .milliseconds(500))
            await click(window, x: 1072, y: 215)
            check("«Выйти» сначала спрашивает", navigator.isSigningOut && asked.isEmpty)
            try? await Task.sleep(for: .milliseconds(400))
            await click(window, x: 697, y: 465)
            check("«Отмена» не выходит", !navigator.isSigningOut && asked.isEmpty)
            navigator.isSigningOut = true
            try? await Task.sleep(for: .milliseconds(400))
            await click(window, x: 792, y: 465)
            check("«Выйти» выходит", asked == [.signOut] && !navigator.isSigningOut)
            engine.update(status: WindowsSteam.Status(), installs: [:], folders: [:])
            try? await Task.sleep(for: .milliseconds(500))
            await click(window, x: 1070, y: 215)
            check("«Войти» открывает Steam", asked.last == .showSteam && engine.connection == .connecting)
            engine.steamClosed()
            check("закрыли окно входа: снова видно «Войти», а не «Подключаюсь»", engine.connection == .signedOut)
            // Удаление магазина: сначала вопрос, игры по умолчанию остаются.
            engine.update(status: signedIn(), installs: [:], folders: [:])
            navigator.show(.stores)
            try? await Task.sleep(for: .milliseconds(500))
            asked = []
            await click(window, x: 1040, y: 381)
            check("«Закрыть Steam» закрывает Steam", asked == [.quitSteam])
            asked = []
            await click(window, x: 1066, y: 334)
            check("«Удалить» сначала спрашивает", navigator.isRemovingStore && asked.isEmpty)
            try? await Task.sleep(for: .milliseconds(400))
            engine.removeSteam(withGames: false)
            check("удаление по умолчанию оставляет игры", asked == [.removeSteam(withGames: false)])
            await click(window, x: 100, y: 780)
            check("клик мимо ничего не удаляет", !navigator.isRemovingStore && asked.count == 1)
            preferences.isSidebarCompact = true
            try? await Task.sleep(for: .milliseconds(500))
            await click(window, x: 38, y: 174)
            check("компактная панель нажимается", navigator.screen == .library(.all))
            try? FileManager.default.removeItem(at: .temporaryDirectory.appending(path: "basalt-no-engine-\(ProcessInfo.processInfo.processIdentifier)"))
            exit(failures == 0 ? 0 : 1)
        }
        app.run()
    }

    private static func makeWindow(_ store: LibraryStore, _ preferences: Preferences, _ navigator: Navigator) -> NSWindow {
        let frame = NSRect(x: 0, y: 0, width: 1280, height: 820)
        let window = ClickWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.isReleasedWhenClosed = false
        let host = ClickHost(rootView: MainView().foregroundStyle(.white)
            .environment(store).environment(preferences).environment(navigator).environment(engine).environment(speed).environment(\.colorScheme, .dark).modifier(KeepsArt(keeper: keeper)))
        host.frame = frame
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        // Прозрачное и далеко за экраном: событиям нужно окно, известное системе.
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.setFrameOrigin(NSPoint(x: -6000, y: -6000))
        window.orderBack(nil)
        return window
    }

    /// Координаты от левого верхнего угла, как на снимках.
    private static func click(_ window: NSWindow, x: CGFloat, y: CGFloat) async {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: 820 - y), modifierFlags: [],
                                              timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                              clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0) {
                window.sendEvent(event)
            }
            try? await Task.sleep(for: .milliseconds(80))
        }
        try? await Task.sleep(for: .milliseconds(150))
    }

    /// Кадры открытия страницы из карточки и возвращения обратно: `--grow <папка>`.
    static var growFolder: URL? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--grow"), index + 1 < arguments.count else { return nil }
        return URL(filePath: arguments[index + 1])
    }

    static func runGrow(into folder: URL) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let store = LibraryStore(), preferences = freshPreferences(), navigator = Navigator()
            store.findAccounts()
            guard let account = store.candidates.first else { exit(1) }
            await store.connect(account)
            navigator.show(.library(.all))
            Grow.duration = 3
            let window = makeWindow(store, preferences, navigator)
            try? await Task.sleep(for: .seconds(1.5))
            @MainActor func frames(_ name: String) async {
                for index in 0..<6 {
                    try? await Task.sleep(for: .milliseconds(100))
                    guard let view = window.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                    view.cacheDisplay(in: view.bounds, to: bitmap)
                    try? bitmap.representation(using: .jpeg, properties: [:])?.write(to: folder.appending(path: "\(name)-\(index).jpg"))
                }
            }
            if let game = store.visible(.all, sort: .recent, settings: Settings()).dropFirst(2).first { navigator.open(game, from: CGRect(x: 671, y: 104, width: 178, height: 267)) }
            await frames("open")
            try? await Task.sleep(for: .seconds(2))
            navigator.goBack()
            await frames("close")
            exit(0)
        }
        app.run()
    }

    static func run(into folder: URL) {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let store = LibraryStore(), preferences = freshPreferences()
            store.findAccounts()
            // Первый экран по шагам: у нового человека и там, где уже есть Steam для Mac.
            let nobody = LibraryStore(steam: nothing, engineSteam: nothing, defaults: suite("nobody"), findMacSteam: { false })
            var waiting = WindowsSteam.Status(), opened = waiting
            (waiting.isRunning, waiting.hasSavedLogin, opened.isRunning, opened.window) = (true, true, true, .shown)
            for (name, phase, status) in [("1-start", EngineStore.Phase.missing, WindowsSteam.Status()),
                                          ("2-loading", .installing(.download, DownloadProgress(received: 112_000_000, total: 265_819_790, speed: 6_700_000)), WindowsSteam.Status()),
                                          ("3-signin", .ready, WindowsSteam.Status()), ("4-waiting", .ready, waiting), ("5-window", .ready, opened), ("6-library", .ready, signedIn())] {
                engine.preview(phase)
                engine.update(status: status, installs: [:], folders: [:])
                await shoot("welcome-\(name)", folder, nobody, preferences, Navigator())
            }
            engine.preview(EngineStore.Phase.missing)
            engine.update(status: WindowsSteam.Status(), installs: [:], folders: [:])
            await shoot("connect", folder, store, preferences, Navigator())
            let fresh = LibraryStore(steam: nothing, engineSteam: freshSteam(), defaults: suite("fresh"), findMacSteam: { false })
            await fresh.followEngine()
            await shoot("collecting", folder, fresh, preferences, Navigator())
            guard let account = store.candidates.first else { exit(1) }
            await store.connect(account)
            await shoot("home", folder, store, preferences, Navigator())
            @MainActor func library() -> Navigator { let n = Navigator(); n.show(.library(.all)); return n }
            await shoot("library", folder, store, preferences, library())
            preferences.values.favorites = [570, 105600]
            engine.perform = { _ in }
            for tab in SettingsTab.allCases {
                let navigator = Navigator()
                navigator.show(.settings)
                navigator.settingsTab = tab
                // 3D-наклон сбивает съёмку в файл, поэтому здесь он выключен.
                preferences.tilt = 0
                await shoot("settings-\(tab.rawValue)", folder, store, preferences, navigator)
            }
            if let game = store.games.first(where: { $0.id == 304430 }) {
                let states: [(String, EngineStore.Phase, [Int: InstallState])] = [
                    ("missing", .missing, [:]), ("installing", .installing(.download, DownloadProgress(received: 112_000_000, total: 265_819_790, speed: 6_700_000)), [:]), ("ready", .ready, [304430: .installed]),
                ]
                for (name, phase, installs) in states {
                    engine.preview(phase)
                    engine.update(status: signedIn(), installs: installs, folders: [304430: "INSIDE"])
                    let page = Navigator()
                    page.open(game)
                    await shoot("win-\(name)", folder, store, preferences, page)
                }
                let settings = Navigator()
                settings.show(.settings)
                settings.settingsTab = .games
                await shoot("settings-engine-ready", folder, store, preferences, settings)
            }
            // Игра с версией для Mac, а обычного Steam нет.
            let alone = LibraryStore(steam: nothing, defaults: suite("alone"), findMacSteam: { false })
            await alone.start()
            // Картинок этой игры нет в кеше Steam: они приходят с его сервера.
            let remote = Navigator()
            if let game = alone.games.first(where: { $0.hero?.isFileURL == false }) {
                remote.open(game)
                await shoot("remote-art-first", folder, alone, preferences, remote)
                try? await Task.sleep(for: .seconds(2))
                await shoot("remote-art", folder, alone, preferences, remote)
            }
            let single = Navigator()
            if let game = alone.games.first(where: { $0.id == 570 }) { single.open(game) }
            engine.preview(EngineStore.Phase.ready)
            engine.update(status: signedIn(), installs: [:], folders: [:])
            await shoot("page-no-mac-steam", folder, alone, preferences, single)
            // Свайп на полпути: страница едет за пальцами, под ней видна соседняя.
            let swiping = library()
            if let game = store.games.first(where: { $0.id == 570 }) { swiping.open(game, from: CGRect(x: 670, y: 104, width: 178, height: 267)) }
            swiping.page.frame = CGRect(x: 240, y: 0, width: 1040, height: 820)
            swiping.pull(.back, 0.12)
            await shoot("swipe-start", folder, store, preferences, swiping)
            swiping.pull(.back, 0.55)
            await shoot("swipe-game", folder, store, preferences, swiping)
            swiping.goBack()
            swiping.show(.settings)
            swiping.pull(.back, 0.45)
            await shoot("swipe-screens", folder, store, preferences, swiping)
            swiping.goBack()
            swiping.pull(.forward, 0.6)
            await shoot("swipe-forward", folder, store, preferences, swiping)
            // Обновление: плашка на каждом шаге и раздел в настройках.
            let next = Release(version: "0.3", notes: ["Поддержка Epic Games", "Игры со своим окном запуска узнаются сразу", "Исправлено зависание роликов"], size: 5_400_000)
            for (name, state) in [("moving", Updates.State.needsMoving), ("found", .found(next)), ("loading", .downloading(DownloadProgress(received: 2_300_000, total: 5_400_000, speed: 1_800_000))),
                                  ("ready", .ready), ("installing", .installing)] {
                Updates.shared.preview(state)
                await shoot("update-\(name)", folder, store, preferences, Navigator())
            }
            Updates.shared.preview(.idle)
            // Сообщение об ошибке поверх окна.
            Problems.shared.show(tr("В прошлый раз Basalt закрылся из-за сбоя"), tr("Игры и настройки на месте. Если это повторяется, собери отчёт и отправь его разработчику."))
            await shoot("problem", folder, store, preferences, Navigator())
            Problems.shared.current = nil
            // Индикатор Steam: меню и раздел аккаунта.
            for (name, isRunning, isIn, isSaved) in [("in", true, true, true), ("closed", false, false, true), ("wait", true, false, true), ("out", false, false, false)] {
                var status = WindowsSteam.Status()
                (status.isRunning, status.isSignedIn, status.hasSavedLogin) = (isRunning, isIn, isSaved)
                engine.update(status: status, installs: [:], folders: [:])
                let page = Navigator()
                page.show(.settings)
                page.settingsTab = .general
                await shoot("steam-\(name)", folder, store, preferences, page)
                if name == "in" {
                    page.isSigningOut = true
                    await shoot("steam-asking", folder, store, preferences, page)
                    preferences.isSidebarCompact = true
                    await shoot("steam-compact", folder, store, preferences, page)
                    preferences.isSidebarCompact = false
                }
            }
            // Скачанные: CASE и LIMBO стоят в движке, Dota 2 качает Steam для Mac.
            store.preview(installs: [570: .downloading(0.42)], sizes: [:])
            engine.update(status: signedIn(), installs: [489360: .installed, 48000: .installed], folders: [489360: "CASE Animatronics", 48000: "Limbo"],
                          sizes: [489360: 1_403_128_378, 48000: 103_683_209])
            @MainActor func downloaded() -> Navigator { let n = Navigator(); n.show(.library(.downloaded)); return n }
            await shoot("downloaded", folder, store, preferences, downloaded())
            let asking = downloaded()
            asking.removing = store.games.first { $0.id == 489360 }
            await shoot("removal", folder, store, preferences, asking)
            for id in [48000, 489360, 1293830, 1172470] {
                guard let game = store.games.first(where: { $0.id == id }) else { continue }
                let page = Navigator()
                page.open(game)
                await shoot("page-\(id)", folder, store, preferences, page)
            }
            // Запуск, итог игры и настройки одной игры.
            if let game = store.games.first(where: { $0.id == 1196590 }), let small = store.games.first(where: { $0.id == 489360 }) {
                for (name, stage) in [("steam", EngineStore.Launch.Stage.steam), ("game", .game), ("closed", .closedEarly)] {
                    engine.preview(EngineStore.Launch(game: name == "game" ? small : game, stage: stage))
                    await shoot("launch-\(name)", folder, store, preferences, Navigator())
                }
                engine.preview(EngineStore.Launch?.none)
                engine.preview(unity: [small.id])
                engine.history.latest = .init(game: small.id, record: .init(fps: 59, seconds: 2560, ended: Date()))
                await shoot("summary-smooth", folder, store, preferences, Navigator())
                engine.history.latest = .init(game: small.id, record: .init(fps: 24, slowShare: 0.4, seconds: 5400, ended: Date()))
                await shoot("summary-slow", folder, store, preferences, downloaded())
                engine.history.latest = nil
                for item in [small, game] {
                    let page = Navigator()
                    page.open(item)
                    page.options = item
                    await shoot("options-\(item.id)", folder, store, preferences, page)
                }
            }
            preferences.cardShape = .wide
            store.preview(installs: [570: .downloading(0.42)])
            await shoot("downloaded-wide", folder, store, preferences, downloaded())
            preferences.cardShape = .tall
            for tab in [SettingsTab.look, .games] {
                let narrow = Navigator()
                narrow.show(.settings)
                narrow.settingsTab = tab
                await shoot("narrow-\(tab.rawValue)", folder, store, preferences, narrow, size: NSSize(width: 960, height: 620))
            }
            for id in [48000, 1293830] {
                let narrow = Navigator()
                narrow.open(store.games.first { $0.id == id } ?? store.games[0])
                await shoot("narrow-page-\(id)", folder, store, preferences, narrow, size: NSSize(width: 960, height: 620))
            }
            Preset.night.apply(to: &preferences.values)
            preferences.cardShape = .wide
            preferences.isSidebarCompact = true
            await shoot("night-wide-compact", folder, store, preferences, library())
            Preset.neon.apply(to: &preferences.values)
            preferences.cardShape = .tall
            preferences.isSidebarCompact = false
            await shoot("neon-home", folder, store, preferences, Navigator())
            let page = Navigator()
            page.open(store.games.first { $0.id == 570 } ?? store.games[0])
            await shoot("neon-game", folder, store, preferences, page)
            await shootEffects(folder, store)
            exit(0)
        }
        app.run()
    }

    static var directX12Folder: URL? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--directx12"), index + 1 < arguments.count else { return nil }
        return URL(filePath: arguments[index + 1])
    }

    /// Все состояния режима DirectX 12: настройки движка в узком окне и страница игры.
    static func runDirectX12(into folder: URL) {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let store = LibraryStore(), preferences = freshPreferences()
            store.findAccounts()
            guard let account = store.candidates.first else { exit(1) }
            await store.connect(account)
            engine.perform = { _ in }
            engine.preview(.ready)
            engine.requiredDirectX = { speed.entries[$0]?.directX }
            engine.update(status: signedIn(), installs: [1196590: .installed], folders: [1196590: "Resident Evil Village BIOHAZARD VILLAGE"], sizes: [1196590: 66_000_000_000])
            let states: [(String, AppLanguage, EngineStore.DirectX12State)] = [
                ("missing", .russian, .missing), ("missing-de", .german, .missing), ("found", .russian, .found(URL(filePath: "/"))),
                
                ("placing", .russian, .connecting), ("failed", .russian, .failed(tr("Это версия \("4.0"), а Basalt работает с \("3.0"). Скачай её по кнопке ниже."))), ("ready", .russian, .ready("3.0")), ("ready-en", .english, .ready("3.0")),
            ]
            for (name, language, state) in states {
                preferences.language = language
                engine.preview(state)
                let settings = Navigator(), page = Navigator()
                settings.show(.settings)
                settings.settingsTab = .games
                await shoot("settings-\(name)", folder, store, preferences, settings, size: NSSize(width: 960, height: 900))
                if let game = store.games.first(where: { $0.id == 1196590 }) { page.open(game) }
                await shoot("page-\(name)", folder, store, preferences, page, size: NSSize(width: 1100, height: 1150))
            }
            // Первая установка: одна кнопка, лицензия, ход загрузки.
            preferences.language = .russian
            for (name, phase, asks) in [("engine-missing", EngineStore.Phase.missing, false), ("engine-license", .ready, true),
                                        ("engine-loading", .installing(.download, DownloadProgress(received: 112_000_000, total: 265_819_790, speed: 6_700_000)), false),
                                        ("engine-windows", .installing(.windows, nil), false)] {
                engine.preview(phase)
                let settings = Navigator()
                settings.show(.settings)
                settings.settingsTab = .games
                if asks { settings.license = URL(filePath: "/tmp/\(DirectX12.fileName)") }
                await shoot(name, folder, store, preferences, settings, size: NSSize(width: 960, height: 900))
            }
            exit(0)
        }
        app.run()
    }

    static var checksLanguages: URL? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--languages"), index + 1 < arguments.count else { return nil }
        return URL(filePath: arguments[index + 1])
    }

    /// Главные экраны на английском и немецком, в обычном и самом узком окне.
    static func runLanguages(into folder: URL) {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let store = LibraryStore(), preferences = freshPreferences()
            store.findAccounts()
            guard let account = store.candidates.first else { exit(1) }
            await store.connect(account)
            engine.perform = { _ in }
            engine.preview(.ready)
            engine.update(status: signedIn(), installs: [489360: .installed, 48000: .installed], folders: [489360: "CASE Animatronics", 48000: "Limbo"],
                          sizes: [489360: 1_403_128_378, 48000: 103_683_209])
            preferences.tilt = 0
            for language in [AppLanguage.english, .german] {
                preferences.language = language
                let code = language.code ?? ""
                await shoot("\(code)-home", folder, store, preferences, Navigator())
                let list = Navigator()
                list.show(.library(.downloaded))
                list.removing = store.games.first { $0.id == 489360 }
                await shoot("\(code)-removal", folder, store, preferences, list)
                let page = Navigator()
                if let game = store.games.first(where: { $0.id == 48000 }) { page.open(game) }
                await shoot("\(code)-page", folder, store, preferences, page)
                for tab in SettingsTab.allCases {
                    let settings = Navigator()
                    settings.show(.settings)
                    settings.settingsTab = tab
                    await shoot("\(code)-settings-\(tab.rawValue)", folder, store, preferences, settings, size: NSSize(width: 960, height: 1500))
                }
            }
            exit(0)
        }
        app.run()
    }

    /// Перелив при разных положениях курсора и силе.
    private static func shootEffects(_ folder: URL, _ store: LibraryStore) async {
        let covers = [1196590, 570, 105600, 379720].compactMap { id in store.games.first { $0.id == id }?.cover }
        let pointers = [CGPoint(x: 0.15, y: 0.15), CGPoint(x: 0.85, y: 0.25), CGPoint(x: 0.5, y: 0.6), CGPoint(x: 0.9, y: 0.9)]
        let view = HStack(spacing: 44) {
            ForEach(Array(zip(covers, pointers).enumerated()), id: \.offset) { index, item in
                if let image = NSImage(contentsOf: item.0) {
                    Image(nsImage: image).resizable().frame(width: 220, height: 330)
                        .modifier(HoloEffect(pointer: item.1, style: Preset.allCases[index].sample.holoStyle))
                }
            }
        }
        .padding(60).background(Color(white: 0.06))
        if let cover = covers.dropFirst().first, let image = NSImage(contentsOf: cover) {
            let reveal = Image(nsImage: image).resizable().frame(width: 220, height: 330).modifier(DownloadReveal(state: .downloading(0.42))).environment(freshPreferences())
            if let picture = ImageRenderer(content: reveal).cgImage {
                try? NSBitmapImageRep(cgImage: picture).representation(using: .png, properties: [:])?.write(to: folder.appending(path: "download.png"))
            }
        }
        // Одна и та же обложка: с переливом и без.
        if let cover = covers.first, let image = NSImage(contentsOf: cover) {
            let pair = HStack(spacing: 44) {
                ForEach([true, false], id: \.self) { isOn in
                    let style: HoloStyle = { var s = Settings(); s.hasRainbow = isOn; return HoloStyle(settings: s) }()
                    Image(nsImage: image).resizable().frame(width: 220, height: 330).modifier(HoloEffect(pointer: CGPoint(x: 0.7, y: 0.35), style: style))
                }
            }.padding(60).background(Color(white: 0.06))
            if let picture = ImageRenderer(content: pair).cgImage {
                try? NSBitmapImageRep(cgImage: picture).representation(using: .png, properties: [:])?.write(to: folder.appending(path: "rainbow.png"))
            }
        }
        let renderer = ImageRenderer(content: view)
        if let image = renderer.cgImage {
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                .write(to: folder.appending(path: "effects.png"))
        }
    }

    private static func shoot(_ name: String, _ folder: URL, _ store: LibraryStore,
                              _ preferences: Preferences, _ navigator: Navigator,
                              size: NSSize = NSSize(width: 1280, height: 820)) async {
        let content = MainView().overlay(alignment: .bottom) { VStack(spacing: 0) { UpdateBanner(); GameNotice(); ProblemBanner() } }
            .foregroundStyle(.white)
            .environment(store).environment(preferences).environment(navigator).environment(engine).environment(speed)
            .environment(\.colorScheme, .dark)
        let frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: content)
        host.frame = frame
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .seconds(1.2))
        host.layoutSubtreeIfNeeded()
        if let bitmap = host.bitmapImageRepForCachingDisplay(in: frame) {
            host.cacheDisplay(in: frame, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: folder.appending(path: "\(name).png"))
        }
        window.close()
    }
}
#endif
