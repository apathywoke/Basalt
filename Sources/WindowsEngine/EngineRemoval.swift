import Foundation

/// Удаление Steam, который поставил Basalt. Обычный Steam для Mac лежит в другой папке и не затрагивается.
extension EngineHome {
    /// Сколько занимает сама программа и сколько игры с сохранениями. Программу можно скачать снова, игры дороже.
    public struct Weight: Sendable, Equatable {
        public let program: Int64, games: Int64
        public init(program: Int64, games: Int64) { (self.program, self.games) = (program, games) }
        public var total: Int64 { program + games }
    }

    private static let programFolders = ["Engine", "Downloads", "Cache"]

    public func weigh() -> Weight {
        Weight(program: Self.programFolders.map { size(of: root.appending(path: $0)) }.reduce(0, +), games: size(of: bottle))
    }

    /// Программы уже нет, а игры остались: при новой установке они подхватятся.
    public var keepsGames: Bool { !isReady && FileManager.default.fileExists(atPath: steam.appending(path: "steam.exe").path) }

    /// Удаляет программу. Игры и сохранения не стираем, а отдаём в Корзину: их не скачать заново в том же виде.
    public func remove(withGames: Bool, trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) throws {
        let files = FileManager.default
        // Сначала игры: если Корзина откажет, всё останется рабочим.
        if withGames, files.fileExists(atPath: bottle.path) { try trash(bottle) }
        // Без отметки недоудалённый движок не примут за целый.
        try? files.removeItem(at: marker)
        for name in Self.programFolders + ["Engine.new", "Engine.old"] {
            let folder = root.appending(path: name)
            if files.fileExists(atPath: folder.path) { try files.removeItem(at: folder) }
        }
    }

    /// Останавливает службы Windows этой папки. Работающие, они записали бы файлы обратно.
    public func stop() async {
        for (argument, seconds) in [("-k", 10.0), ("-w", 20.0)] {
            let process = Process()
            process.executableURL = server
            process.arguments = [argument]
            process.environment = environment()
            (process.standardOutput, process.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice)
            _ = try? await process.finish(within: seconds)
        }
    }

    /// Steam записывает себя в автозагрузку Windows. При повторной установке он открылся бы сам, раньше времени и без наших настроек окна.
    /// Править можно, только пока службы Windows этой папки остановлены.
    func dropAutostart() {
        let file = bottle.appending(path: "user.reg")
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return }
        let clean = text.replacingOccurrences(of: #"(?im)^"Steam"=.*steam\.exe.*\n"#, with: "", options: .regularExpression)
        if clean != text { try? clean.write(to: file, atomically: true, encoding: .utf8) }
    }

    /// Старым играм нужны 640×480, 800×600 и подобные режимы, а экран MacBook их не предлагает: игра говорит «Cannot find 800x600x32
    /// video mode» и закрывается. Wine умеет показывать такие режимы сам и растягивать картинку на весь экран.
    /// Список режимов он собирает один раз на всю среду, поэтому после правки службы Windows нужно перезапустить.
    var hasOldModes: Bool {
        (try? String(contentsOf: bottle.appending(path: "user.reg"), encoding: .utf8))?.contains("\"EmulateModeset\"=\"Y\"") == true
    }

    /// Только пока ни Steam, ни игры не работают.
    func addOldModes() async {
        guard !hasOldModes else { return }
        do {
            let code = try await run(["reg", "add", "HKCU\\Software\\Wine\\X11 Driver", "/v", "EmulateModeset", "/t", "REG_SZ", "/d", "Y", "/f"], seconds: 40)
            await stop()
            if code == 0 { Journal.shared.note("движок", "старые разрешения экрана включены") } else { Journal.shared.warn("движок", "старые разрешения не включились, код \(code)") }
        } catch { Journal.shared.fail("движок", "старые разрешения не включились", error) }
    }

    private func size(of folder: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey]
        var total: Int64 = 0
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys))
        while let file = files?.nextObject() as? URL {
            // Вторая копия движка делит место с первой: APFS хранит одинаковые файлы один раз.
            if folder.lastPathComponent == "Engine", file.lastPathComponent == "dx12" { files?.skipDescendants(); continue }
            total += Int64((try? file.resourceValues(forKeys: keys))?.totalFileAllocatedSize ?? 0)
        }
        return total
    }
}
