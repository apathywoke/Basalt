import Darwin
import Foundation

/// Windows-версия Steam внутри движка: запуск, состояние, игры.
public struct WindowsSteam: Sendable {
    public struct Status: Equatable, Sendable {
        public var isRunning = false
        public var isSignedIn = false
        /// Steam войдёт сам, без пароля.
        public var hasSavedLogin = false
        /// Папка запущенной игры в `steamapps/common`, маленькими буквами.
        public var runningFolder: String?
        /// Когда открыли нынешний Steam.
        public var opened: Date?
        /// Окно Steam. Имеет смысл, пока вход не выполнен.
        public var window = SteamWindow.preparing
        /// Steam качает сам себя: в первый раз это две части по 250 МБ.
        public var update: DownloadProgress?
        public init() {}
    }

    public let home: EngineHome
    /// Программу Windows не удалось даже запустить.
    public var onFailure: (@Sendable (Error) -> Void)?
    /// Steam закрылся и сам уже не откроется. После обновления он перезапускается, тогда не зовём.
    public var onClose: (@Sendable () -> Void)?
    /// Не пускать в игры оверлей Steam. Действует со следующего открытия Steam: игры наследуют это от него.
    public var hidesOverlay = true
    private static let program = "C:\\Program Files (x86)\\Steam\\steam.exe"

    public init(home: EngineHome) { self.home = home }

    public func status() -> Status {
        var status = Status(), opened: Date?
        let programs = commands()
        for (pid, command) in programs {
            let lower = command.lowercased()
            if lower.contains("\\steam\\steam.exe") {
                status.isRunning = true
                // Просьбы вроде «открой окно» передаёт ещё одна короткая копия steam.exe: главная та, что открыта раньше.
                if let date = Self.started(pid) { opened = min(opened ?? date, date) }
            }
            if Self.isHelper(command) { continue }
            if lower.contains("\\steamapps\\common\\") {
                if let folder = Self.game(running: lower) { status.runningFolder = folder }
            } else if status.runningFolder == nil, Self.isRelative(lower) {
                // Своё окно запуска игры открывает её без полного пути. Тогда смотрим, в какой папке она работает.
                let folder = Self.gameFolder(in: Self.currentFolder(of: pid))
                if folder != Self.sharedFolder { status.runningFolder = folder }
            }
        }
        status.opened = opened
        status.isSignedIn = status.isRunning && lastConnectionState(since: opened) == "Logged On"
        status.hasSavedLogin = hasSavedLogin
        if let opened, !status.isSignedIn {
            status.window = window(since: opened)
            if case .loading = status.window, Self.isOnScreen(programs) { status.window = .shown }
            if status.window != .shown { status.update = selfUpdate() }
        }
        return status
    }

    private func selfUpdate() -> DownloadProgress? {
        let file = home.steam.appending(path: "logs/bootstrap_log.txt")
        guard let changed = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date, Date().timeIntervalSince(changed) < 20,
              let handle = try? FileHandle(forReadingFrom: file), let size = try? handle.seekToEnd() else { return nil }
        defer { try? handle.close() }
        try? handle.seek(toOffset: size > 2000 ? size - 2000 : 0)
        return (try? handle.readToEnd()).flatMap { Self.selfUpdate(String(decoding: $0, as: UTF8.self)) }
    }

    /// «Downloading update (168,862 of 256,733 KB)...», и только если это последнее, что записал Steam.
    static func selfUpdate(_ log: String) -> DownloadProgress? {
        guard let line = log.split(whereSeparator: \.isNewline).last(where: { $0.contains("] ") }), let match = line.firstMatch(of: /Downloading update \(([0-9,]+) of ([0-9,]+) KB\)/),
              let received = Int64(match.1.replacing(",", with: "")), let total = Int64(match.2.replacing(",", with: "")), total > 0 else { return nil }
        return DownloadProgress(received: received * 1024, total: total * 1024)
    }

    private var users: URL { home.steam.appending(path: "config/loginusers.vdf") }

    /// Файлы, в которых Steam держит ключ входа. Basalt их не читает, а при выходе удаляет.
    private var savedLogins: [URL] {
        let people = home.drive.appending(path: "users")
        return ((try? FileManager.default.contentsOfDirectory(atPath: people.path)) ?? [])
            .map { people.appending(path: "\($0)/AppData/Local/Steam/local.vdf") }.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    var hasSavedLogin: Bool {
        guard !savedLogins.isEmpty, let text = try? String(contentsOf: users, encoding: .utf8) else { return false }
        return text.range(of: #""RememberPassword"\s+"1""#, options: .regularExpression) != nil
    }

    /// Команды процессов, запущенных именно нашим Wine. Чужие копии Wine сюда не попадают.
    func commands() -> [(pid_t, String)] {
        let prefix = home.engine.path
        var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        var path = [CChar](repeating: 0, count: 4096)
        return pids.prefix(Int(max(count, 0))).compactMap { pid in
            guard proc_pidpath(pid, &path, UInt32(path.count)) > 0,
                  String(decoding: path.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self).hasPrefix(prefix) else { return nil }
            var name = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
            guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > 4 else { return nil }
            var buffer = [UInt8](repeating: 0, count: size)
            guard sysctl(&name, 3, &buffer, &size, nil, 0) == 0, size > 4 else { return nil }
            // Дальше первых килобайт идут переменные окружения, а в них тоже есть пути.
            let total = Int(buffer[0]) | Int(buffer[1]) << 8
            let parts = buffer[4..<size].split(separator: 0, omittingEmptySubsequences: true).prefix(total + 1).dropFirst()
            return (pid, parts.map { String(decoding: $0, as: UTF8.self) }.joined(separator: " "))
        }
    }

    /// «cof.exe -game cryoffear», а не «C:\…\cof.exe».
    static func isRelative(_ command: String) -> Bool {
        guard let end = command.range(of: ".exe") else { return false }
        return !command[..<end.lowerBound].contains(":\\") && !command.hasPrefix("/") && !command.hasPrefix("-")
    }

    /// Отсюда Steam перед первым запуском игры ставит Visual C++ и DirectX. Это не игра.
    static let sharedFolder = "steamworks shared"

    /// Папка игры, которую открывает команда маленькими буквами. `nil`: это не игра.
    static func game(running command: String) -> String? {
        guard let range = command.range(of: "\\steamapps\\common\\"), let folder = command[range.upperBound...].split(separator: "\\").first.map(String.init) else { return nil }
        return folder == sharedFolder ? nil : folder
    }

    static func gameFolder(in path: String?) -> String? {
        guard let path = path?.lowercased(), let range = path.range(of: "/steamapps/common/") else { return nil }
        return path[range.upperBound...].split(separator: "/").first.map(String.init)
    }

    static func currentFolder(of pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        return withUnsafeBytes(of: &info.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    /// Последнее состояние связи из журнала Steam: «Logged On», «Logged Off», «Connecting»…
    /// `since`: когда открыли нынешний Steam. Запись прошлого запуска о входе ещё ничего не значит.
    func lastConnectionState(since: Date? = nil) -> String? {
        let file = home.steam.appending(path: "logs/connection_log.txt")
        guard let handle = try? FileHandle(forReadingFrom: file), let end = try? handle.seekToEnd() else { return nil }
        defer { try? handle.close() }
        try? handle.seek(toOffset: end > 60_000 ? end - 60_000 : 0)
        guard let data = try? handle.readToEnd() else { return nil }
        return Self.connectionState(in: String(decoding: data, as: UTF8.self), since: since)
    }

    static func connectionState(in log: String, since: Date? = nil) -> String? {
        for line in log.split(whereSeparator: \.isNewline).reversed() {
            if let since, let date = date(of: line), date < since.addingTimeInterval(-1) { return nil }
            // [2026-12-28 21:35:30] [Logged On, 0, 7] ...
            guard let start = line.range(of: "] [")?.upperBound, let comma = line[start...].firstIndex(of: ",") else { continue }
            let state = line[start..<comma]
            if state.count < 20, state.first?.isUppercase == true { return String(state) }
        }
        return nil
    }

    // MARK: - Действия

    /// Запускает Steam. После обновления клиент закрывается сам, тогда запускаем его снова.
    public func start(_ arguments: [String] = []) {
        let home = home, onFailure = onFailure, onClose = onClose, steam = self, hidesOverlay = hidesOverlay
        Task.detached {
            var arguments = arguments
            if steam.commands().isEmpty { await home.addOldModes() }
            for _ in 0..<5 {
                let process = home.makeProcess([Self.program, "-no-cef-sandbox", "-cef-use-vulkan"] + arguments)
                // Оверлей встраивается в каждую игру и держит рядом с ней ещё одну программу. Настройки самого Steam не трогаем.
                if hidesOverlay { process.environment?["WINEDLLOVERRIDES", default: ""] += ";*gameoverlayrenderer,*gameoverlayrenderer64,*gameoverlayui.exe,*gameoverlayui64.exe=d" }
                try? FileManager.default.createDirectory(at: home.logs, withIntermediateDirectories: true)
                let log = home.logs.appending(path: "steam.log")
                // Журнал выключен: сообщения Steam тоже не храним.
                if Journal.shared.isOn {
                    FileManager.default.createFile(atPath: log.path, contents: nil)
                    process.standardError = (try? FileHandle(forWritingTo: log)) ?? FileHandle.nullDevice
                }
                var started = Date()
                Journal.shared.note("Steam", "запускаю \(Self.described(arguments))")
                do {
                    let code = try await process.finish(within: 60 * 60 * 24 * 7)
                    Journal.shared.note("Steam", "закрылся, код \(code), работал \(Int(-started.timeIntervalSinceNow)) с", code == 0 ? .info : .warning)
                } catch {
                    Journal.shared.fail("Steam", "не запускается", error)
                    onFailure?(error)
                    return
                }
                let page = home.steam.appending(path: "logs/bootstrap_log.txt")
                // После обновления Steam обычно открывает себя сам. Запусти мы его в ту же секунду, работали бы сразу два,
                // и окно входа не появилось бы. Поэтому сначала ждём его, а запускаем, только если он не вернулся.
                while Self.closedAfterUpdate(page, since: started), await steam.comesBack(within: 15) {
                    Journal.shared.note("Steam", "обновился и открылся сам")
                    started = Date()
                    while steam.status().isRunning { try? await Task.sleep(for: .seconds(2)) }
                }
                guard Self.closedAfterUpdate(page, since: started) else { onClose?(); return }
                arguments = arguments.filter { !$0.hasPrefix("-silent") }
            }
        }
    }

    private func comesBack(within seconds: Int) async -> Bool {
        for _ in 0..<seconds * 2 {
            if status().isRunning { return true }
            try? await Task.sleep(for: .milliseconds(500))
        }
        return false
    }

    static func closedAfterUpdate(_ log: URL, since: Date) -> Bool {
        guard let changed = (try? FileManager.default.attributesOfItem(atPath: log.path))?[.modificationDate] as? Date, changed > since,
              let text = try? String(contentsOf: log, encoding: .utf8) else { return false }
        // Обновлённый Steam может успеть записать своё, поэтому смотрим не на последние строки, а закрывался ли он после обновления ещё раз.
        guard let update = text.range(of: "Update complete, launching Steam", options: .backwards) else { return false }
        return text[update.upperBound...].components(separatedBy: "] Shutdown").count <= 2
    }

    public func play(_ id: Int, arguments: [String] = [], isRunning: Bool) {
        let launch = ["-applaunch", String(id)] + arguments
        if isRunning { send(launch) } else { start(["-silent"] + launch) }
    }

    public func install(_ id: Int, isRunning: Bool) {
        if isRunning { send(["steam://install/\(id)"]) } else { start(["steam://install/\(id)"]) }
    }

    /// Steam сам переспросит и сам удалит файлы.
    public func uninstall(_ id: Int, isRunning: Bool) {
        if isRunning { send(["steam://uninstall/\(id)"]) } else { start(["steam://uninstall/\(id)"]) }
    }

    public func showWindow(isRunning: Bool) {
        if isRunning { send(["steam://open/main"]) } else { start() }
    }

    public func showDownloads(isRunning: Bool) {
        if isRunning { send(["steam://open/downloads"]) } else { start(["steam://open/downloads"]) }
    }

    /// Пауза и продолжение всех загрузок. Это собственная команда Steam, та же, что у кнопки в его окне.
    public func enableDownloads(_ isOn: Bool, isRunning: Bool) {
        // Закрытый Steam и так ничего не качает, а открывшись, продолжает сам.
        if isRunning { send(["+app_download_enable", isOn ? "1" : "0"]) } else if isOn { start(["-silent"]) }
    }

    public func quit() async {
        _ = try? await home.run([Self.program, "-shutdown"], seconds: 20)
    }

    /// Закрывает Steam и стирает сохранённый вход: дальше он попросит пароль. Игры не трогает.
    /// `false`: Steam не закрылся, ничего не изменено.
    public func signOut() async -> Bool {
        if status().isRunning {
            await quit()
            for _ in 0..<25 where status().isRunning { try? await Task.sleep(for: .seconds(1)) }
            // Работающий Steam записал бы вход обратно.
            guard !status().isRunning else {
                Journal.shared.warn("Steam", "выход: Steam не закрылся за отведённое время")
                return false
            }
        }
        guard forgetLogin() else {
            Journal.shared.fail("Steam", "выход: сохранённый вход не удалился")
            return false
        }
        _ = try? await home.run(["reg", "add", "HKCU\\Software\\Valve\\Steam", "/v", "AutoLoginUser", "/t", "REG_SZ", "/d", "", "/f"], seconds: 30)
        return !hasSavedLogin
    }

    func forgetLogin() -> Bool {
        for file in savedLogins {
            do { try FileManager.default.removeItem(at: file) } catch { return false }
        }
        if let text = try? String(contentsOf: users, encoding: .utf8) {
            let clean = text.replacingOccurrences(of: #""(RememberPassword|AutoLogin)"(\s+)"1""#, with: "\"$1\"$2\"0\"", options: .regularExpression)
            try? clean.write(to: users, atomically: true, encoding: .utf8)
        }
        // Кеш купленных игр общий на все аккаунты. Steam соберёт его заново, а чужие игры не смешаются с новыми.
        try? FileManager.default.removeItem(at: home.steam.appending(path: "appcache/packageinfo.vdf"))
        return true
    }

    /// Свои параметры человека в журнал не пишем, только их число.
    static func described(_ arguments: [String]) -> String {
        guard let at = arguments.firstIndex(of: "-applaunch"), arguments.count > at + 2 else { return arguments.joined(separator: " ") }
        return arguments[...(at + 1)].joined(separator: " ") + " и своих параметров: \(arguments.count - at - 2)"
    }

    private func send(_ arguments: [String]) {
        let home = home
        let onFailure = onFailure
        Journal.shared.note("Steam", "прошу \(Self.described(arguments))")
        Task.detached {
            do { _ = try await home.run([Self.program] + arguments, seconds: 60) } catch {
                Journal.shared.fail("Steam", "просьба не дошла", error)
                onFailure?(error)
            }
        }
    }

    /// Настройки скорости по папкам игр. Файл читает Engine/metalbridge.c при запуске каждой игры.
    public func writeGameList(_ options: [String: String]) {
        let text = options.filter { !$0.value.isEmpty }.sorted { $0.key < $1.key }.map { "\($0.key)\t\($0.value)\n" }.joined()
        guard (try? String(contentsOf: home.gameList, encoding: .utf8)) != text else { return }
        do { try text.write(to: home.gameList, atomically: true, encoding: .utf8) } catch { Journal.shared.fail("движок", "настройки игр не записались", error) }
    }

    /// Экран для игр сейчас уменьшен.
    public var hasSmallScreen: Bool { FileManager.default.fileExists(atPath: home.screenMark.path) }

    /// Показывает играм экран поменьше; `nil` возвращает настоящий. Само разрешение Mac не меняется. `false`: не вышло, всё осталось как было.
    @discardableResult
    public func setScreen(_ mode: (width: Int, height: Int)?) async -> Bool {
        guard mode != nil || hasSmallScreen else { return true }
        do {
            // Метка раньше дела: если нас закроют посередине, размер всё равно вернём.
            if let mode { try "\(mode.width)x\(mode.height)".write(to: home.screenMark, atomically: true, encoding: .utf8) }
            let code = try await home.run([home.screenTool.path, String(mode?.width ?? 0), String(mode?.height ?? 0)], seconds: 20)
            guard code == 0 else { throw EngineProblem.step("размер экрана, код \(code)") }
            if mode == nil { try? FileManager.default.removeItem(at: home.screenMark) }
            Journal.shared.note("движок", mode.map { "экран для игр \($0.width)×\($0.height)" } ?? "экран для игр снова настоящий")
            return true
        } catch {
            Journal.shared.fail("движок", "размер экрана для игр не поменялся", error)
            return false
        }
    }

    /// Уменьшает картинку игры на Unity или возвращает родной размер. Остальные игры не трогает. `always`: экран уменьшен, и прежний
    /// размер, который игра помнит, больше него.
    public func applyScale(_ scale: Double, folder: String, screen: (width: Int, height: Int), always: Bool = false) async {
        guard let game = UnityGame(folder: home.gameFolder(folder)) else { return }
        var scaled = Set(((try? String(contentsOf: home.scaledList, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init))
        guard scale < 1 || always || scaled.contains(folder) else { return }
        let file = home.drive.appending(path: "basalt-size.reg")
        do {
            try game.registryFile(scale: scale, screen: screen).write(to: file, atomically: true, encoding: .utf16)
            defer { try? FileManager.default.removeItem(at: file) }
            guard try await home.run(["regedit", "/S", "C:\\basalt-size.reg"], seconds: 20) == 0 else { return Journal.shared.warn("движок", "размер картинки не применился") }
        } catch { return Journal.shared.fail("движок", "размер картинки не применился", error) }
        if scale < 1 || always { scaled.insert(folder) } else { scaled.remove(folder) }
        try? scaled.sorted().joined(separator: "\n").write(to: home.scaledList, atomically: true, encoding: .utf8)
    }

    /// Закрывает большое окно Steam, как крестиком. Steam остаётся работать в фоне.
    public func closeWindow() {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName("app.basalt.close-steam-window" as CFString), nil, nil, true)
    }
}
