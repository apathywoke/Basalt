import Foundation
@testable import SteamLibrary
@testable import WindowsEngine

// Проверки движка из терминала:
//   enginecheck unit                          разбор журналов и правка Rosetta, без запуска Windows
//   enginecheck report                        отчёт из настоящих журналов: нет ли в нём личного
//   enginecheck status                        что сейчас с движком пользователя
//   enginecheck steam                         открыть и закрыть Steam движка
//   enginecheck install <папка> <библиотеки>  полная установка с нуля в указанную папку
//   enginecheck cycle <папка> <библиотеки>    поставить, удалить, поставить снова и удалить; рядом нужна копия загрузок <папка>-downloads
setvbuf(stdout, nil, _IOLBF, 0)
let arguments = CommandLine.arguments.dropFirst()
var failures = 0
@MainActor func check(_ name: String, _ passed: Bool) {
    print(passed ? "OK    " : "ОШИБКА", name)
    if !passed { failures += 1 }
}

switch arguments.first {
case "unit":
    checkValveSignature(check)
    checkTrace(check)
    try checkWindowModes(check)
    try await checkRemoval(check)
    checkMemoryUse(check)
    checkFreezes(check)
    let updating = "[2027-01-02 00:35:33] Downloading update (173,870 of 256,733 KB)...\n[2027-01-02 00:35:33] Downloading update (175,678 of 256,733 KB)...\n"
    check("ход обновления Steam читается", WindowsSteam.selfUpdate(updating) == DownloadProgress(received: 175_678 * 1024, total: 256_733 * 1024))
    check("обновление скачалось: хода больше нет", WindowsSteam.selfUpdate(updating + "[2027-01-02 00:35:46] Download complete.\n") == nil && WindowsSteam.selfUpdate("") == nil)
    check("параметры запуска делятся как в Windows", LaunchArguments.split(#"-windowed  +map "my map" %command% -w 1280"#) == ["-windowed", "+map", "my map", "-w", "1280"] && LaunchArguments.split("  ").isEmpty)
    let tipped = LaunchArguments.toggle("-w 1280 -h 832", in: "-novid")
    check("подсказка включается и убирается, не трогая своё", tipped == "-novid -w 1280 -h 832" && LaunchArguments.contains("-w 1280 -h 832", in: tipped) && LaunchArguments.toggle("-w 1280 -h 832", in: tipped) == "-novid" && LaunchArguments.toggle("-novid", in: #"-novid +map "my map""#) == #"+map "my map""#)
    check("из общего списка проходят только простые ключи", ["-novid", "-nologo", "-ResX=1280 -ResY=832", "-screen-width 1280"].allSatisfy(LaunchArguments.isSafe)
        && !["calc.exe", "-x C:\\a.exe", "-x http://a.b", "+exec evil", "+connect 1.2.3.4", "-a;b", "-a \"b\"", "", "-insecure", "-a|b"].contains(where: LaunchArguments.isSafe))
    check("свои параметры в журнал не попадают", WindowsSteam.described(["-silent", "-applaunch", "10", "+name", "Иван"]) == "-silent -applaunch 10 и своих параметров: 2" && WindowsSteam.described(["-applaunch", "10"]) == "-applaunch 10")
    check("вход выполнен", WindowsSteam.connectionState(in: "[2026-12-28 21:35:30] [Connected, 0, 7] a\n[2026-12-28 21:35:31] [Logged On, 4, 7] [U:1:1] b\n[2026-12-28 21:35:32] IPv6 [x] test\n") == "Logged On")
    check("вход закончился", WindowsSteam.connectionState(in: "[t] [Logged On, 4, 7] b\r\n[t] [Logged Off, 0, 0] c\r\n") == "Logged Off")
    check("пустой журнал", WindowsSteam.connectionState(in: "") == nil)
    let log = URL.temporaryDirectory.appending(path: "basalt-bootstrap-\(UUID().uuidString).txt")
    try "a\n[t] Update complete, launching Steam...\n[t] Shutdown\n".write(to: log, atomically: true, encoding: .utf8)
    check("Steam закрылся после обновления", WindowsSteam.closedAfterUpdate(log, since: .distantPast))
    let reopened = "[t] Update complete, launching Steam...\n[t] Shutdown\n[t] Startup - updater built\n[t] a\n[t] b\n[t] c\n"
    try reopened.write(to: log, atomically: true, encoding: .utf8)
    check("Steam открыл себя сам после обновления", WindowsSteam.closedAfterUpdate(log, since: .distantPast))
    try (reopened + "[t] Shutdown\n").write(to: log, atomically: true, encoding: .utf8)
    check("а потом его закрыл человек", !WindowsSteam.closedAfterUpdate(log, since: .distantPast))
    check("старый журнал не считается", !WindowsSteam.closedAfterUpdate(log, since: .distantFuture))
    try "[t] Verification complete\n[t] Shutdown\n".write(to: log, atomically: true, encoding: .utf8)
    check("обычное закрытие не перезапускает", !WindowsSteam.closedAfterUpdate(log, since: .distantPast))
    try? FileManager.default.removeItem(at: log)
    let home = EngineHome(), copy = URL.temporaryDirectory.appending(path: "basalt-wow64-\(UUID().uuidString).dll")
    // Нетронутый файл достаём из архива Wine один раз и держим рядом со сборкой.
    let sample = URL(filePath: ".build/samples/wow64cpu.dll"), wineArchive = home.downloads.appending(path: EngineInstaller.components[0].file)
    if !FileManager.default.fileExists(atPath: sample.path), FileManager.default.fileExists(atPath: wineArchive.path) {
        try FileManager.default.createDirectory(at: sample.deletingLastPathComponent(), withIntermediateDirectories: true)
        let tar = Process()
        tar.executableURL = URL(filePath: "/usr/bin/tar")
        tar.arguments = ["-xf", wineArchive.path, "-C", sample.deletingLastPathComponent().path, "--strip-components", "7", "Wine Staging.app/Contents/Resources/wine/lib/wine/x86_64-windows/wow64cpu.dll"]
        _ = try await tar.finish(within: 60)
    }
    // На чистом Mac, например на GitHub, архива нет. Если он есть, а файл не достался, проверка падает как прежде.
    if FileManager.default.fileExists(atPath: sample.path) || FileManager.default.fileExists(atPath: wineArchive.path) {
        try FileManager.default.copyItem(at: sample, to: copy)
        try Wow64Patch.apply(to: copy)
        check("правка Rosetta совпадает с проверенной", try Data(contentsOf: copy).sha256 == Wow64Patch.patched)
        try Wow64Patch.apply(to: copy)
    } else {
        print("ПРОПУСК правка Rosetta совпадает с проверенной: на этом Mac нет архива Wine")
    }
    try Data("другой файл".utf8).write(to: copy)
    check("незнакомый файл не меняется", (try? Wow64Patch.apply(to: copy)) == nil && (try? Data(contentsOf: copy)) == Data("другой файл".utf8))
    try? FileManager.default.removeItem(at: copy)
    // Режим DirectX 12: поддельный образ не подключается.
    let fakeDisk = URL.temporaryDirectory.appending(path: "basalt-disk-\(UUID().uuidString)"), fakeLib = fakeDisk.appending(path: "Fake/redist/lib")
    for name in ["external/libd3dshared.dylib", "external/D3DMetal.framework/D3DMetal", "wine/x86_64-windows/d3d12.dll", "wine/x86_64-windows/dxgi.dll"] {
        let file = fakeLib.appending(path: name)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: file)
    }
    check("неполный образ не считается набором Apple", DirectX12.findImage(in: fakeDisk) == nil)
    try FileManager.default.createDirectory(at: fakeLib.appending(path: "wine/x86_64-unix"), withIntermediateDirectories: true)
    try Data("x".utf8).write(to: fakeLib.appending(path: "wine/x86_64-unix/d3d12.so"))
    let fakeImage = DirectX12.findImage(in: fakeDisk), empty = EngineHome(root: fakeDisk.appending(path: "home"))
    let refused = DirectX12(home: empty, support: fakeDisk)
    var problem: DirectX12.Problem?
    do { try refused.connect(fakeImage ?? fakeDisk) } catch { problem = error as? DirectX12.Problem }
    check("файлы без подписи Apple отклоняются и не остаются", fakeImage != nil && problem == .notApple && ((try? FileManager.default.contentsOfDirectory(atPath: empty.root.appending(path: "Downloads").path)) ?? []).isEmpty)
    try? FileManager.default.removeItem(at: fakeDisk)
    let played = PlayedSession(line: "Limbo\t1798573965\t600\t590000\t35000\t29\n", ended: Date())
    check("запись игры читается", played?.folder == "limbo" && played?.fps == 59 && played?.seconds == 600 && abs((played?.slowShare ?? 0) - 0.049) < 0.001)
    check("битая запись отбрасывается", PlayedSession(line: "Limbo\t1\t2", ended: Date()) == nil && PlayedSession(line: "", ended: Date()) == nil)
    let diary = URL.temporaryDirectory.appending(path: "basalt-check-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: diary.appending(path: "Played"), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: diary) }
    let alive = ProcessInfo.processInfo.processIdentifier
    for (pid, frames) in [("999991", 100), ("999992", 35000), ("\(alive)", 50)] {
        try "Limbo\t1798573965\t600\t590000\t\(frames)\t0\n".write(to: diary.appending(path: "Played/\(pid).txt"), atomically: true, encoding: .utf8)
    }
    let diarySteam = WindowsSteam(home: EngineHome(root: diary)), taken = diarySteam.takeSessions()
    check("из процессов игры берётся главный, идущая не трогается", taken.count == 1 && taken.first?.fps == 59 && diarySteam.takeSessions().isEmpty && FileManager.default.fileExists(atPath: diary.appending(path: "Played/\(alive).txt").path))
    let config = diary.appending(path: "Bottles/Steam/drive_c/Program Files (x86)/Steam/config/loginusers.vdf"), key = diary.appending(path: "Bottles/Steam/drive_c/users/кто-то/AppData/Local/Steam/local.vdf")
    let cache = diary.appending(path: "Bottles/Steam/drive_c/Program Files (x86)/Steam/appcache/packageinfo.vdf")
    for (file, text) in [(cache, "чужие игры"), (config, "\"users\"\n{\n\t\"1\"\n\t{\n\t\t\"PersonaName\"\t\t\"Имя\"\n\t\t\"RememberPassword\"\t\t\"1\"\n\t\t\"AutoLogin\"\t\t\"1\"\n\t}\n}\n"), (key, "проверка")] {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
    }
    check("сохранённый вход виден", diarySteam.hasSavedLogin)
    let forgot = diarySteam.forgetLogin(), left = try String(contentsOf: config, encoding: .utf8)
    check("после выхода входа нет, имя осталось", forgot && !diarySteam.hasSavedLogin && !FileManager.default.fileExists(atPath: key.path) && !FileManager.default.fileExists(atPath: cache.path) && left.contains("Имя") && !left.contains("\"1\"\n\t\t\"A") && left.components(separatedBy: "\"0\"").count == 3)
    // Удаление Steam: сначала с играми на месте, потом целиком. Вместо Корзины своя папка.
    let shelf = URL.temporaryDirectory.appending(path: "basalt-removal-\(UUID().uuidString)"), own = EngineHome(root: shelf.appending(path: "Basalt")), bin = shelf.appending(path: "Корзина")
    func fill() throws {
        for (file, text) in [(own.wine, "wine"), (own.steam.appending(path: "steam.exe"), "steam"), (own.steam.appending(path: "steamapps/common/Игра/save.dat"), "сохранение"),
                             (own.downloads.appending(path: "wine/a.tar"), "a"), (own.root.appending(path: "played.json"), "[]"), (own.root.appending(path: "Bottles/Test/b"), "b")] {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: file, atomically: true, encoding: .utf8)
        }
        try own.markReady()
    }
    func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: own.root.appending(path: path).path) }
    try fill()
    try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
    let wasReady = own.isReady, weight = own.weigh()
    let common = "C:\\Program Files (x86)\\Steam\\steamapps\\common\\"
    check("остатки игры отличаются от Steam и служб Windows", WindowsSteam.belongsToGame(common + "Crash Bandicoot\\CrashBandicoot.exe -x") && WindowsSteam.belongsToGame("C:\\Launcher.exe") && WindowsSteam.belongsToGame("cof.exe -game cryoffear")
        && !["C:\\Program Files (x86)\\Steam\\steam.exe -silent", "C:\\Program Files (x86)\\Steam\\bin\\cef\\cef.win64\\steamwebhelper.exe --x", "C:\\Program Files (x86)\\Common Files\\Steam\\steamservice.exe", "C:\\windows\\system32\\explorer.exe /desktop",
             "/Users/x/Basalt/Engine/wine/bin/wineserver", common + "Steamworks Shared\\_CommonRedist\\vcredist.exe"].contains(where: WindowsSteam.belongsToGame))
    check("игра с «Crash» в названии остаётся игрой", !WindowsSteam.isHelper(common + "Crash Bandicoot\\CrashBandicoot.exe") && WindowsSteam.isHelper(common + "INSIDE\\UnityCrashHandler64.exe --attach 1"))
    let registry = own.bottle.appending(path: "user.reg"), kept = "WINE REGISTRY Version 2\n\n[Software\\\\Run] 1\n\"Другая\"=\"C:\\\\a.exe\"\n"
    try (kept + "\"Steam\"=\"\\\"C:\\\\Program Files (x86)\\\\Steam\\\\steam.exe\\\" -silent\"\n\n[Software\\\\Valve] 2\n\"Steam\"=\"x\"\n").write(to: registry, atomically: true, encoding: .utf8)
    own.dropAutostart()
    check("Steam уходит из автозагрузки, остальное на месте", try String(contentsOf: registry, encoding: .utf8) == kept + "\n[Software\\\\Valve] 2\n\"Steam\"=\"x\"\n")
    // Прерванная загрузка: считаем и готовые файлы, и начатые.
    let halves = EngineInstaller(home: EngineHome(root: shelf.appending(path: "half")), support: shelf), wine = EngineInstaller.components[0]
    check("без загрузки продолжать нечего", halves.unfinished == nil)
    let piece = shelf.appending(path: "half/Downloads/\(wine.file).part")
    try FileManager.default.createDirectory(at: piece.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(count: 5000).write(to: piece)
    check("прерванная загрузка помнит место", halves.unfinished == DownloadProgress(received: 5000, total: EngineInstaller.downloadSize))
    halves.forgetDownloads()
    check("отменённая загрузка места не занимает", halves.unfinished == nil)
    var binned: [String] = []
    try own.remove(withGames: false) { binned.append($0.lastPathComponent) }
    check("удаление Steam оставляет игры и сохранения", wasReady && weight.program > 0 && weight.games > 0 && !own.isReady && own.keepsGames && binned.isEmpty && !exists("Engine") && !exists("Downloads")
        && exists("Bottles/Steam/drive_c/Program Files (x86)/Steam/steamapps/common/Игра/save.dat") && exists("played.json"))
    try fill()
    var refusedBin = false
    do { try own.remove(withGames: true) { _ in throw CocoaError(.fileWriteNoPermission) } } catch { refusedBin = true }
    check("Корзина отказала: Steam остаётся рабочим", refusedBin && own.isReady)
    try own.remove(withGames: true) { try FileManager.default.moveItem(at: $0, to: bin.appending(path: $0.lastPathComponent)) }
    check("игры уходят в Корзину, чужое не тронуто", !own.isReady && !own.keepsGames && !exists("Bottles/Steam") && !exists("Engine") && exists("Bottles/Test/b") && exists("played.json")
        && FileManager.default.fileExists(atPath: bin.appending(path: "Steam/drive_c/Program Files (x86)/Steam/steamapps/common/Игра/save.dat").path))
    try? FileManager.default.removeItem(at: shelf)
    // Чем кончилась игра: коды пишет Steam, а зависание видно по кадрам.
    let exits = """
    [2026-12-29 21:44:09] AppID 223710 adding PID 2956 as a tracked process "cof.exe"
    [2026-12-29 21:45:00] AppID 223710 no longer tracking PID 2956, exit code -1073741819
    [2026-12-29 21:45:00] AppID 48000 no longer tracking PID 4580, exit code 7
    [2026-12-29 22:47:16] AppID 223710 no longer tracking PID 1452, exit code 0
    [2026-12-29 22:47:16] Remove 223710 from running list
    """
    let calendar = Calendar(identifier: .gregorian)
    func moment(_ hour: Int, _ minute: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 29, hour: hour, minute: minute))! }
    check("коды выхода своей игры и только с её начала", WindowsSteam.exitCodes(in: exits, id: 223710, since: moment(21, 40)) == [-1_073_741_819, 0] && WindowsSteam.exitCodes(in: exits, id: 223710, since: moment(22, 0)) == [0])
    check("падение отличается от обычного выхода", [-1_073_741_819, 3_221_225_477, 3, 0xE06D_7363, 0x8000_0003].allSatisfy(WindowsSteam.isCrash) && ![0, 1, -1, 7, 255, 0xC000_013A].contains(where: WindowsSteam.isCrash))
    // Загрузки: что значат записи Steam и сколько файлов уже на диске.
    let depot = URL.temporaryDirectory.appending(path: "basalt-depot-\(UUID().uuidString)"), apps = depot.appending(path: "steamapps")
    try FileManager.default.createDirectory(at: apps.appending(path: "downloading/10/data"), withIntermediateDirectories: true)
    try "\"libraryfolders\"\n{\n\t\"0\"\n\t{\n\t\t\"path\"\t\t\"\(depot.path)\"\n\t}\n}\n".write(to: apps.appending(path: "libraryfolders.vdf"), atomically: true, encoding: .utf8)
    for (id, flags, received, total) in [(10, 1282, 300, 1000), (20, 1026, 300, 1000), (30, 1282, 1000, 1000), (40, 258, 0, 0), (50, 1286, 5, 1000), (60, 4, 1000, 1000)] {
        try "\"AppState\"\n{\n\t\"appid\"\t\t\"\(id)\"\n\t\"StateFlags\"\t\t\"\(flags)\"\n\t\"BytesToDownload\"\t\t\"\(total)\"\n\t\"BytesDownloaded\"\t\t\"\(received)\"\n\t\"BytesToStage\"\t\t\"2000\"\n}\n".write(to: apps.appending(path: "appmanifest_\(id).acf"), atomically: true, encoding: .utf8)
    }
    // Как у Steam: файл сразу в полный размер, а записано в него немного.
    func stampDay(_ hour: Int, _ minute: Int) -> Date { moment(hour, minute) }
    let hollow = apps.appending(path: "downloading/10/data/big.pak")
    FileManager.default.createFile(atPath: hollow.path, contents: Data(count: 100_000))
    let hole = try FileHandle(forWritingTo: hollow)
    try hole.truncate(atOffset: 500_000_000)
    try hole.close()
    // Пока игра качается, запись Steam стоит на месте. Живое состояние только в журнале, строки настоящие.
    let events = apps.deletingLastPathComponent().appending(path: "logs/content_log.txt"), diaryLog = DownloadLog(steam: depot)
    try FileManager.default.createDirectory(at: events.deletingLastPathComponent(), withIntermediateDirectories: true)
    func tell(_ lines: [String]) throws {
        let old = (try? String(contentsOf: events, encoding: .utf8)) ?? ""
        try (old + lines.map { "[2026-12-31 16:22:07] \($0)\n" }.joined()).write(to: events, atomically: false, encoding: .utf8)
    }
    let earlier = Date(timeIntervalSince1970: 0)
    func look(_ opened: Date?) -> [Int: SteamDownload] { Steam(root: depot).downloads(diaryLog, opened: opened) }
    try tell(["Loaded 6 apps from install folder \"C:\\a\".", "AppID 10 state changed : Update Required,Update Queued,Update Running,", "AppID 10 App update changed : Running Update,"])
    check("загрузка: Steam готовится", look(earlier)[10]?.stage == .preparing)
    try tell(["AppID 10 update started : download 200/900, store 0/0, reuse 0/0, delta 0/0, stage 400/1900 ", "AppID 10 App update changed : Running Update,Downloading,Staging,", "AppID 10 App update changed : Running Update,",
              "AppID 40 App update changed : Running Update,Reconfiguring,", "AppID 30 App update changed : Running Update,Committing,"])
    let found = look(earlier)
    check("загрузка идёт, готовится, раскладывает, стоит", found[10]?.stage == .downloading && found[40]?.stage == .preparing && found[30]?.stage == .installing && found[20]?.stage == .stopped)
    check("точное число Steam складывается с общими библиотеками", found[10]?.received == 300 && found[10]?.total == 1000 && found[10]?.staged == 500 && found[10]?.stageTotal == 2000)
    // Настоящие строки загрузки GTA: точное число на паузе было 1265 МБ, а последняя строка скорости пришла за 47 секунд до неё.
    var replay: [Int: DownloadLog.State] = [:]
    DownloadLog.apply("""
    [2026-12-31 16:25:27] AppID 12120 update started : download 1981429760/4035644016, store 0/0, reuse 0/0, delta 0/0, stage 2170989321/4923455331 
    [2026-12-31 16:25:27] AppID 12120 App update changed : Running Update,Downloading,Staging,
    [2026-12-31 16:26:00] Current download rate: 48.198 Mbps
    [2026-12-31 16:27:01] Current download rate: 53.778 Mbps
    [2026-12-31 16:28:02] Current download rate: 49.800 Mbps

    """[...], to: &replay)
    let meteredLoad = replay[12120].map { Double($0.extra) + $0.rate * 47 } ?? 0
    check(String(format: "скорость из журнала сходится с точным числом: %.0f из 1265 МБ", meteredLoad / 1e6), abs(meteredLoad / 1_265_305_184 - 1) < 0.02)
    try tell(["AppID 10 App update changed : Running Update,Downloading,Staging,Stopping,", "AppID 10 App update changed : None", "AppID 10 state changed : Update Required,Update Queued,Update Started, (Suspended)"])
    check("пауза видна сразу, а пока Steam занят другой игрой, это очередь", look(earlier)[10]?.stage == .stopped && look(earlier)[10]?.isQueued == true)
    try tell(["AppID 10 App update changed : Running Update,Downloading,Staging,"])
    check("Steam закрыт: ничего не качается, что бы ни было в журнале", look(earlier)[10]?.stage == .downloading && look(nil)[10]?.stage == .stopped)
    check("Steam убили и открыли заново: старая загрузка не оживает", look(Date(timeIntervalSinceNow: 86_400 * 3650))[10]?.stage == .stopped)
    try tell(["Loaded 7 apps from install folder \"D:\\b\"."])
    check("добавили папку с играми: загрузка идёт дальше", look(earlier)[10]?.stage == .downloading)
    try tell(["Client version: 1797911173"])
    check("новый запуск Steam начинает с чистого листа", look(earlier)[10]?.stage == .stopped)
    check("вход прошлого запуска не считается", WindowsSteam.connectionState(in: "[2026-12-29 21:00:00] [Logged On, 4, 7] a\n", since: stampDay(21, 5)) == nil && WindowsSteam.connectionState(in: "[2026-12-29 21:06:00] [Logged On, 4, 7] a\n", since: stampDay(21, 5)) == "Logged On")
    check("обновления готовых игр загрузкой не считаются", found[50] == nil && found[60] == nil)
    check("на диске считаем только записанное: \(found[10]?.written ?? -1)", found[10]?.written.map { $0 >= 100_000 && $0 < 1_000_000 } == true && found[20]?.written == nil)
    try? FileManager.default.removeItem(at: depot)
    // Окно входа: обычный запуск, запуск после установки 31 декабря (окна не было) и 30 декабря (окно пропало после перезапуска браузера).
    func stamp(_ hour: Int, _ minute: Int, _ second: Int) -> Date { moment(hour, minute) + Double(second) }
    let browser = """
    [2026-12-29 15:21:19] Started webhelper process 520
    [2026-12-29 15:21:40] Restart webhelper process, counter 2
    [2026-12-29 15:21:40] Started webhelper process 1148
    [2026-12-29 15:22:26] Started webhelper process 384
    [2026-12-29 15:22:40] PopupHTMLWindow: idx:131073 handle:65536
    """
    let lost = """
    [2026-12-29 21:20:43] Started webhelper process 520
    [2026-12-29 21:21:02] PopupHTMLWindow: idx:131073 handle:65536
    [2026-12-29 21:21:08] Started webhelper process 1360
    [2026-12-29 21:21:14] PopupHTMLWindow: idx:131073 handle:65536
    [2026-12-29 21:21:19] Started webhelper process 1872
    """
    let stuck = browser.split(separator: "\n").prefix(3).joined(separator: "\n")
    check("окно входа видно", WindowsSteam.window(pages: browser, login: "", since: stamp(15, 22, 26)) == .shown
        && WindowsSteam.window(pages: "[2026-12-29 15:22:26] Started webhelper process 384", login: "[2026-12-29 15:22:40] [ None ] SetLoginState: WaitingForCredentials - OK", since: stamp(15, 22, 26)) == .shown)
    check("окно не появилось: ждём с первого браузера", WindowsSteam.window(pages: stuck, login: "", since: stamp(15, 21, 17)) == .loading(since: stamp(15, 21, 19), restarted: stamp(15, 21, 40)))
    check("окно пропало вместе с браузером: ждём с перезапуска", WindowsSteam.window(pages: lost, login: "", since: stamp(21, 20, 41)) == .loading(since: stamp(21, 21, 19), restarted: stamp(21, 21, 19)))
    let slow = SteamWindow.loading(since: stamp(15, 0, 0)), broken = SteamWindow.loading(since: stamp(15, 0, 0), restarted: stamp(15, 0, 20))
    check("медленному окну даём минуту, а после перезапуска браузера полминуты", !slow.isStuck(at: stamp(15, 0, 59), patience: 60) && slow.isStuck(at: stamp(15, 1, 0), patience: 60)
        && !broken.isStuck(at: stamp(15, 0, 49), patience: 60) && broken.isStuck(at: stamp(15, 0, 50), patience: 60) && !SteamWindow.preparing.isStuck(at: .distantFuture, patience: 60) && !SteamWindow.shown.isStuck(at: .distantFuture, patience: 60))
    check("Steam обновляется, браузера ещё нет, прошлый запуск не считается", WindowsSteam.window(pages: browser, login: "", since: stamp(16, 0, 0)) == .preparing && WindowsSteam.window(pages: "", login: "", since: stamp(16, 0, 0)) == .preparing)
    func watch(_ steps: [(Int?, Bool, Double)]) -> [Bool] { var hang = HangWatch(); return steps.map { hang.add(frames: $0.0, isInFront: $0.1, at: .init(timeIntervalSince1970: $0.2)); return hang.isHung } }
    check("игра без новых кадров 15 секунд зависла, а потом отвисла", watch([(100, true, 0), (400, true, 5), (400, true, 10), (400, true, 15), (400, true, 20), (400, false, 25), (700, true, 30)]) == [false, false, false, false, true, true, false])
    check("свёрнутая, ещё не открывшаяся и проспавшая сон Mac не зависли", !watch([(9, true, 0), (9, false, 5), (9, false, 10), (9, false, 15), (9, false, 20), (9, true, 25)]).contains(true)
        && !watch([(nil, true, 0), (nil, true, 10), (nil, true, 20), (nil, true, 30)]).contains(true) && !watch([(9, true, 0), (9, true, 5), (9, true, 3600), (9, true, 3605)]).contains(true))
    var meter = SpeedMeter()
    check("скорость сразу не показываем", meter.add(0, at: 0) == nil && meter.add(500_000, at: 0.5) == nil)
    check("скорость считается", meter.add(2_000_000, at: 2) == 1_000_000)
    for second in 3...30 { _ = meter.add(2_000_000 + Int64(second - 2) * 5_000_000, at: Double(second)) }
    check("старая скорость забывается", meter.add(147_000_000, at: 31).map { abs($0 - 5_000_000) < 1 } == true)
    meter.restart()
    check("при переходе к следующему файлу скорость не мигает", meter.add(150_000_000, at: 32).map { abs($0 - 5_000_000) < 1 } == true)
    let state = DownloadProgress(received: 100_000_000, total: 300_000_000, speed: 5_000_000)
    check("доля и время", abs(state.part - 1 / 3) < 0.001 && state.secondsLeft == 40 && DownloadProgress(received: 1, total: 2).secondsLeft == nil)
    let pages = diary.appending(path: "Logs"), journal = Journal(folder: pages), page = pages.appending(path: "basalt.log")
    func read() -> String { journal.flush(); return (try? String(contentsOf: page, encoding: .utf8)) ?? "" }
    journal.note("проверка", "до включения")
    check("выключенный журнал ничего не пишет", read().isEmpty && !FileManager.default.fileExists(atPath: page.path))
    try FileManager.default.createDirectory(at: pages, withIntermediateDirectories: true)
    let ancient = pages.appending(path: "old_dxgi.log")
    try "x".write(to: ancient, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.modificationDate: Date() - 20 * 86_400], ofItemAtPath: ancient.path)
    journal.isOn = true
    check("старые файлы убираются", !FileManager.default.fileExists(atPath: ancient.path))
    journal.hide("ТайныйИгрок")
    journal.fail("проверка", "путь /Users/ivan.petrov/Library и C:\\users\\ivan\\x, 76561190000000001 [U:1:123456] тайныйигрок me@mail.com https://a.b/c?token=123&x=1", URLError(.timedOut))
    let written = read()
    check("личное вырезано", !["ivan", "7656119", "123456", "йИгрок", "йигрок", "me@mail", "token"].contains { written.contains($0) } && written.contains("/Users/…/Library") && written.contains("NSURLErrorDomain -1001"))
    for index in 0..<9000 { journal.note("проверка", "строка \(index) " + String(repeating: "а", count: 60)) }
    let big = read(), old = (try? String(contentsOf: pages.appending(path: "basalt.old.log"), encoding: .utf8)) ?? ""
    check("журнал не растёт бесконечно", big.contains("строка 8999") && !old.isEmpty && old.utf8.count + big.utf8.count < 2_100_000)
    // Открыты две копии Basalt: пишут в один журнал вперемешку, и он переполняется на ходу.
    let shared = diary.appending(path: "Shared"), copies = [Journal(folder: shared), Journal(folder: shared)]
    for copy in copies { copy.isOn = true }
    for index in 0..<9000 {
        copies[index % 2].note("проверка", "копия \(index) " + String(repeating: "б", count: 40 + index % 30))
        if index % 100 == 0 { for copy in copies { copy.flush() } }
    }
    for copy in copies { copy.flush() }
    let both = ["basalt.old.log", "basalt.log"].map { (try? Data(contentsOf: shared.appending(path: $0))) ?? Data() }
    let entries = both.flatMap { String(decoding: $0, as: UTF8.self).split(separator: "\n") }
    let numbers = entries.compactMap { line in line.range(of: "копия ").flatMap { Int(line[$0.upperBound...].prefix { $0.isNumber }) } }
    let whole = entries.allSatisfy { $0.hasPrefix("20") && $0.hasSuffix("б") && !$0.contains("\u{FFFD}") }
    check("две копии Basalt не портят журнал друг другу: строк \(entries.count)", whole && numbers.count == entries.count && Set(numbers).count == numbers.count && Set(numbers).isSuperset(of: 5000..<9000) && both.allSatisfy { $0.count < 1_010_000 })
    let crash = diary.appending(path: "Basalt-1.ips")
    try "{\"crashReporterKey\" : \"AAAA-1\", \"path\":\"/Users/ivan/x\", \"reason\":\"SIGTRAP\"}".write(to: crash, atomically: true, encoding: .utf8)
    try "ошибка графики в /Users/ivan/game".write(to: pages.appending(path: "game_d3d11.log"), atomically: true, encoding: .utf8)
    try "окно Steam".write(to: pages.appending(path: "steam_dxgi.log"), atomically: true, encoding: .utf8)
    let archive = try journal.makeReport(system: "Mac /Users/ivan/y", crash: crash, problem: "игра: Проба, пишите me@mail.com"), list = Process(), pipe = Pipe()
    (list.executableURL, list.arguments, list.standardOutput) = (URL(filePath: "/usr/bin/unzip"), ["-p", archive.path], pipe)
    try list.run()
    let packed = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    check("в отчёте об игре есть рассказ и сообщения графики, но не окон Steam", packed.contains("игра: Проба") && packed.contains("ошибка графики") && !packed.contains("окно Steam") && !packed.contains("me@mail"))
    check("отчёт собран и тоже без личного", packed.contains("строка 8999") && packed.contains("SIGTRAP") && !packed.contains("ivan") && !packed.contains("AAAA-1"))
    try? FileManager.default.removeItem(at: archive.deletingLastPathComponent())
    journal.isOn = false
    journal.note("проверка", "после выключения")
    check("после выключения записей нет", !read().contains("после выключения"))
    journal.erase()
    check("журнал стирается целиком", try FileManager.default.contentsOfDirectory(atPath: pages.path).isEmpty)
    check("игра без полного пути узнаётся", WindowsSteam.isRelative("cof.exe -game cryoffear") && !WindowsSteam.isRelative("c:\\windows\\services.exe") && !WindowsSteam.isRelative("--type=gpu")
        && WindowsSteam.gameFolder(in: "/a/steamapps/common/Cry of Fear/bin") == "cry of fear" && WindowsSteam.gameFolder(in: "/a/Steam") == nil)
    let marked = diary.appending(path: "marked.dylib"), placed = diary.appending(path: "placed.dylib"), label = Data("0083;00000000;Safari;".utf8)
    try "библиотека".write(to: marked, atomically: true, encoding: .utf8)
    _ = label.withUnsafeBytes { setxattr(marked.path, "com.apple.quarantine", $0.baseAddress, $0.count, 0, 0) }
    try EngineHome.place(marked, at: placed)
    check("метка «из интернета» не переходит в движок", getxattr(marked.path, "com.apple.quarantine", nil, 0, 0, 0) > 0 && getxattr(placed.path, "com.apple.quarantine", nil, 0, 0, 0) < 0
        && (try? String(contentsOf: placed, encoding: .utf8)) == "библиотека")
    check("имя значения Unity", UnityGame.valueName("Screenmanager Resolution Width") == "Screenmanager Resolution Width_h182942802")
    let unity = UnityGame(company: "Walnut LLC", product: "CASE: Animatronics")
    let small = unity.registryFile(scale: 0.67, screen: (1710, 1112)), full = unity.registryFile(scale: 1, screen: (1710, 1112))
    check("уменьшенный размер", small.contains("Use Native_h1405027254\"=dword:00000000") && small.contains("dword:0000047a") && small.contains("[HKEY_CURRENT_USER\\Software\\Walnut LLC\\CASE: Animatronics]"))
    check("родной размер", full.contains("Use Native_h1405027254\"=dword:00000001") && full.contains("dword:000006ae") && full.contains("dword:00000458"))
case "status":
    let home = EngineHome(), steam = WindowsSteam(home: home), start = Date()
    print("движок готов: \(home.isReady), \(steam.status())")
    print(String(format: "опрос занял %.1f мс", Date().timeIntervalSince(start) * 1000))
    let library = Steam(root: home.steam, drive: home.drive)
    print("игр в движке:", library.installs(), library.installFolders())
    let log = DownloadLog(steam: home.steam), reading = Date(), loads = library.downloads(log, opened: steam.status().opened)
    print(String(format: "загрузки, прочитаны за %.0f мс:", Date().timeIntervalSince(reading) * 1000), loads)
case "downloads":
    // enginecheck downloads open|pause|resume: загрузки настоящего Steam от Basalt
    let steam = WindowsSteam(home: EngineHome()), status = steam.status()
    print("Steam открыт: \(status.isRunning), вход: \(status.isSignedIn)")
    switch arguments.last {
    case "open": steam.showDownloads(isRunning: status.isRunning)
    case "pause": steam.enableDownloads(false, isRunning: status.isRunning)
    case "resume": steam.enableDownloads(true, isRunning: status.isRunning)
    default: exit(2)
    }
    try await Task.sleep(for: .seconds(8))
case "scale":
    // enginecheck scale <папка игры> <доля>: размер картинки Unity-игры, как это делает приложение
    let list = Array(arguments), steam = WindowsSteam(home: EngineHome())
    await steam.applyScale(Double(list[2])!, folder: list[1], screen: (1710, 1112))
    print((try? String(contentsOf: EngineHome().root.appending(path: "scaled.txt"), encoding: .utf8)) ?? "нет списка")
case "screen":
    // enginecheck screen <папка> <ширина> <высота>: размер экрана для игр, как это делает приложение; 0 0 возвращает настоящий
    let list = Array(arguments), steam = WindowsSteam(home: EngineHome(root: URL(filePath: list[1]))), width = Int(list[2])!, height = Int(list[3])!
    let done = await steam.setScreen(width > 0 ? (width, height) : nil)
    print(done ? "готово" : "не вышло", "уменьшен: \(steam.hasSmallScreen)")
case "advice":
    // enginecheck advice <запись .trace>...: что Basalt посоветовал бы после такой игры
    for file in arguments.dropFirst() {
        let facts = PlayFacts(FrameTrace(text: (try? String(contentsOfFile: file, encoding: .utf8)) ?? ""))
        print(URL(filePath: file).lastPathComponent, facts.map { "FPS \($0.low)–\($0.middle)–\($0.high), совет: \($0.advice(canShrink: true, canLimit: true)?.rawValue ?? "нет")" } ?? "игра короткая")
    }
case "kinds":
    // enginecheck kinds: на каком движке каждая установленная игра и как её можно открывать
    let home = EngineHome()
    for (id, name) in Steam(root: home.steam, drive: home.drive).installFolders().sorted(by: { $0.value < $1.value }) {
        let kind = GameKind(folder: home.gameFolder(name))
        print(id, name, kind?.rawValue ?? "движок незнаком", kind?.windowModes.map(\.rawValue) ?? [])
    }
case "leftovers":
    // enginecheck leftovers: что нашлось бы при удалении каждой игры. Только смотрит
    let home = EngineHome(), library = Steam(root: home.steam, drive: home.drive), names = library.installNames()
    for (id, folder) in library.installFolders().sorted(by: { $0.value < $1.value }) where id != 228980 {
        let found = GameLeftovers(id: id, name: names[id] ?? folder, folder: folder, home: home)
        print(folder, "| сохранения:", found.saves, found.savesSize, "байт | облако:", found.isInCloud, "| временные:", found.temporary, "| реестр:", found.registry ?? "нет", "| папка пуста:", GameLeftovers.isEmptyShell(home.gameFolder(folder)))
    }
case "sweep":
    // enginecheck sweep <папка Basalt> <номер> <название> <папка игры>: полная уборка на отдельной копии. Настоящую папку не принимает
    let list = Array(arguments), root = URL(filePath: list[1])
    guard root.resolvingSymlinksInPath().path != EngineHome.standard.resolvingSymlinksInPath().path else { print("только на копии"); exit(2) }
    let home = EngineHome(root: root), left = GameLeftovers(id: Int(list[2])!, name: list[3], folder: list[4], home: home)
    print("нашлось:", left.saves, left.registry ?? "нет")
    try FileManager.default.removeItem(at: home.steam.appending(path: "steamapps/appmanifest_\(left.id).acf"))
    print("в Корзине:", try await left.sweep(home, isClean: true, others: [])?.path ?? "ничего")
case "close-window":
    WindowsSteam(home: EngineHome()).closeWindow()
    try await Task.sleep(for: .milliseconds(300))
case "fonts":
    let home = EngineHome()
    EngineInstaller(home: home, support: home.engine).linkFonts()
    let folder = home.drive.appending(path: "windows/Fonts")
    let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".ttf") }
    let broken = names.filter { !FileManager.default.fileExists(atPath: folder.appending(path: $0).path) }
    check("шрифтов в среде Windows: \(names.count), битых ссылок: \(broken.count)", names.count >= 30 && broken.isEmpty)
case "report":
    // enginecheck report: собирает отчёт из настоящих журналов и ищет в нём личное. Сами имена не печатает.
    let home = EngineHome(), names = [Steam(), Steam(root: home.steam, drive: home.drive)].flatMap { (try? $0.accounts()) ?? [] }.flatMap { [$0.displayName, $0.loginName, String($0.id)] }
    for name in names { Journal.shared.hide(name) }
    let archive = try Journal.shared.makeReport(system: "проверка\n", crash: nil), list = Process(), pipe = Pipe()
    (list.executableURL, list.arguments, list.standardOutput) = (URL(filePath: "/usr/bin/unzip"), ["-p", archive.path], pipe)
    try list.run()
    let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).lowercased()
    let found = (names + [NSUserName(), NSFullUserName()]).filter { $0.count > 2 && text.contains($0.lowercased()) }
    check("в отчёте на \(text.utf8.count / 1000) КБ личного нет, искал \(names.count + 2) имён, нашлось \(found.count)", found.isEmpty && !text.isEmpty)
    try? FileManager.default.removeItem(at: archive.deletingLastPathComponent())
case "download":
    // enginecheck download <адрес> <файл> <байт> <сумма>: загрузчик отдельно, например с сервера, который рвёт связь
    let list = Array(arguments)
    guard list.count == 5, let url = URL(string: list[1]), let bytes = Int64(list[3]) else { exit(2) }
    let target = URL(filePath: list[2]), largest = Locked(Int64(0)), backwards = Locked(false)
    let item = Component(name: "проверка", source: url, file: target.lastPathComponent, bytes: bytes, sha256: list[4])
    do {
        try await Component.fetch([item], into: target.deletingLastPathComponent()) { progress in
            largest.with { top in
                if progress.received < top { backwards.with { $0 = true } }
                top = max(top, progress.received)
            }
        }
        check("файл скачан целиком, ход не идёт назад", item.isIntact(target) && !backwards.with { $0 } && largest.with { $0 } == bytes)
    } catch { check("загрузка: \(error)", false) }
case "steam":
    // Открывает Steam тем же кодом, что и приложение, ждёт окна входа и закрывает.
    let steam = WindowsSteam(home: EngineHome())
    check("до запуска Steam закрыт", !steam.status().isRunning)
    steam.start()
    let started = Date()
    var seen = false
    while Date().timeIntervalSince(started) < 40, !seen {
        try await Task.sleep(for: .seconds(1))
        seen = steam.status().isRunning && ["Connected", "Connecting", "Logged Off", "Logged On"].contains(steam.lastConnectionState() ?? "")
            && Date().timeIntervalSince(started) > 15
    }
    check("Steam запущен", seen)
    print("      ", steam.status(), steam.lastConnectionState() ?? "нет состояния")
    await steam.quit()
    try await Task.sleep(for: .seconds(6))
    check("Steam закрылся", !steam.status().isRunning)
case "dx12":
    // enginecheck dx12 <папка Basalt> <библиотеки> [connect|disconnect]: режим DirectX 12 тем же кодом, что в приложении
    let list = Array(arguments)
    guard list.count >= 3 else { exit(2) }
    let home = EngineHome(root: URL(filePath: list[1])), twelve = DirectX12(home: home, support: URL(filePath: list[2])), start = Date()
    print("образ:", DirectX12.findImage()?.path ?? "не открыт", "режим:", twelve.version ?? "не подключён")
    if list.count == 5, list[3] == "install" {
        // enginecheck dx12 <папка Basalt> <библиотеки> install <образ с сайта Apple>
        do {
            try await twelve.install(from: URL(filePath: list[4]))
            check(String(format: "установлен из образа за %.1f с, версия \(twelve.version ?? "нет")", Date().timeIntervalSince(start)), twelve.version == DirectX12.version)
        } catch { check("образ отклонён: \(error)", false) }
        check("временные образы закрыты и убраны", !FileManager.default.fileExists(atPath: home.downloads.appending(path: "directx12.open").path))
    } else if list.last == "connect" {
        guard let image = DirectX12.findImage() else { exit(2) }
        try twelve.connect(image)
        check(String(format: "подключён за %.1f с, версия \(twelve.version ?? "нет")", Date().timeIntervalSince(start)), twelve.version == "3.0")
        let before = try FileManager.default.attributesOfItem(atPath: home.engine.appending(path: "dx12").path)[.creationDate] as? Date
        try twelve.refresh()
        check("без причины не пересобирается", try FileManager.default.attributesOfItem(atPath: home.engine.appending(path: "dx12").path)[.creationDate] as? Date == before)
    } else if list.last == "refresh" {
        try twelve.refresh()
        let name = "wine/lib/wine/x86_64-windows/kernel32.dll"
        let numbers = try ["", "dx12/"].map { try FileManager.default.attributesOfItem(atPath: home.engine.appending(path: $0 + name).path)[.systemFileNumber] as? Int }
        check(String(format: "обновлён за %.1f с, системные библиотеки общие", Date().timeIntervalSince(start)), numbers[0] != nil && numbers[0] == numbers[1])
    } else if list.last == "disconnect" {
        try twelve.disconnect()
        check("отключён", twelve.version == nil)
    }
case "install":
    let list = Array(arguments)
    guard list.count == 3 else { exit(2) }
    let home = EngineHome(root: URL(filePath: list[1]))
    let start = Date()
    do {
        try await EngineInstaller(home: home, support: URL(filePath: list[2])).install { step, progress in
            print(String(format: "%5.1f с", Date().timeIntervalSince(start)), step.rawValue, progress.map { "\(Int($0.part * 100))% \(Int(($0.speed ?? 0) / 1000)) КБ/с, осталось \(Int($0.secondsLeft ?? -1)) с" } ?? "")
        }
        check("движок установлен", home.isReady)
    } catch { check("установка: \(error.localizedDescription)", false) }
case "first":
    // Первый запуск целиком: загрузка, установка, настоящий Steam до окна входа и его закрытие. Окно Steam ненадолго появится.
    let list = Array(arguments)
    guard list.count == 3 else { exit(2) }
    let home = EngineHome(root: URL(filePath: list[1])), steam = WindowsSteam(home: home), start = Date()
    func time() -> String { "\(Int(-start.timeIntervalSinceNow)) с" }
    try await EngineInstaller(home: home, support: URL(filePath: list[2])).install { _, _ in }
    check("скачан и поставлен с нуля, \(time())", home.isReady && steam.load().count > 0)
    check("архивы после установки убраны", (try? FileManager.default.subpathsOfDirectory(atPath: home.downloads.path))?.isEmpty ?? true)
    steam.showWindow(isRunning: false)
    let page = home.steam.appending(path: "logs/steamui_login.txt")
    func waits() -> Bool { (try? String(contentsOf: page, encoding: .utf8))?.contains("WaitingForCredentials") == true }
    var seen: [Int64] = []
    for _ in 0..<260 where !waits() {
        if let now = steam.status().update, now.received != seen.last { seen.append(now.received) }
        try await Task.sleep(for: .seconds(1))
    }
    check("ход обновления Steam виден, отметок \(seen.count)", seen.count > 5)
    let copies = steam.commands().filter { $0.1.lowercased().hasPrefix("c:\\program files (x86)\\steam\\steam.exe") }.count
    check("Steam дошёл до окна входа, \(time()), копий: \(copies)", copies == 1 && waits() && steam.status().isRunning && !steam.status().hasSavedLogin)
    try await Task.sleep(for: .seconds(8))
    print("       занимает", steam.load().memory / 1_000_000, "МБ, процессов", steam.load().count)
    await steam.quitCompletely()
    try await Task.sleep(for: .seconds(2))
    check("Steam закрыт вместе со всеми процессами, \(time())", steam.load().count == 0 && !steam.status().isRunning)
case "leftovers":
    // Настоящие процессы Windows в отдельной папке: что остаётся после игры и что закрывается.
    let list = Array(arguments)
    guard list.count == 3 else { exit(2) }
    let home = EngineHome(root: URL(filePath: list[1])), steam = WindowsSteam(home: home), start = Date()
    try await EngineInstaller(home: home, support: URL(filePath: list[2])).install { _, _ in }
    // Вместо игры и Steam копии «Блокнота»: он работает, пока не закроют.
    let notepad = home.drive.appending(path: "windows/system32/notepad.exe"), games = home.gameFolder("Проба")
    let real = home.steam.appending(path: "steam.exe")
    try FileManager.default.createDirectory(at: games, withIntermediateDirectories: true)
    for file in [games.appending(path: "game.exe"), games.appending(path: "UnityCrashHandler64.exe"), home.drive.appending(path: "Launcher.exe"), real] {
        try? FileManager.default.removeItem(at: file)
        try FileManager.default.copyItem(at: notepad, to: file)
    }
    func open(_ path: String) async throws {
        try home.makeProcess([path]).run()
        for _ in 0..<40 where !steam.commands().contains(where: { $0.1.lowercased().hasPrefix(path.lowercased()) }) { try await Task.sleep(for: .milliseconds(500)) }
    }
    try await open("C:\\Program Files (x86)\\Steam\\steam.exe")
    try await Task.sleep(for: .seconds(2))
    let from = Date()
    for path in ["C:\\Launcher.exe", "C:\\Program Files (x86)\\Steam\\steamapps\\common\\Проба\\UnityCrashHandler64.exe", "C:\\Program Files (x86)\\Steam\\steamapps\\common\\Проба\\game.exe"] { try await open(path) }
    check("игра видна", steam.status().isRunning && steam.status().runningFolder == "проба")
    for (pid, command) in steam.commands() where command.lowercased().contains("game.exe") { kill(pid, SIGKILL) }
    try await Task.sleep(for: .seconds(2))
    check("сборщик сбоев за игру не считается", steam.status().runningFolder == nil && steam.leftovers(of: DateInterval(start: from - 1, end: Date())).count == 2)
    let removed = await steam.clean(after: DateInterval(start: from - 1, end: Date())), after = steam.load()
    check("остатки игры закрыты: \(removed), Steam и службы работают: \(after.count), \(after.memory / 1_000_000) МБ", removed == 2 && steam.status().isRunning && steam.leftovers(of: DateInterval(start: from - 1, end: Date())).isEmpty && after.count > 3)
    // «Блокнот» просьбу Steam закрыться не поймёт, поэтому закрываем сразу службы.
    await home.stop()
    try await Task.sleep(for: .seconds(1))
    check("после закрытия Steam процессов Windows нет: \(steam.load().count), всего \(Int(-start.timeIntervalSinceNow)) с", steam.load().count == 0)
case "ending":
    // enginecheck ending <папка> <библиотеки> <зависшая.exe> <падающая.exe>: как «Завершить игру» закрывает настоящие программы Windows
    let list = Array(arguments)
    guard list.count == 5 else { exit(2) }
    let home = EngineHome(root: URL(filePath: list[1])), steam = WindowsSteam(home: home), games = home.gameFolder("Проба")
    try await EngineInstaller(home: home, support: URL(filePath: list[2])).install { _, _ in }
    try FileManager.default.createDirectory(at: games, withIntermediateDirectories: true)
    for (name, source) in [("game.exe", home.drive.appending(path: "windows/system32/notepad.exe")), ("UnityCrashHandler64.exe", home.drive.appending(path: "windows/system32/notepad.exe")), ("hung.exe", URL(filePath: list[3])), ("crash.exe", URL(filePath: list[4]))] {
        try? FileManager.default.removeItem(at: games.appending(path: name))
        try FileManager.default.copyItem(at: source, to: games.appending(path: name))
    }
    @MainActor func open(_ name: String) async throws -> Process {
        let process = home.makeProcess(["C:\\Program Files (x86)\\Steam\\steamapps\\common\\Проба\\\(name)"])
        try process.run()
        for _ in 0..<40 where !steam.commands().contains(where: { $0.1.lowercased().contains(name.lowercased()) }) && process.isRunning { try await Task.sleep(for: .milliseconds(250)) }
        try await Task.sleep(for: .seconds(2))
        return process
    }
    for (name, expected, limit) in [("game.exe", WindowsSteam.Ending.closed, 8.0), ("hung.exe", .forced, 20)] {
        _ = try await open("UnityCrashHandler64.exe")
        _ = try await open(name)
        let isSeen = steam.status().runningFolder == "проба", start = Date()
        let result = await steam.endGame("проба", since: Date() - 60)
        let seconds = Date().timeIntervalSince(start)
        check(String(format: "\(name): \(result) за %.1f с", seconds), isSeen && result == expected && seconds < limit && steam.status().runningFolder == nil)
        for (pid, command) in steam.commands() where WindowsSteam.isHelper(command) { kill(pid, SIGKILL) }
        try await Task.sleep(for: .seconds(1))
    }
    let crash = try await open("crash.exe")
    check("упавшая программа не висит, код \(crash.isRunning ? -1 : crash.terminationStatus)", !crash.isRunning && crash.terminationStatus != 0)
    await home.stop()
    try await Task.sleep(for: .seconds(1))
    check("процессов Windows не осталось", steam.load().count == 0)
case "cycle":
    // Поставить, удалить без игр, поставить снова, удалить всё. Настоящий Wine, но в отдельной папке.
    let list = Array(arguments)
    guard list.count == 3 else { exit(2) }
    let home = EngineHome(root: URL(filePath: list[1])), start = Date(), bin = URL(filePath: list[1] + "-bin")
    let installer = EngineInstaller(home: home, support: URL(filePath: list[2]))
    func time() -> String { String(format: "%.0f с", Date().timeIntervalSince(start)) }
    do {
        try await installer.install { _, _ in }
        check("поставлен с нуля, \(time())", home.isReady)
        let save = home.gameFolder("Проба").appending(path: "save.dat")
        try FileManager.default.createDirectory(at: save.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "сохранение".write(to: save, atomically: true, encoding: .utf8)
        await home.stop()
        try home.remove(withGames: false)
        check("удалён, игра на месте, \(time())", !home.isReady && home.keepsGames && FileManager.default.fileExists(atPath: save.path))
        // Файлы загрузки удалились вместе с программой: в проверке берём их копию, а не качаем заново.
        try FileManager.default.copyItem(at: URL(filePath: list[1] + "-downloads"), to: home.downloads)
        try await installer.install { _, _ in }
        check("поставлен снова, игра подхватилась, \(time())", home.isReady && FileManager.default.fileExists(atPath: save.path))
        await home.stop()
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try home.remove(withGames: true) { try FileManager.default.moveItem(at: $0, to: bin.appending(path: $0.lastPathComponent)) }
        check("удалён целиком, \(time())", !home.isReady && !home.keepsGames && !FileManager.default.fileExists(atPath: home.drive.path))
        try await Task.sleep(for: .seconds(3))
        check("Windows не вернул файлы обратно", !FileManager.default.fileExists(atPath: home.drive.path))
    } catch { check("цикл: \(error)", false) }
default:
    print("enginecheck unit | status | cycle <папка> <библиотеки> | install <папка> <библиотеки>")
}
exit(failures == 0 ? 0 : 1)
