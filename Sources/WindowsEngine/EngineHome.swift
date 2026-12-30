import Foundation

/// Где лежит движок Windows. Всё в одной папке Basalt, другие программы не затрагиваются.
public struct EngineHome: Sendable {
    public static let revision = "wine 11.23 staging, dxmt 0.81, basalt 1"

    public let root: URL

    /// Папка Basalt. Пробная сборка для проверки обновлений живёт в своей, чтобы не задеть настоящую.
    public static let standard = URL.applicationSupportDirectory
        .appending(path: Bundle.main.object(forInfoDictionaryKey: "BasaltFolder") as? String ?? "Basalt")

    public init(root: URL = EngineHome.standard) {
        self.root = root
    }

    var engine: URL { root.appending(path: "Engine") }
    var wine: URL { engine.appending(path: "wine/bin/wine") }
    var server: URL { engine.appending(path: "wine/bin/wineserver") }
    var bridge: URL { engine.appending(path: "libmetalbridge.dylib") }
    var bottle: URL { root.appending(path: "Bottles/Steam") }
    var downloads: URL { root.appending(path: "Downloads") }
    var logs: URL { root.appending(path: "Logs") }
    var gameList: URL { root.appending(path: "games.txt") }
    /// Сколько шли игры и сколько кадров показали: по файлу на процесс.
    var played: URL { root.appending(path: "Played") }
    /// Папки игр Unity, которым Basalt уменьшил картинку. Остальным чужие настройки не меняем.
    var scaledList: URL { root.appending(path: "scaled.txt") }
    private var marker: URL { engine.appending(path: "revision.txt") }
    /// Диск C: внутри движка.
    public var drive: URL { bottle.appending(path: "drive_c") }
    public var steam: URL { drive.appending(path: "Program Files (x86)/Steam") }

    /// Ставит на место файл, который пришёл вместе с Basalt. Копируем только содержимое: у скачанной программы macOS метит
    /// каждый файл как «из интернета», копия унаследовала бы метку, и Wine не смог бы загрузить такую библиотеку.
    static func place(_ own: URL, at target: URL) throws {
        let content = try Data(contentsOf: own)
        try? FileManager.default.removeItem(at: target)
        try content.write(to: target, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: target.path)
    }

    public func gameFolder(_ name: String) -> URL { steam.appending(path: "steamapps/common/\(name)") }

    /// Движок установлен целиком: отметка появляется последней.
    public var isReady: Bool {
        (try? String(contentsOf: marker, encoding: .utf8)) == Self.revision
            && FileManager.default.fileExists(atPath: wine.path)
            && FileManager.default.fileExists(atPath: steam.appending(path: "steam.exe").path)
    }

    func markReady() throws { try Self.revision.write(to: marker, atomically: true, encoding: .utf8) }

    public func sizeOnDisk() -> Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey]
        var total: Int64 = 0
        for folder in ["Engine", "Bottles", "Downloads", "Cache"] {
            let files = FileManager.default.enumerator(at: root.appending(path: folder), includingPropertiesForKeys: Array(keys))
            while let file = files?.nextObject() as? URL {
                // Вторая копия движка делит место с первой: APFS хранит одинаковые файлы один раз.
                if folder == "Engine", file.lastPathComponent == "dx12" { files?.skipDescendants(); continue }
                total += Int64((try? file.resourceValues(forKeys: keys))?.totalFileAllocatedSize ?? 0)
            }
        }
        return total
    }

    /// Переменные для программ Windows.
    func environment() -> [String: String] {
        var values = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("DYLD_") && !$0.key.hasPrefix("WINE") }
        values["WINEPREFIX"] = bottle.path
        values["WINEMSYNC"] = "1"
        values["WINEDEBUG"] = "err+all,fixme-all"
        values["WINEDLLOVERRIDES"] = "winemenubuilder.exe,winedbg.exe=d"
        values["DXMT_SHADER_CACHE_PATH"] = root.appending(path: "Cache/dxmt").path
        if Journal.shared.isOn { values["DXMT_LOG_PATH"] = logs.path } else { values["DXMT_LOG_LEVEL"] = "none" }
        values["BASALT_GAMES"] = gameList.path
        values["DYLD_INSERT_LIBRARIES"] = bridge.path
        return values
    }

    func makeProcess(_ arguments: [String]) -> Process {
        let process = Process()
        process.executableURL = wine
        process.arguments = arguments
        process.environment = environment()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        return process
    }

    /// Запускает программу Windows и ждёт её завершения.
    @discardableResult
    public func run(_ arguments: [String], seconds: Double = 120) async throws -> Int32 {
        try await makeProcess(arguments).finish(within: seconds)
    }
}

extension Process {
    func finish(within seconds: Double) async throws -> Int32 {
        try await withCheckedThrowingContinuation { continuation in
            terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do { try run() } catch {
                terminationHandler = nil
                return continuation.resume(throwing: error)
            }
            let pid = processIdentifier
            Task {
                try? await Task.sleep(for: .seconds(seconds))
                if self.isRunning, self.processIdentifier == pid { self.terminate() }
            }
        }
    }
}
