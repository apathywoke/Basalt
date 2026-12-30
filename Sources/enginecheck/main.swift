import Foundation
import SteamLibrary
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
    let sample = URL(filePath: ".build/samples/wow64cpu.dll")
    if !FileManager.default.fileExists(atPath: sample.path) {
        try FileManager.default.createDirectory(at: sample.deletingLastPathComponent(), withIntermediateDirectories: true)
        let tar = Process()
        tar.executableURL = URL(filePath: "/usr/bin/tar")
        tar.arguments = ["-xf", home.downloads.appending(path: EngineInstaller.components[0].file).path, "-C", sample.deletingLastPathComponent().path, "--strip-components", "7", "Wine Staging.app/Contents/Resources/wine/lib/wine/x86_64-windows/wow64cpu.dll"]
        _ = try await tar.finish(within: 60)
    }
    try FileManager.default.copyItem(at: sample, to: copy)
    try Wow64Patch.apply(to: copy)
    check("правка Rosetta совпадает с проверенной", try Data(contentsOf: copy).sha256 == Wow64Patch.patched)
    try Wow64Patch.apply(to: copy)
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
    let crash = diary.appending(path: "Basalt-1.ips")
    try "{\"crashReporterKey\" : \"AAAA-1\", \"path\":\"/Users/ivan/x\", \"reason\":\"SIGTRAP\"}".write(to: crash, atomically: true, encoding: .utf8)
    let archive = try journal.makeReport(system: "Mac /Users/ivan/y", crash: crash), list = Process(), pipe = Pipe()
    (list.executableURL, list.arguments, list.standardOutput) = (URL(filePath: "/usr/bin/unzip"), ["-p", archive.path], pipe)
    try list.run()
    let packed = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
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
case "scale":
    // enginecheck scale <папка игры> <доля>: размер картинки Unity-игры, как это делает приложение
    let list = Array(arguments), steam = WindowsSteam(home: EngineHome())
    await steam.applyScale(Double(list[2])!, folder: list[1], screen: (1710, 1112))
    print((try? String(contentsOf: EngineHome().root.appending(path: "scaled.txt"), encoding: .utf8)) ?? "нет списка")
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
    steam.showWindow(isRunning: false)
    let page = home.steam.appending(path: "logs/steamui_login.txt")
    func waits() -> Bool { (try? String(contentsOf: page, encoding: .utf8))?.contains("WaitingForCredentials") == true }
    for _ in 0..<200 where !waits() { try await Task.sleep(for: .seconds(1)) }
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
