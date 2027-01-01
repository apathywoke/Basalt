import Foundation

/// Размер картинки в играх на Unity. Unity сама растягивает уменьшенную картинку на весь экран, а размер берёт
/// из реестра Windows: HKCU\Software\<разработчик>\<игра>.
public struct UnityGame: Sendable {
    /// Сделана ли игра на Unity. У версий примерно до 2015 года `app.info` ещё не было, но рядом с игрой лежит `<игра>_Data` с данными.
    public static func isUnity(_ folder: URL) -> Bool {
        let files = FileManager.default
        return ((try? files.contentsOfDirectory(atPath: folder.path)) ?? []).contains { name in
            name.hasSuffix("_Data") && ["app.info", "globalgamemanagers", "mainData"].contains { files.fileExists(atPath: folder.appending(path: "\(name)/\($0)").path) }
        }
    }

    let company: String, product: String

    /// Unity узнаём по файлу `<игра>_Data/app.info`: в нём две строки, разработчик и название.
    public init?(folder: URL) {
        let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        guard let data = items.first(where: { $0.lastPathComponent.hasSuffix("_Data") }),
              let text = try? String(contentsOf: data.appending(path: "app.info"), encoding: .utf8) else { return nil }
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        guard lines.count >= 2, !lines[0].isEmpty, !lines[1].isEmpty else { return nil }
        (company, product) = (lines[0], lines[1])
    }

    init(company: String, product: String) { (self.company, self.product) = (company, product) }

    /// Unity дописывает к имени значения его хеш.
    static func valueName(_ name: String) -> String {
        "\(name)_h\(name.utf8.reduce(UInt32(5381)) { $0 &* 33 ^ UInt32($1) })"
    }

    /// Файл реестра, который задаёт размер картинки. Масштаб 1 возвращает родное разрешение экрана.
    func registryFile(scale: Double, screen: (width: Int, height: Int)) -> String {
        func escaped(_ text: String) -> String { text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") }
        // Чётные числа: некоторые эффекты работают в половинном размере.
        func scaled(_ side: Int) -> Int { scale >= 1 ? side : Int((Double(side) * scale / 2).rounded()) * 2 }
        let values = [("Screenmanager Resolution Use Native", scale >= 1 ? 1 : 0),
                      ("Screenmanager Resolution Width", scaled(screen.width)), ("Screenmanager Resolution Height", scaled(screen.height))]
        return "Windows Registry Editor Version 5.00\r\n\r\n[HKEY_CURRENT_USER\\Software\\\(company)\\\(product)]\r\n"
            + values.map { "\"\(escaped(Self.valueName($0.0)))\"=dword:\(String(format: "%08x", $0.1))\r\n" }.joined()
    }
}
