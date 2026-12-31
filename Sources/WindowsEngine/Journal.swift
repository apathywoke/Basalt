import Darwin
import Foundation

/// Журнал работы Basalt: короткие записи о том, что программа делала и что не получилось.
///
/// Лежит только на этом Mac (`Logs/basalt.log`) и никуда не отправляется. Личное вырезается до записи: имя пользователя в
/// путях, номер и имя аккаунта Steam, почта. Названий игр нет, только их номера в магазине. Старше 14 дней не храним.
public final class Journal: @unchecked Sendable {
    public enum Level: String, Sendable { case info = "     ", warning = "ВНИМ ", error = "ОШИБ " }

    public static let shared = Journal(folder: EngineHome().logs)

    static let sizeLimit = 1_000_000
    static let lifetime: TimeInterval = 14 * 86_400

    private let queue = DispatchQueue(label: "app.basalt.journal", qos: .utility)
    // Дальше всё меняется только в своей очереди.
    private var folder: URL
    private var handle: FileHandle?
    private var enabled = false
    private var secrets: Set<String> = []
    private var listener: (@Sendable (String, String, String?) -> Void)?
    private let clock: DateFormatter = {
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return clock
    }()

    public init(folder: URL) { self.folder = folder }

    private var file: URL { folder.appending(path: "basalt.log") }
    private var older: URL { folder.appending(path: "basalt.old.log") }

    public var isOn: Bool {
        get { queue.sync { enabled } }
        set {
            queue.sync {
                guard newValue != enabled else { return }
                if newValue {
                    enabled = true
                    removeStale()
                } else {
                    close()
                    enabled = false
                }
            }
        }
    }

    /// Проверки пишут в свою папку, а не в журнал пользователя.
    public func move(to folder: URL) {
        queue.sync {
            close()
            self.folder = folder
        }
    }

    // MARK: Запись

    public func note(_ area: String, _ text: String, _ level: Level = .info) {
        let now = Date()
        queue.async { [self] in append(now, area, text, level) }
    }

    public func warn(_ area: String, _ text: String) { note(area, text, .warning) }

    /// Последние записи о том, что было перед ошибкой. Личное из них уже вырезано.
    public func tail(_ count: Int) -> [String] {
        queue.sync {
            guard enabled, let handle = try? FileHandle(forReadingFrom: file), let end = try? handle.seekToEnd() else { return [] }
            defer { try? handle.close() }
            try? handle.seek(toOffset: end > 16_000 ? end - 16_000 : 0)
            return String(decoding: (try? handle.readToEnd()) ?? Data(), as: UTF8.self).split(separator: "\n").suffix(count).map(String.init)
        }
    }

    /// Кому ещё рассказать об ошибке: место, что случилось и номер ошибки без её текста.
    public var onFailure: (@Sendable (_ area: String, _ text: String, _ code: String?) -> Void)? {
        get { queue.sync { listener } }
        set { queue.sync { listener = newValue } }
    }

    public func fail(_ area: String, _ text: String, _ error: Error? = nil) {
        onFailure?(area, text, error.map { "\(($0 as NSError).domain) \(($0 as NSError).code)" })
        note(area, error.map { "\(text): \(Self.describe($0))" } ?? text, .error)
    }

    /// Перед падением: ждёт, пока запись окажется на диске.
    public func lastWords(_ text: String) {
        let now = Date()
        queue.sync {
            append(now, "сбой", text, .error)
            try? handle?.synchronize()
        }
    }

    public func flush() { queue.sync {} }

    /// Без адресов: в ссылках на скачивание бывают временные ключи.
    public static func describe(_ error: Error) -> String {
        if let problem = error as? EngineProblem { return "\(problem)" }
        if let problem = error as? DirectX12.Problem { return "\(problem)" }
        let plain = error as NSError
        return "\(plain.domain) \(plain.code) \(plain.localizedDescription)"
    }

    private func append(_ date: Date, _ area: String, _ text: String, _ level: Level) {
        guard enabled, let handle = openFile() else { return }
        let line = "\(clock.string(from: date)) \(level.rawValue)\(area): \(redact(text).replacingOccurrences(of: "\n", with: " ⏎ "))\n"
        let data = Data(line.utf8)
        do { try handle.write(contentsOf: data) } catch { return close() }
        if size(of: handle) > Self.sizeLimit { turnPage() }
    }

    private func openFile() -> FileHandle? {
        if let handle {
            if isCurrent(handle) { return handle }
            close()
        }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Бывает открыто две копии Basalt, например старая и новая. С O_APPEND каждая строка целиком встаёт в конец файла,
        // а не поверх того, что тем временем дописала другая копия.
        let descriptor = open(file.path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0o644)
        handle = descriptor < 0 ? nil : FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        return handle
    }

    /// Другая копия Basalt могла начать новый файл, а этот уже отложить.
    private func isCurrent(_ handle: FileHandle) -> Bool {
        var own = stat(), now = stat()
        return fstat(handle.fileDescriptor, &own) == 0 && stat(file.path, &now) == 0 && own.st_ino == now.st_ino && own.st_dev == now.st_dev
    }

    private func size(of handle: FileHandle) -> Int {
        var own = stat()
        return fstat(handle.fileDescriptor, &own) == 0 ? Int(own.st_size) : 0
    }

    /// Журнал полон: откладываем его и начинаем новый. Замок нужен, чтобы вторая копия не отложила следом почти пустой файл.
    private func turnPage() {
        let lock = open(folder.path, O_RDONLY | O_CLOEXEC)
        if lock >= 0 { flock(lock, LOCK_EX) }
        defer { if lock >= 0 { Darwin.close(lock) } }
        if let handle, isCurrent(handle) { rename(file.path, older.path) }
        close()
    }

    private func close() {
        try? handle?.close()
        handle = nil
    }

    private func removeStale() {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in files where file.pathExtension == "log" {
            let changed = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
            if -changed.timeIntervalSinceNow > Self.lifetime { try? FileManager.default.removeItem(at: file) }
        }
    }

    // MARK: Личные данные

    /// Имя аккаунта не должно попасть в журнал даже внутри чужого сообщения об ошибке.
    public func hide(_ word: String) { queue.async { if word.count >= 3 { self.secrets.insert(word) } } }

    private static let rules: [(NSRegularExpression, String)] = [
        (#"(/Users/|\\[Uu]sers\\+)[^/\\\s"',;:]+"#, "$1…"),
        (#"\b7656119\d{10}\b"#, "<steam>"), (#"\[U:1:\d+\]"#, "<steam>"),
        (#"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, "<почта>"),
        (#"(https?://[^\s?"]+)\?[^\s"]+"#, "$1?…"),
    ].map { (try! NSRegularExpression(pattern: $0.0), $0.1) }

    private func redact(_ text: String) -> String {
        var clean = text
        for (rule, replacement) in Self.rules {
            clean = rule.stringByReplacingMatches(in: clean, range: NSRange(clean.startIndex..., in: clean), withTemplate: replacement)
        }
        for word in secrets { clean = clean.replacingOccurrences(of: word, with: "<имя>", options: .caseInsensitive) }
        return clean
    }

    // MARK: Файлы

    /// Стирает журнал вместе с сообщениями Steam и графики.
    public func erase() {
        queue.sync {
            close()
            for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where file.pathExtension == "log" {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }

    public var location: URL { queue.sync { FileManager.default.fileExists(atPath: file.path) ? file : folder } }

    /// Собирает архив для разработчика: журнал, сообщения Steam, сведения о Mac и отчёт macOS о сбое, если он был.
    /// `problem`: рассказ об одной игре. Тогда берём и свежие сообщения графики.
    public func makeReport(system: String, crash: URL?, problem: String? = nil) throws -> URL {
        let files = FileManager.default, day = Date().formatted(.iso8601.year().month().day())
        let base = files.temporaryDirectory.appending(path: "basalt-report-\(UUID().uuidString)"), inside = base.appending(path: "Basalt-report-\(day)")
        try files.createDirectory(at: inside, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: inside) }
        try queue.sync {
            func text(_ file: URL) -> String { (try? Data(contentsOf: file)).map { String(decoding: $0.suffix(400_000), as: UTF8.self) } ?? "" }
            var parts = ["journal.txt": text(older) + text(file), "steam.txt": text(folder.appending(path: "steam.log")), "system.txt": system]
            if let problem {
                parts["problem.txt"] = problem
                let logs = (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
                parts["graphics.txt"] = logs.filter { file in
                    let name = file.lastPathComponent, changed = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    // Свои сообщения графики есть и у окон Steam, но к игре они не относятся.
                    return ["_dxgi.log", "_d3d11.log", "_d3d10core.log", "_d3d12.log"].contains { name.hasSuffix($0) } && !name.hasPrefix("steam") && changed.timeIntervalSinceNow > -86_400
                }.sorted { $0.lastPathComponent < $1.lastPathComponent }.map { (name: $0.lastPathComponent, text: String(text($0).suffix(40_000))) }.filter { !$0.text.isEmpty }.map { "== \($0.name)\n\($0.text)\n" }.joined()
            }
            if let crash { parts["crash.txt"] = Self.withoutDeviceMarks(text(crash)) }
            for (name, content) in parts where !content.isEmpty {
                try redact(content).write(to: inside.appending(path: name), atomically: true, encoding: .utf8)
            }
        }
        let archive = base.appending(path: "Basalt-report-\(day).zip"), zip = Process()
        zip.executableURL = URL(filePath: "/usr/bin/ditto")
        zip.arguments = ["-c", "-k", "--keepParent", inside.path, archive.path]
        try zip.run()
        zip.waitUntilExit()
        guard zip.terminationStatus == 0 else { throw EngineProblem.step("архив") }
        return archive
    }

    /// Отчёт macOS помечен номерами устройства и сеанса. Для разбора сбоя они не нужны.
    static func withoutDeviceMarks(_ text: String) -> String {
        text.replacingOccurrences(of: #""(crashReporterKey|bootSessionUUID|sleepWakeUUID|incident|incident_id|deviceIdentifierForVendor)"\s*:\s*"[^"]*""#,
                                  with: #""$1":"…""#, options: .regularExpression)
    }
}
