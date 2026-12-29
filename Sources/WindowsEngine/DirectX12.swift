import Foundation
import Security

/// DirectX 12 для движка: вторая копия Wine с библиотеками D3DMetal от Apple.
///
/// Файлы Apple человек скачивает сам с её сайта, принимает лицензию и отдаёт Basalt скачанный образ. Basalt открывает его,
/// проверяет подпись Apple и без изменений копирует нужное в Engine/dx12, а игры туда направляет мостик (`choose_engine` в
/// Engine/metalbridge.c). Сам Basalt эти файлы не раздаёт и не качает. Обычный движок и Steam при этом не меняются.
public struct DirectX12: Sendable {
    public enum Problem: Error, Equatable {
        /// Файлы не подписаны Apple или образ неполный.
        case notApple
        /// Набор Apple другой версии: движок проверен только с одной.
        case otherVersion(String)
        /// Образ не открылся: например, скачался не до конца.
        case unreadable
        /// Не та версия Wine: наши правки рассчитаны ровно на одну.
        case engineVersion
    }

    /// Версия, с которой проверен движок.
    public static let version = "3.0"
    /// Прямая ссылка: после входа в Apple ID загрузка начинается сама.
    public static let download = URL(string: "https://developer.apple.com/services-account/download?path=/Developer_Tools/Game_Porting_Toolkit_3.0/Game_Porting_Toolkit_3.0.dmg")!
    /// Общая страница загрузок, если прямая ссылка перестанет работать.
    public static let allDownloads = URL(string: "https://developer.apple.com/download/all/?q=game%20porting%20toolkit")!
    public static let fileName = "Game_Porting_Toolkit_3.0.dmg"
    public static let downloadSize: Int64 = 93_534_640

    /// Лицензия Apple и список сторонних частей. Лежат в приложении и копируются рядом с файлами.
    public var license: URL { support.appending(path: "License.rtf") }

    let home: EngineHome
    /// Папка с `ntdll.so` и `ntdll.dll`: лежит внутри приложения.
    let support: URL

    public init(home: EngineHome, support: URL) { (self.home, self.support) = (home, support.appending(path: "dx12")) }

    private var folder: URL { home.engine.appending(path: "dx12") }
    /// Нетронутая копия файлов Apple: из неё режим собирается заново после переустановки движка.
    private var saved: URL { home.root.appending(path: "Downloads/apple") }
    private var marker: URL { folder.appending(path: "ready.txt") }

    static let factory = ["x86_64-unix/ntdll.so": "e7f96590462d88226716da14cbb3393b565f226899fe8a2ceefac572fa172253",
                          "x86_64-windows/ntdll.dll": "49c6021caaecb2312267a1f2264a4a2c24ff6bd3feb4352eadfdcb13dee6b1a7"]
    private static let own = ["x86_64-unix/ntdll.so": "ntdll.so", "x86_64-windows/ntdll.dll": "ntdll.dll"]

    /// Версия подключённого набора Apple, например «3.0».
    public var version: String? {
        guard let text = try? String(contentsOf: marker, encoding: .utf8) else { return nil }
        return text.split(separator: "\n").first.map(String.init)
    }

    /// Открытый образ Apple, если он есть среди подключённых дисков.
    public static func findImage(in volumes: URL = URL(filePath: "/Volumes")) -> URL? {
        let disks = (try? FileManager.default.contentsOfDirectory(at: volumes, includingPropertiesForKeys: nil)) ?? []
        return disks.sorted { $0.path > $1.path }.first { isComplete($0.appending(path: "redist/lib")) }
    }

    private static func isComplete(_ lib: URL) -> Bool {
        ["external/libd3dshared.dylib", "external/D3DMetal.framework/D3DMetal", "wine/x86_64-windows/d3d12.dll", "wine/x86_64-windows/dxgi.dll", "wine/x86_64-unix/d3d12.so"]
            .allSatisfy { FileManager.default.fileExists(atPath: lib.appending(path: $0).path) }
    }

    /// Ставит режим из образа, который человек скачал у Apple. Лицензию он к этому моменту уже принял в окне Basalt.
    public func install(from file: URL) async throws {
        let files = FileManager.default, desk = home.downloads.appending(path: "directx12.open")
        try? files.removeItem(at: desk)
        try files.createDirectory(at: desk, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: desk) }
        // Работаем со своей копией: на APFS она не занимает места, а файл человека остаётся как был.
        let copy = desk.appending(path: "image.dmg"), outer = desk.appending(path: "outer"), inner = desk.appending(path: "inner")
        do { try files.copyItem(at: file, to: copy) } catch { throw Problem.unreadable }
        try await attach(copy, to: outer)
        do {
            // Нужное лежит во втором образе внутри первого. Можно выбрать и сразу второй.
            var image = outer
            if !Self.isComplete(outer.appending(path: "redist/lib")) {
                let names = (try? files.contentsOfDirectory(atPath: outer.path)) ?? []
                guard let name = names.first(where: { $0.hasPrefix("Evaluation environment") && $0.hasSuffix(".dmg") }) else { throw Problem.notApple }
                try await attach(outer.appending(path: name), to: inner)
                image = inner
            }
            guard Self.isComplete(image.appending(path: "redist/lib")) else { throw Problem.notApple }
            let info = NSDictionary(contentsOf: image.appending(path: "redist/lib/external/D3DMetal.framework/Resources/Info.plist"))
            let found = info?["CFBundleShortVersionString"] as? String ?? "?"
            guard found == Self.version else { throw Problem.otherVersion(found) }
            // Человек соглашался с текстом, который показал Basalt. В образе должен быть он же.
            guard try Data(contentsOf: image.appending(path: "License.rtf")) == Data(contentsOf: license) else { throw Problem.otherVersion(found) }
            try connect(image)
        } catch {
            await detach([inner, outer])
            throw error
        }
        await detach([inner, outer])
    }

    /// Открывает образ в своей папке: на рабочем столе и в Finder он не появляется.
    private func attach(_ image: URL, to place: URL) async throws {
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        let process = Process(), input = Pipe()
        process.executableURL = URL(filePath: "/usr/bin/hdiutil")
        process.arguments = ["attach", image.path, "-readonly", "-nobrowse", "-noautoopen", "-mountpoint", place.path]
        process.environment = ["PATH": "/usr/bin:/bin", "PAGER": "/bin/cat"]
        (process.standardOutput, process.standardError, process.standardInput) = (FileHandle.nullDevice, FileHandle.nullDevice, input)
        // Второй образ спрашивает согласие с той же лицензией. Человек уже дал его в окне Basalt.
        try input.fileHandleForWriting.write(contentsOf: Data("Y\n".utf8))
        try input.fileHandleForWriting.close()
        guard try await process.finish(within: 120) == 0 else { throw Problem.unreadable }
    }

    private func detach(_ places: [URL]) async {
        for place in places where FileManager.default.fileExists(atPath: place.path) {
            for arguments in [["detach", place.path], ["detach", place.path, "-force"]] {
                let process = Process()
                process.executableURL = URL(filePath: "/usr/bin/hdiutil")
                process.arguments = arguments
                (process.standardOutput, process.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice)
                if (try? await process.finish(within: 60)) == 0 { break }
            }
        }
    }

    /// Копирует файлы с образа и включает режим.
    public func connect(_ image: URL) throws {
        let files = FileManager.default, lib = image.appending(path: "redist/lib")
        guard Self.isComplete(lib) else { throw Problem.notApple }
        let fresh = saved.appendingPathExtension("new")
        try? files.removeItem(at: fresh)
        defer { try? files.removeItem(at: fresh) }
        try files.createDirectory(at: fresh, withIntermediateDirectories: true)
        try files.copyItem(at: lib, to: fresh.appending(path: "lib"))
        // Лицензия Apple требует хранить её текст рядом с файлами.
        for note in ["License.rtf", "Acknowledgements.rtf", "Read Me.rtf"] where files.fileExists(atPath: image.appending(path: note).path) {
            try files.copyItem(at: image.appending(path: note), to: fresh.appending(path: note))
        }
        // Проверяем уже свою копию: именно она будет работать.
        for name in ["external/libd3dshared.dylib", "external/D3DMetal.framework"] {
            guard Self.isSignedByApple(fresh.appending(path: "lib/\(name)")) else { throw Problem.notApple }
        }
        try? files.removeItem(at: saved)
        try files.moveItem(at: fresh, to: saved)
        try assemble()
    }

    static func isSignedByApple(_ file: URL) -> Bool {
        var code: SecStaticCode?, rule: SecRequirement?
        guard SecStaticCodeCreateWithPath(file as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString("anchor apple" as CFString, [], &rule) == errSecSuccess else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate), rule) == errSecSuccess
    }

    /// Собирает вторую копию рядом и ставит на место одним движением. На диске APFS одинаковые файлы место не занимают.
    func assemble() throws {
        let files = FileManager.default, usual = home.engine.appending(path: "wine")
        for (name, sum) in Self.factory {
            guard try Data(contentsOf: usual.appending(path: "lib/wine/\(name)")).sha256 == sum else { throw Problem.engineVersion }
        }
        let fresh = home.engine.appending(path: "dx12.new")
        try? files.removeItem(at: fresh)
        defer { try? files.removeItem(at: fresh) }
        try files.createDirectory(at: fresh, withIntermediateDirectories: true)
        try files.copyItem(at: usual, to: fresh.appending(path: "wine"))
        let modules = fresh.appending(path: "wine/lib/wine"), apple = saved.appending(path: "lib")
        // Библиотеки Windows не копируем, а делаем вторыми именами тех же файлов: только тогда wineserver даёт им
        // одинаковые адреса во всех программах. На это рассчитывает Steam, когда встраивает в игру свой оверлей.
        for part in ["x86_64-windows", "i386-windows"] {
            let source = usual.appending(path: "lib/wine/\(part)"), target = modules.appending(path: part)
            try files.removeItem(at: target)
            try files.createDirectory(at: target, withIntermediateDirectories: true)
            for name in try files.contentsOfDirectory(atPath: source.path) {
                try files.linkItem(at: source.appending(path: name), to: target.appending(path: name))
            }
        }
        try files.copyItem(at: apple.appending(path: "external"), to: fresh.appending(path: "wine/lib/external"))
        for part in ["x86_64-unix", "x86_64-windows"] {
            for name in try files.contentsOfDirectory(atPath: apple.appending(path: "wine/\(part)").path) {
                try replace(modules.appending(path: "\(part)/\(name)"), with: apple.appending(path: "wine/\(part)/\(name)"))
            }
        }
        for (target, name) in Self.own { try EngineHome.place(support.appending(path: name), at: modules.appending(path: target)) }
        let info = NSDictionary(contentsOf: apple.appending(path: "external/D3DMetal.framework/Resources/Info.plist"))
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        try "\(version)\n\(stamp())\n".write(to: fresh.appending(path: "ready.txt"), atomically: true, encoding: .utf8)
        try? files.removeItem(at: folder)
        try files.moveItem(at: fresh, to: folder)
    }

    /// Отпечаток наших файлов и способа сборки: по нему видно, что приложение обновилось.
    private func stamp() throws -> String {
        try "2 " + Self.own.values.sorted().map { try Data(contentsOf: support.appending(path: $0)).sha256 }.joined(separator: " ")
    }

    /// Пересобирает режим, если движок переустановили или приложение принесло новые файлы.
    public func refresh() throws {
        // Прежние сборки качали архив сами. Недокачанное им больше ни к чему.
        for name in ["directx12.tar.xz", "directx12.tar.xz.part"] { try? FileManager.default.removeItem(at: home.downloads.appending(path: name)) }
        guard Self.isComplete(saved.appending(path: "lib")) else { return }
        let text = try? String(contentsOf: marker, encoding: .utf8)
        if try text?.split(separator: "\n").last.map(String.init) != stamp() { try assemble() }
    }

    /// Убирает режим вместе с копией файлов Apple.
    public func disconnect() throws {
        for item in [folder, saved] where FileManager.default.fileExists(atPath: item.path) { try FileManager.default.removeItem(at: item) }
    }

    private func replace(_ target: URL, with source: URL) throws {
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.copyItem(at: source, to: target)
    }
}
