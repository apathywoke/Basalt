import Foundation

/// Что остаётся от игры, когда Steam её удалил. Берём только то, что точно принадлежит ей: лучше оставить лишнее, чем стереть чужое.
///
/// Список составляем до удаления: после него уже не узнать, как игра называла свои папки. Сохранения в облаке Steam
/// (`userdata/<человек>/<номер игры>`) не трогаем никогда: Steam мог бы принять это за просьбу стереть их и в облаке.
public struct GameLeftovers: Codable, Equatable, Sendable {
    public let id: Int
    public let name: String
    /// Папка игры в `steamapps/common`.
    public let folder: String
    /// Сохранения и настройки, пути от диска C.
    public let saves: [String]
    /// Временные файлы, пути от папки Basalt.
    let temporary: [String]
    /// Где игра на Unity держит настройки в реестре.
    let registry: String?
    public let isInCloud: Bool
    public let savesSize: Int64

    /// Места, которые не угадать по названию. Проверены на настоящих играх.
    private static let known: [Int: [String]] = [12120: ["Documents/GTA San Andreas User Files"]]
    /// Где игры для Windows держат сохранения, внутри папки пользователя.
    private static let places = ["Documents", "Documents/My Games", "Saved Games", "AppData/LocalLow", "AppData/Local", "AppData/Roaming"]
    /// Общие папки Windows и Steam: игрой с таким названием их не считаем.
    private static let shared: Set<String> = ["microsoft", "steam", "temp", "my games", "unity", "wine", "programs", "packages"]

    public init(id: Int, name: String, folder: String, home: EngineHome) {
        let files = FileManager.default, game = home.gameFolder(folder), drive = home.drive
        func list(_ url: URL) -> [String] { (try? files.contentsOfDirectory(atPath: url.path)) ?? [] }
        let inside = Self.isPlain(folder) ? list(game) : []
        let data = inside.filter { $0.hasSuffix("_Data") }.map { String($0.dropLast(5)) }
        let programs = inside.filter { $0.lowercased().hasSuffix(".exe") }.map { String($0.dropLast(4)) }
        let unity = UnityGame(folder: game)

        var found: [String] = [], keys: String?
        for user in list(drive.appending(path: "users")).sorted() where !["public", "default"].contains(user.lowercased()) {
            let person = "users/\(user)"
            if let unity {
                let own = [unity.company, unity.product].map(Self.asFolder)
                if own.allSatisfy(Self.isPlain) { found.append("\(person)/AppData/LocalLow/\(own[0])/\(own[1])") }
            } else {
                // У старой Unity название издателя неизвестно. Берём папку, только если она такая одна.
                for title in data {
                    let same = list(drive.appending(path: "\(person)/AppData/LocalLow")).map { "\(person)/AppData/LocalLow/\($0)/\(title)" }.filter { files.fileExists(atPath: drive.appending(path: $0).path) }
                    if same.count == 1 { found += same }
                }
            }
            for path in Self.known[id] ?? [] { found.append("\(person)/\(path)") }
            // Имя должно совпасть целиком. Имена программ не берём: «Launcher» или «Game» бывают у кого угодно.
            let titles = Set(([name, folder] + data).map(Self.plain)).subtracting(Self.shared).filter { $0.count >= 4 }
            for place in Self.places {
                for item in list(drive.appending(path: "\(person)/\(place)")) where titles.contains(Self.plain(item)) { found.append("\(person)/\(place)/\(item)") }
            }
        }
        if let unity { keys = "HKCU\\Software\\\(unity.company)\\\(unity.product)" }
        var seen: Set<String> = []
        let kept = found.filter { path in
            let url = drive.appending(path: path)
            return files.fileExists(atPath: url.path) && Self.isInside(url, drive) && seen.insert(path.lowercased()).inserted
        }
        let own = list(home.steam.appending(path: "userdata")).contains { person in !list(home.steam.appending(path: "userdata/\(person)/\(id)/remote")).isEmpty }
        var extra = ["shadercache/\(id)", "downloading/\(id)", "temp/\(id)"].map { home.steam.appending(path: "steamapps/\($0)") }
        for title in programs { extra += ["d3d11", "dxgi", "d3d10core"].map { home.logs.appending(path: "\(title)_\($0).log") } }
        let root = home.root.standardizedFileURL.path + "/"
        (self.id, self.name, self.folder, saves, registry, isInCloud) = (id, name, folder, kept, keys, own)
        temporary = extra.map { $0.standardizedFileURL.path }.filter { $0.hasPrefix(root) && files.fileExists(atPath: $0) }.map { String($0.dropFirst(root.count)) }
        savesSize = kept.reduce(0) { $0 + Self.size(drive.appending(path: $1)) }
    }

    /// Unity заменяет в именах папок то, чего Windows не разрешает: «CASE: Animatronics» лежит в «CASE_ Animatronics».
    static func asFolder(_ title: String) -> String { String(title.map { "<>:\"/\\|?*".contains($0) ? "_" : $0 }) }

    /// Один кусок пути, без выхода наружу.
    static func isPlain(_ part: String) -> Bool { !part.isEmpty && part != "." && part != ".." && !part.contains("/") && !part.contains("\\") }

    private static func plain(_ title: String) -> String {
        String(title.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == " " }.map(Character.init)).trimmingCharacters(in: .whitespaces)
    }

    /// Настоящее место, со всеми ссылками, лежит внутри папки. Ссылка из Documents могла бы вести в документы самого Mac.
    static func isInside(_ url: URL, _ folder: URL) -> Bool {
        let (path, root) = (url.resolvingSymlinksInPath().path, folder.resolvingSymlinksInPath().path)
        return path.hasPrefix(root + "/") && path.split(separator: "/").count > root.split(separator: "/").count + 2
    }

    static func size(_ url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        guard let all = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys)) else { return 0 }
        return all.reduce(0) { sum, item in sum + Int64((try? (item as? URL)?.resourceValues(forKeys: keys).totalFileAllocatedSize) ?? 0) }
    }

    // MARK: Уборка

    /// Steam и правда удалил игру: её описания нет, а сам список игр на месте и читается.
    public func isGone(_ home: EngineHome) -> Bool {
        let library = home.steam.appending(path: "steamapps")
        guard let items = try? FileManager.default.contentsOfDirectory(atPath: library.path), items.contains("common") else { return false }
        return !items.contains("appmanifest_\(id).acf")
    }

    /// Сколько ещё занимает папка игры: пока Steam её удаляет, число меняется.
    public func remainingSize(_ home: EngineHome) -> Int64 { Self.isPlain(folder) ? Self.size(home.gameFolder(folder)) : 0 }

    /// Пусто или одни служебные мелочи. Всё остальное могло быть сохранением: у Cry of Fear они лежат прямо в папке игры.
    static func isEmptyShell(_ folder: URL) -> Bool {
        guard let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isDirectoryKey]) else { return false }
        for case let item as URL in all where (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true {
            if !["installscript.vdf", "steam_appid.txt", ".ds_store"].contains(item.lastPathComponent.lowercased()) { return false }
        }
        return true
    }

    /// Убирает остатки. `isClean`: вместе с сохранениями и настройками, они переезжают в Корзину одной папкой. `others`: папки остальных игр. Возвращает эту папку в Корзине.
    @discardableResult
    public func sweep(_ home: EngineHome, isClean: Bool, others: Set<String>, trash: @Sendable (URL) throws -> URL? = { try Self.toTrash($0) }) async throws -> URL? {
        guard isGone(home), Self.isPlain(folder) else { throw EngineProblem.step("игра ещё установлена") }
        let files = FileManager.default, game = home.gameFolder(folder), root = home.root
        for path in temporary where Self.isInside(root.appending(path: path), root) || path.hasPrefix("Logs/") { try? files.removeItem(at: root.appending(path: path)) }
        // Ту же папку может занимать другая игра, например дополнение со своим номером.
        let isShared = others.contains { $0.lowercased() == folder.lowercased() }
        let hasFolder = files.fileExists(atPath: game.path) && !isShared && Self.isInside(game, home.steam)
        guard isClean else {
            if hasFolder, Self.isEmptyShell(game) { try files.removeItem(at: game) }
            return nil
        }
        let box = root.appending(path: "Removed-\(UUID().uuidString)/\(Self.asFolder(name)) (Basalt)")
        defer { try? files.removeItem(at: box.deletingLastPathComponent()) }
        try files.createDirectory(at: box, withIntermediateDirectories: true)
        for path in saves {
            let source = home.drive.appending(path: path)
            guard files.fileExists(atPath: source.path), Self.isInside(source, home.drive) else { continue }
            let target = box.appending(path: path)
            try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try files.moveItem(at: source, to: target)
            // Папка издателя без игр больше не нужна.
            let parent = source.deletingLastPathComponent()
            if path.contains("/AppData/LocalLow/"), path.split(separator: "/").count == 6, (try? files.contentsOfDirectory(atPath: parent.path))?.isEmpty == true { try? files.removeItem(at: parent) }
        }
        if hasFolder {
            if Self.isEmptyShell(game) { try files.removeItem(at: game) } else { try files.moveItem(at: game, to: box.appending(path: "Game folder")) }
        }
        // Без копии настройки не трогаем. Не вышло: не беда, сохранения уже убраны.
        if let registry, (try? await saveRegistry(registry, home, to: box)) == true { _ = try? await home.run(["reg", "delete", registry, "/f"], seconds: 20) }
        guard (try? files.contentsOfDirectory(atPath: box.path))?.isEmpty == false else { return nil }
        return try trash(box)
    }

    /// Сначала копия, потом удаление: некоторые игры на Unity держат в реестре и сами сохранения.
    private func saveRegistry(_ key: String, _ home: EngineHome, to box: URL) async throws -> Bool {
        let copy = home.drive.appending(path: "basalt-settings.reg")
        defer { try? FileManager.default.removeItem(at: copy) }
        guard try await home.run(["reg", "export", key, "C:\\basalt-settings.reg", "/y"], seconds: 20) == 0, FileManager.default.fileExists(atPath: copy.path) else { return false }
        try FileManager.default.moveItem(at: copy, to: box.appending(path: "settings.reg"))
        return true
    }

    public static func toTrash(_ url: URL) throws -> URL? {
        var place: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &place)
        return place as URL?
    }
}
