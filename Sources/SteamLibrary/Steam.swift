import Foundation

public struct SteamAccount: Identifiable, Hashable, Sendable {
    public let id: UInt64
    public let displayName: String
    public let avatar: URL?
    /// Имя для входа. На экране не показываем, но вырезаем из журнала.
    public let loginName: String
    let lastLogin: Int
    /// Steam войдёт в него сам. После выхода имя в списке остаётся, а отметка пропадает.
    public let isRemembered: Bool

    /// Короткий номер, которым Steam называет папку в `userdata`.
    var folder: String { String(id & 0xFFFF_FFFF) }
}

public enum InstallState: Equatable, Sendable {
    /// Доля загрузки 0...1. `nil`, пока Steam не посчитал размер.
    case downloading(Double?)
    case installed
}

/// Защита сетевых игр. Для Windows-версий на Mac она часто решает, запустится игра или нет.
public enum AntiCheat: Sendable {
    case none
    /// VAC: сама игра работает, но защищённые серверы могут не пустить.
    case vac
    /// EasyAntiCheat, BattlEye и подобные: Windows-версия на Mac не запустится.
    case blocking
}

public struct Game: Identifiable, Hashable, Sendable {
    public enum Platform: Sendable {
        case mac
        /// Версия для Mac есть, но 32-битная: macOS таких больше не запускает.
        case oldMac
        case windowsOnly
    }

    public let id: Int
    public let name: String
    public let platform: Platform
    public let minutesPlayed: Int
    public let lastPlayed: Date?
    public let developer: String?
    public let releaseDate: Date?
    /// Картинки: файл из кеша Steam или, если его там нет, адрес на открытом сервере Steam.
    public let cover: URL?
    public let hero: URL?
    public let logo: URL?
    public let hasMultiplayer: Bool
    public let antiCheat: AntiCheat
    /// Сколько займёт на диске, если установить: родная версия для Mac или, если её нет, Windows-версия.
    /// Для установленной точный размер знает `Steam.installSizes()`.
    public let size: Int64?
    public let windowsSize: Int64?

    public var wasPlayed: Bool { minutesPlayed > 0 || lastPlayed != nil }

    /// Та же игра из второй копии Steam: свежее время и картинки, которых не хватало.
    func merged(with other: Game) -> Game {
        func art(_ mine: URL?, _ theirs: URL?) -> URL? { mine?.isFileURL == true ? mine : theirs?.isFileURL == true ? theirs : mine ?? theirs }
        return Game(id: id, name: name, platform: platform, minutesPlayed: max(minutesPlayed, other.minutesPlayed),
                    lastPlayed: [lastPlayed, other.lastPlayed].compactMap(\.self).max(), developer: developer ?? other.developer,
                    releaseDate: releaseDate ?? other.releaseDate, cover: art(cover, other.cover), hero: art(hero, other.hero), logo: art(logo, other.logo),
                    hasMultiplayer: hasMultiplayer, antiCheat: antiCheat, size: size ?? other.size, windowsSize: windowsSize ?? other.windowsSize)
    }
}

extension [Game] {
    /// Складывает библиотеки одного аккаунта из двух копий Steam.
    public func merged(with others: [Game]) -> [Game] {
        var result = Dictionary(map { ($0.id, $0) }) { first, _ in first }
        for game in others { result[game.id] = result[game.id]?.merged(with: game) ?? game }
        return Array(result.values).withoutDuplicates()
    }

    /// В Steam бывает по две записи одной игры, например GTA: San Andreas. Оставляем ту, в которую играли.
    func withoutDuplicates() -> [Game] {
        Dictionary(grouping: self) { $0.name.lowercased() }.values.compactMap { copies in
            copies.max {
                ($0.minutesPlayed, $0.cover == nil ? 0 : 1, $1.id) < ($1.minutesPlayed, $1.cover == nil ? 0 : 1, $0.id)
            }
        }
    }
}

/// Читает файлы Steam: обычного для Mac или того, что стоит в движке. Ничего не записывает и не ходит в сеть.
public struct Steam: Sendable {
    public let root: URL

    /// Диск C:, если это Windows-версия Steam внутри движка.
    private let drive: URL?

    public init(root: URL = .applicationSupportDirectory.appending(path: "Steam"), drive: URL? = nil) {
        self.root = root
        self.drive = drive
    }

    public var isPresent: Bool {
        FileManager.default.fileExists(atPath: root.appending(path: "config/loginusers.vdf").path)
    }

    public func accounts() throws -> [SteamAccount] {
        let users = try VDFText.parse(Data(contentsOf: root.appending(path: "config/loginusers.vdf")))["users"]
        return (users?.fields ?? [:]).compactMap { key, user in
            guard let id = UInt64(key) else { return nil }
            let avatar = root.appending(path: "config/avatarcache/\(id).png")
            return SteamAccount(
                id: id,
                displayName: user["PersonaName"]?.string ?? user["AccountName"]?.string ?? "Steam",
                avatar: FileManager.default.fileExists(atPath: avatar.path) ? avatar : nil,
                loginName: user["AccountName"]?.string ?? "",
                lastLogin: user["timestamp"]?.int ?? 0,
                isRemembered: user["RememberPassword"]?.int == 1
            )
        }
        .sorted { $0.lastLogin > $1.lastLogin }
    }

    public func games(for account: SteamAccount) throws -> [Game] {
        let packages = root.appending(path: "appcache/packageinfo.vdf"), personal = history(of: account)
        // Сразу после первого входа истории ещё нет, но список купленного уже может быть, и наоборот.
        if !FileManager.default.fileExists(atPath: personal.path) { _ = try packages.checkResourceIsReachable() }
        let config = (try? Data(contentsOf: personal)).flatMap { try? VDFText.parse($0) }
        let history = config?["UserLocalConfigStore", "Software", "Valve", "Steam", "apps"]?.fields ?? [:]
        let descriptions = AppInfoCache.load(from: root.appending(path: "appcache/appinfo"))
        let owned = (try? PackageCache.appIDs(in: packages)) ?? []

        let played = history.compactMap { key, node in node["LastPlayed"] == nil ? nil : Int(key) }
        let games = owned.union(played).compactMap { id -> Game? in
            guard let common = descriptions[id]?["common"],
                  let name = common["name"]?.string,
                  common["type"]?.string?.lowercased() == "game" else { return nil }
            let record = history[String(id)]
            let extended = descriptions[id]?["extended"]
            return Game(
                id: id,
                name: name.trimmingCharacters(in: .whitespaces),
                platform: platform(common),
                minutesPlayed: record?["Playtime"]?.int ?? 0,
                lastPlayed: date(record?["LastPlayed"]),
                developer: extended?["developer"]?.string,
                releaseDate: date(common["original_release_date"]) ?? date(common["steam_release_date"]),
                cover: art(id, common, asset: "library_capsule", names: ["library_600x900.jpg", "library_capsule.jpg"]),
                hero: art(id, common, asset: "library_hero", names: ["library_hero.jpg"]),
                logo: art(id, common, asset: "library_logo", names: ["logo.png"]),
                hasMultiplayer: !categories(common).isDisjoint(with: [1, 20, 27, 36, 49]),
                antiCheat: antiCheat(descriptions[id] ?? .object([:]), common),
                size: Self.installSize(descriptions[id]?["depots"], system: platform(common) == .mac ? "macos" : "windows"),
                windowsSize: Self.installSize(descriptions[id]?["depots"], system: "windows")
            )
        }
        return games.withoutDuplicates()
    }

    private func history(of account: SteamAccount) -> URL { root.appending(path: "userdata/\(account.folder)/config/localconfig.vdf") }

    /// Когда менялись файлы библиотеки. Другое значение значит, что список пора прочитать заново.
    public func stamp(for account: SteamAccount) -> [Date] {
        [history(of: account), root.appending(path: "appcache/packageinfo.vdf"), root.appending(path: "appcache/appinfo")].map {
            (try? FileManager.default.attributesOfItem(atPath: $0.path)[.modificationDate] as? Date) ?? .distantPast
        }
    }

    private func platform(_ common: VDFNode) -> Game.Platform {
        guard common["oslist"]?.string?.contains("macos") == true else { return .windowsOnly }
        // Так Steam отмечает 64-битные версии и версии для Apple silicon.
        let marks = common["osextended"]?.string ?? ""
        return marks.contains("macos64") || marks.contains("macosapplesilicon") ? .mac : .oldMac
    }

    /// Номера свойств из магазина: 1 — сетевая игра, 8 — VAC, 20 — MMO, 27, 36 и 49 — соревновательные режимы.
    private func categories(_ common: VDFNode) -> Set<Int> {
        Set((common["category"]?.fields ?? [:]).keys.compactMap { Int($0.dropFirst("category_".count)) })
    }

    private func antiCheat(_ info: VDFNode, _ common: VDFNode) -> AntiCheat {
        let programs = (info["config", "launch"]?.fields ?? [:]).values.compactMap { $0["executable"]?.string?.lowercased() }
        let signs = ["anticheat", "start_protected_game", "battleye", "_be.exe", "beservice"]
        if info["extended", "anti_cheat_support_url"] != nil || programs.contains(where: { name in signs.contains { name.contains($0) } }) { return .blocking }
        return categories(common).contains(8) ? .vac : .none
    }

    private func date(_ node: VDFNode?) -> Date? {
        guard let seconds = node?.int, seconds > 86_400 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(seconds))
    }

    /// Что установлено или скачивается прямо сейчас. Читает только небольшие файлы `appmanifest`.
    public func installs() -> [Int: InstallState] {
        manifests().mapValues(Self.installState)
    }

    /// Папки игр в `steamapps/common`.
    public func installFolders() -> [Int: String] {
        manifests().compactMapValues { $0["installdir"]?.string }
    }

    /// Названия установленных игр, как их пишет Steam.
    public func installNames() -> [Int: String] {
        manifests().compactMapValues { $0["name"]?.string }
    }

    /// Сколько установленные игры занимают на диске.
    public func installSizes() -> [Int: Int64] {
        manifests().compactMapValues { $0["SizeOnDisk"]?.int.map(Int64.init) }.filter { $0.value > 0 }
    }

    /// Складывает части игры, которые Steam поставит на этой системе: без дополнений, других языков и общих библиотек.
    static func installSize(_ depots: VDFNode?, system: String) -> Int64? {
        let parts = (depots?.fields ?? [:]).filter { id, depot in
            let config = depot["config"], systems = config?["oslist"]?.string ?? ""
            return Int(id) != nil && depot["depotfromapp"] == nil && depot["dlcappid"] == nil
                && (systems.isEmpty || systems.contains(system))
                && ["", "english"].contains(config?["language"]?.string ?? "")
                && config?["lowviolence"]?.int != 1
        }.values
        // Если части для 32 и 64 бит лежат отдельно, ставится только 64-битная.
        let has64 = parts.contains { $0["config", "osarch"]?.int == 64 && $0["manifests", "public"] != nil }
        let total = parts.filter { !(has64 && $0["config", "osarch"]?.int == 32) }
            .reduce(Int64(0)) { $0 + Int64($1["manifests", "public", "size"]?.int ?? 0) }
        return total > 0 ? total : nil
    }

    /// Папки `steamapps` на всех дисках.
    func libraries() -> [URL] {
        let index = root.appending(path: "steamapps/libraryfolders.vdf")
        let folders = (try? VDFText.parse(Data(contentsOf: index)))?["libraryfolders"]?.fields ?? [:]
        return folders.values.compactMap { $0["path"]?.string }.map { localURL($0).appending(path: "steamapps") }
    }

    func manifests() -> [Int: VDFNode] {
        var result: [Int: VDFNode] = [:]
        for steamapps in libraries() {
            let files = (try? FileManager.default.contentsOfDirectory(at: steamapps, includingPropertiesForKeys: nil)) ?? []
            for file in files where file.pathExtension == "acf" {
                guard let state = (try? VDFText.parse(Data(contentsOf: file)))?["AppState"], let id = state["appid"]?.int else { continue }
                result[id] = state
            }
        }
        return result
    }

    /// Windows-версия Steam пишет пути вида `C:\Program Files (x86)\Steam`.
    private func localURL(_ path: String) -> URL {
        guard let drive, path.dropFirst().hasPrefix(":") else { return URL(filePath: path) }
        let letter = path.prefix(1).lowercased(), rest = path.dropFirst(2).replacingOccurrences(of: "\\", with: "/")
        return letter == "c" ? drive.appending(path: rest) : URL(filePath: rest.isEmpty ? "/" : rest)
    }

    static func installState(_ state: VDFNode) -> InstallState {
        // Бит 4: игра установлена полностью. Обновление её не выключает, играть можно.
        if (state["StateFlags"]?.int ?? 0) & 4 != 0 { return .installed }
        guard let total = state["BytesToDownload"]?.int, total > 0 else { return .downloading(nil) }
        return .downloading(min(Double(state["BytesDownloaded"]?.int ?? 0) / Double(total), 1))
    }

    private func art(_ id: Int, _ common: VDFNode, asset: String, names: [String]) -> URL? {
        let folder = root.appending(path: "appcache/librarycache/\(id)"), path = common["library_assets_full", asset, "image", "english"]?.string
        if let file = localArt(folder, path, names) { return file }
        // Steam качает картинки не сразу, а когда сам покажет игру. Пока их нет, берём с его открытого сервера.
        guard let name = path ?? (common["library_assets", asset] == nil ? nil : names.first), !name.contains("..") else { return nil }
        return URL(string: "https://shared.steamstatic.com/store_item_assets/steam/apps/\(id)/")?.appending(path: name)
    }

    private func localArt(_ folder: URL, _ path: String?, _ names: [String]) -> URL? {
        let manager = FileManager.default
        for name in [path].compactMap(\.self) + names {
            let file = folder.appending(path: name)
            if manager.fileExists(atPath: file.path) { return file }
        }
        // Новые обложки лежат в подпапках с хешем в имени.
        let children = (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for child in children where child.pathExtension.isEmpty {
            for name in names {
                let file = child.appending(path: name)
                if manager.fileExists(atPath: file.path) { return file }
            }
        }
        return nil
    }
}
