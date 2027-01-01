import CryptoKit
import Foundation

public enum EngineProblem: LocalizedError, Equatable {
    case noRosetta, noSpace, download(String), damaged(String), unexpectedFile(String), step(String)

    public var errorDescription: String? {
        switch self {
        case .noRosetta: "Нужна Rosetta. Введи в Терминале: softwareupdate --install-rosetta"
        case .noSpace: "Нужно хотя бы 8 ГБ свободного места."
        case .download(let name): "Не удалось скачать \(name). Проверь интернет и попробуй ещё раз."
        case .damaged(let name): "Файл \(name) скачался с ошибкой. Попробуй ещё раз."
        case .unexpectedFile(let name): "Незнакомая версия файла \(name)."
        case .step(let name): "Не получилось: \(name)."
        }
    }
}

public enum EngineStep: String, Sendable, CaseIterable {
    case rosetta = "Ставлю Rosetta"
    case download = "Скачиваю Steam"
    case unpack = "Распаковываю"
    case tune = "Настраиваю под этот Mac"
    case windows = "Готовлю запуск игр"
    case steam = "Ставлю Steam"
}

/// Ставит движок одной кнопкой: Wine, DXMT, исправления Basalt и Windows-версию Steam.
public struct EngineInstaller: Sendable {
    static let components = [
        Component(name: "Wine",
                  source: URL(string: "https://github.com/Gcenx/macOS_Wine_builds/releases/download/11.23/wine-staging-11.23-macos-x64.tar.xz")!,
                  file: "wine/wine-staging-11.23-macos-x64.tar.xz", bytes: 228_346_412,
                  sha256: "a0ed1eb91bdb90e255c62c4ad60521ac4b7b88bbb8759775c61d8921ef5eed63"),
        Component(name: "DXMT",
                  source: URL(string: "https://github.com/3Shain/dxmt/releases/download/v0.81/dxmt-v0.81.tar.gz")!,
                  file: "dxmt/dxmt-v0.81.tar.gz", bytes: 35_092_578,
                  sha256: "476e59eccd974c3dc74510ea8a9d8d923684414ff1a67c3c76d919cc05eccbe3"),
        Component(name: "Steam",
                  source: URL(string: "https://cdn.fastly.steamstatic.com/client/installer/SteamSetup.exe")!,
                  file: "steam/SteamSetup.exe", bytes: 2_380_800, sha256: nil),
    ]
    /// Всё, что скачается до окна входа: Steam сначала дважды обновляет сам себя. Замер 02.01.2027: 248 и 263 МБ.
    public static let wholeDownload: Int64 = 800_000_000
    public static var downloadSize: Int64 { components.reduce(0) { $0 + $1.bytes } }

    let home: EngineHome
    /// Папка с `libmetalbridge.dylib`: лежит внутри приложения.
    let support: URL

    public init(home: EngineHome, support: URL) {
        self.home = home
        self.support = support
    }

    /// Без Rosetta программы для процессоров Intel, а с ними и Wine, не запускаются.
    public static var hasRosetta: Bool { FileManager.default.fileExists(atPath: "/Library/Apple/usr/libexec/oah/libRosettaRuntime") }

    /// `progress` получает шаг и, пока идёт загрузка, её ход.
    public func install(progress: @escaping @Sendable (EngineStep, DownloadProgress?) -> Void) async throws {
        let files = FileManager.default
        // Загрузка и распаковка не должны вставать, если Mac решит заснуть.
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Установка движка")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        if !Self.hasRosetta {
            progress(.rosetta, nil)
            try await installRosetta()
        }
        try files.createDirectory(at: home.root, withIntermediateDirectories: true)
        let free = try home.root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage ?? 0
        guard free > 8_000_000_000 else { throw EngineProblem.noSpace }

        progress(.download, DownloadProgress(received: 0, total: Self.downloadSize))
        try await Component.fetch(Self.components, into: home.downloads) { progress(.download, $0) }

        try Task.checkCancellation()
        progress(.unpack, nil)
        // Собираем рядом и ставим на место одним движением: прерванная установка не ломает старый движок.
        let fresh = home.root.appending(path: "Engine.new")
        try? files.removeItem(at: fresh)
        try await unpack(into: fresh)

        progress(.tune, nil)
        try tune(fresh)
        try Task.checkCancellation()
        let old = home.root.appending(path: "Engine.old")
        try? files.removeItem(at: old)
        if files.fileExists(atPath: home.engine.path) { try files.moveItem(at: home.engine, to: old) }
        try files.moveItem(at: fresh, to: home.engine)
        try? files.removeItem(at: old)

        progress(.windows, nil)
        try await prepareWindows()

        progress(.steam, nil)
        if !files.fileExists(atPath: home.steam.appending(path: "steam.exe").path) {
            let setup = home.drive.appending(path: "SteamSetup.exe")
            try? files.removeItem(at: setup)
            try files.copyItem(at: home.downloads.appending(path: Self.components[2].file), to: setup)
            defer { try? files.removeItem(at: setup) }
            try await home.run(["C:\\SteamSetup.exe", "/S"])
            guard files.fileExists(atPath: home.steam.appending(path: "steam.exe").path) else { throw EngineProblem.step("установка Steam") }
        }
        try home.markReady()
        dropArchives()
    }

    /// Всё поставлено, архивы больше не нужны: это 260 МБ. Сохранённый файл Apple лежит в той же папке, его не трогаем.
    private func dropArchives() {
        for component in Self.components {
            let file = home.downloads.appending(path: component.file), folder = file.deletingLastPathComponent()
            try? FileManager.default.removeItem(at: file)
            if folder != home.downloads, (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.isEmpty == true { try? FileManager.default.removeItem(at: folder) }
        }
    }

    /// Сколько уже скачано, если загрузку прервали. `nil`: начинать придётся с нуля.
    public var unfinished: DownloadProgress? {
        let received = Self.components.reduce(Int64(0)) { sum, component in
            let file = home.downloads.appending(path: component.file)
            if FileManager.default.fileExists(atPath: file.path) { return sum + component.bytes }
            // Начатое без контрольной суммы продолжать нельзя, его скачаем заново.
            guard component.sha256 != nil else { return sum }
            let part = try? FileManager.default.attributesOfItem(atPath: file.appendingPathExtension("part").path)[.size] as? Int64
            return sum + min(part ?? 0, component.bytes)
        }
        return received > 0 ? DownloadProgress(received: received, total: Self.downloadSize) : nil
    }

    /// Загрузку отменили: место занимать незачем.
    public func forgetDownloads() { try? FileManager.default.removeItem(at: home.downloads) }

    /// Обновляет наши библиотеки в готовом движке, если приложение новее.
    public func refreshSupportFiles() throws {
        linkFonts()
        if let tool = try? Data(contentsOf: support.appending(path: "screen.exe")), (try? Data(contentsOf: home.screenTool)) != tool { try tool.write(to: home.screenTool, options: .atomic) }
        let source = support.appending(path: "libmetalbridge.dylib")
        let fresh = try Data(contentsOf: source)
        guard (try? Data(contentsOf: home.bridge)) != fresh else { return }
        try fresh.write(to: home.bridge, options: .atomic)
    }

    // MARK: - Шаги

    /// Согласие с лицензией Rosetta Basalt спрашивает до установки, рядом с кнопкой.
    private func installRosetta() async throws {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/sbin/softwareupdate")
        process.arguments = ["--install-rosetta", "--agree-to-license"]
        (process.standardOutput, process.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice)
        guard try await process.finish(within: 900) == 0, Self.hasRosetta else { throw EngineProblem.noRosetta }
    }

    private func unpack(into fresh: URL) async throws {
        let files = FileManager.default
        let raw = fresh.appending(path: "unpack")
        let dxmt = fresh.appending(path: "dxmt")
        for folder in [raw, dxmt] { try files.createDirectory(at: folder, withIntermediateDirectories: true) }
        try await tar(["-xf", home.downloads.appending(path: Self.components[0].file).path, "-C", raw.path])
        try await tar(["-xf", home.downloads.appending(path: Self.components[1].file).path, "-C", dxmt.path, "--strip-components", "1"])
        try files.moveItem(at: raw.appending(path: "Wine Staging.app/Contents/Resources/wine"), to: fresh.appending(path: "wine"))
        try files.removeItem(at: raw)
    }

    private func tar(_ arguments: [String]) async throws {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/tar")
        process.arguments = arguments
        process.standardError = FileHandle.nullDevice
        guard try await process.finish(within: 600) == 0 else { throw EngineProblem.step("распаковка") }
    }

    private func tune(_ fresh: URL) throws {
        let modules = fresh.appending(path: "wine/lib/wine"), dxmt = fresh.appending(path: "dxmt")
        for (folder, names) in [("x86_64-windows", ["d3d11.dll", "dxgi.dll", "d3d10core.dll", "winemetal.dll"]),
                                ("i386-windows", ["d3d11.dll", "dxgi.dll", "d3d10core.dll", "winemetal.dll"]),
                                ("x86_64-unix", ["winemetal.so"])] {
            for name in names { try replace(modules.appending(path: "\(folder)/\(name)"), with: dxmt.appending(path: "\(folder)/\(name)")) }
        }
        try Wow64Patch.apply(to: modules.appending(path: "x86_64-windows/wow64cpu.dll"))
        try EngineHome.place(support.appending(path: "libmetalbridge.dylib"), at: fresh.appending(path: "libmetalbridge.dylib"))
        // Без неё всё работает, только «Баланс» и «Быстро» не уменьшают картинку.
        let tool = support.appending(path: "screen.exe")
        if FileManager.default.fileExists(atPath: tool.path) { try EngineHome.place(tool, at: fresh.appending(path: "screen.exe")) }
    }

    private func replace(_ target: URL, with source: URL) throws {
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.copyItem(at: source, to: target)
    }

    private func prepareWindows() async throws {
        let files = FileManager.default
        for folder in [home.bottle, home.logs, home.root.appending(path: "Cache/dxmt")] {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        if files.fileExists(atPath: home.drive.path) {
            await home.stop()
            home.dropAutostart()
        }
        try await home.run(["wineboot", files.fileExists(atPath: home.drive.path) ? "-u" : "-i"], seconds: 180)
        let windows = home.drive.appending(path: "windows")
        guard files.fileExists(atPath: windows.appending(path: "system32").path) else { throw EngineProblem.step("подготовка Windows") }
        try replace(windows.appending(path: "system32/winemetal.dll"), with: home.engine.appending(path: "dxmt/x86_64-windows/winemetal.dll"))
        try replace(windows.appending(path: "syswow64/winemetal.dll"), with: home.engine.appending(path: "dxmt/i386-windows/winemetal.dll"))
        try detachUserFolders()
        linkFonts()

        // Библиотеки шейдеров Microsoft, если игра их поставила, важнее своих у Wine: у Wine не весь HLSL собирается.
        let names = (24...43).map { "d3dx9_\($0)" } + (33...43).map { "d3dcompiler_\($0)" } + ["d3dcompiler_46", "d3dcompiler_47"]
            + (33...43).map { "d3dx10_\($0)" } + ["d3dx10", "d3dx11_42", "d3dx11_43", "d3dcsx_42", "d3dcsx_43"]
        let text = "Windows Registry Editor Version 5.00\r\n\r\n[HKEY_CURRENT_USER\\Software\\Wine\\DllOverrides]\r\n"
            + names.map { "\"\($0)\"=\"native,builtin\"\r\n" }.joined()
        let file = home.drive.appending(path: "basalt.reg")
        try text.write(to: file, atomically: true, encoding: .utf16)
        defer { try? files.removeItem(at: file) }
        guard try await home.run(["regedit", "/S", "C:\\basalt.reg"]) == 0 else { throw EngineProblem.step("настройка Windows") }
    }

    /// Игры на Unity ищут системные шрифты только в C:\\windows\\Fonts, а Wine держит её пустой: текст в таких играх
    /// невидим. Ставим туда ссылки на шрифты macOS под именами Windows.
    func linkFonts() {
        let files = FileManager.default
        let system = URL(filePath: "/System/Library/Fonts/Supplemental"), bundled = home.engine.appending(path: "wine/share/wine/fonts")
        let folder = home.drive.appending(path: "windows/Fonts")
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        var fonts = ["impact": "Impact", "comic": "Comic Sans MS", "comicbd": "Comic Sans MS Bold", "micross": "Microsoft Sans Serif",
                     "tahoma": "Tahoma", "tahomabd": "Tahoma Bold", "webdings": "Webdings", "wingding": "Wingdings", "ariblk": "Arial Black", "arialuni": "Arial Unicode"]
        for (short, name, bold, italic, both) in [("arial", "Arial", "bd", "i", "bi"), ("times", "Times New Roman", "bd", "i", "bi"), ("cour", "Courier New", "bd", "i", "bi"),
                                                  ("verdana", "Verdana", "b", "i", "z"), ("georgia", "Georgia", "b", "i", "z"), ("trebuc", "Trebuchet MS", "bd", "it", "bi")] {
            fonts[short] = name
            fonts[short + bold] = name + " Bold"
            fonts[short + italic] = name + " Italic"
            fonts[short + both] = name + " Bold Italic"
        }
        for (file, name) in fonts {
            let target = folder.appending(path: "\(file).ttf")
            // Свой шрифт, если его поставила игра, не трогаем.
            guard (try? files.attributesOfItem(atPath: target.path)) == nil else { continue }
            let source = [system.appending(path: "\(name).ttf"), bundled.appending(path: "\(file).ttf")].first { files.fileExists(atPath: $0.path) }
            if let source { try? files.createSymbolicLink(at: target, withDestinationURL: source) }
        }
    }

    /// Wine делает «Документы» и «Рабочий стол» ссылками на папки Mac. Играм туда незачем.
    private func detachUserFolders() throws {
        let files = FileManager.default
        let users = home.drive.appending(path: "users")
        for user in try files.contentsOfDirectory(at: users, includingPropertiesForKeys: nil) {
            for folder in (try? files.contentsOfDirectory(at: user, includingPropertiesForKeys: [.isSymbolicLinkKey])) ?? []
            where (try? folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                try files.removeItem(at: folder)
                try files.createDirectory(at: folder, withIntermediateDirectories: true)
            }
        }
    }
}
