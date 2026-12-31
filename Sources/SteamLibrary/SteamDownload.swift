import Foundation

/// Загрузка игры, которая ещё не установлена.
public struct SteamDownload: Equatable, Sendable {
    public enum Stage: Equatable, Sendable {
        /// Steam отводит место и считает размер.
        case preparing
        case downloading
        /// Всё скачано, Steam раскладывает файлы.
        case installing
        /// Стоит: на паузе, в очереди или Steam закрыт.
        case stopped
    }

    public var stage: Stage
    public var received: Int64
    public var total: Int64
    /// Распакованная игра: сколько её файлов было готово, когда Steam об этом говорил, и сколько будет всего.
    public var staged: Int64
    public var stageTotal: Int64
    /// Сколько файлов игры лежит на диске прямо сейчас.
    public var written: Int64?
    /// Последняя скорость, которую назвал Steam, байт в секунду, и когда это было.
    public var rate = 0.0
    public var heard: Date?
    /// Стоит, потому что Steam занят другой игрой, пусть даже её обновлением.
    public var isQueued = false

    public init(stage: Stage, received: Int64, total: Int64, staged: Int64 = 0, stageTotal: Int64 = 0, written: Int64? = nil) {
        (self.stage, self.received, self.total, self.staged, self.stageTotal, self.written) = (stage, received, total, staged, stageTotal, written)
    }
}

/// Журнал загрузок Steam. Пока игра качается, свою запись о ней Steam не трогает: ни проценты, ни даже то, что загрузка идёт, там
/// не меняются. Живое состояние есть только здесь.
public final class DownloadLog: @unchecked Sendable {
    struct State: Equatable {
        var stage = SteamDownload.Stage.stopped
        var received: Int64 = 0, total: Int64 = 0, staged: Int64 = 0, stageTotal: Int64 = 0
        /// Скачано с последнего точного числа. Раз в минуту Steam пишет среднюю скорость, и вместе они сходятся с точностью около процента.
        var extra: Int64 = 0
        var rate = 0.0
        var heard: Date?
        /// Когда о загрузке писали в последний раз.
        var touched = Date.distantPast
    }

    private static let clock: DateFormatter = {
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return clock
    }()

    /// [2026-12-31 16:22:07] …
    private static func date(_ line: Substring) -> Date? {
        guard line.hasPrefix("["), let end = line.firstIndex(of: "]") else { return nil }
        return clock.date(from: String(line[line.index(after: line.startIndex)..<end]))
    }

    private static func count(_ line: Substring, to states: inout [Int: State]) {
        guard let start = line.range(of: "] Current download rate: ")?.upperBound, let speed = Double(line[start...].prefix { $0.isNumber || $0 == "." }), let now = date(line) else { return }
        let busy = states.filter { $0.value.stage == .downloading }
        for (id, state) in busy {
            guard let heard = state.heard else { continue }
            let rate = speed * 125_000 / Double(busy.count), seconds = min(max(now.timeIntervalSince(heard), 0), 90)
            states[id]?.extra = state.extra + Int64(rate * seconds)
            states[id]?.rate = rate
            states[id]?.heard = now
            states[id]?.touched = now
        }
    }

    private let file: URL
    private let lock = NSLock()
    private var offset: UInt64?
    private var rest = ""
    private var states: [Int: State] = [:]

    public init(steam root: URL) { file = root.appending(path: "logs/content_log.txt") }

    /// Дочитывает новое. В первый раз хватает конца журнала: раньше о нынешних загрузках ничего нет.
    func read() -> [Int: State] {
        lock.lock()
        defer { lock.unlock() }
        guard let handle = try? FileHandle(forReadingFrom: file), let end = try? handle.seekToEnd() else { return states }
        defer { try? handle.close() }
        // Steam начал журнал заново.
        if let old = offset, end < old { (offset, rest) = (0, "") }
        let from = offset ?? (end > 4_000_000 ? end - 4_000_000 : 0)
        guard end > from else { return states }
        try? handle.seek(toOffset: from)
        guard let data = try? handle.readToEnd() else { return states }
        offset = from + UInt64(data.count)
        let text = rest + String(decoding: data, as: UTF8.self)
        // Последняя строка может быть дописана не до конца.
        let whole = text.lastIndex(where: \.isNewline)
        rest = whole.map { String(text[text.index(after: $0)...]) } ?? text
        if let whole { Self.apply(text[...whole], to: &states) }
        return states
    }

    static func apply(_ text: Substring, to states: inout [Int: State]) {
        for line in text.split(whereSeparator: \.isNewline) {
            // Steam открыли заново: прежние загрузки сами не идут.
            if line.contains("] Client version: ") { for id in states.keys { states[id]?.stage = .stopped } }
            if line.contains("] Current download rate: ") { count(line, to: &states) }
            guard let mark = line.range(of: "] AppID ") else { continue }
            let tail = line[mark.upperBound...]
            guard let space = tail.firstIndex(of: " "), let id = Int(tail[..<space]) else { continue }
            let event = tail[tail.index(after: space)...]
            defer { if states[id] != nil, let now = date(line) { states[id]?.touched = now } }
            if event.hasPrefix("App update changed : ") {
                if let stage = stage(event.dropFirst(21), now: states[id]?.stage) { states[id, default: State()].stage = stage }
            } else if event.hasPrefix("state changed : ") {
                if event.contains("(Suspended)") || event.contains("(Disabled)") || !event.contains("Update Running") { states[id]?.stage = .stopped }
            } else if event.hasPrefix("update started : ") {
                states[id, default: State()].touched = date(line) ?? .distantPast
                let (load, stage) = (pair(event, "download "), pair(event, "stage "))
                if let load { (states[id, default: State()].received, states[id, default: State()].total) = load }
                (states[id, default: State()].extra, states[id, default: State()].heard) = (0, date(line))
                if let stage { (states[id, default: State()].staged, states[id, default: State()].stageTotal) = stage }
            }
        }
    }

    /// «Running Update,Downloading,Staging,»
    private static func stage(_ text: Substring, now: SteamDownload.Stage?) -> SteamDownload.Stage? {
        if text.contains("Stopping") || text.hasPrefix("None") { return .stopped }
        if text.contains("Committing") { return .installing }
        if text.contains("Downloading") || text.contains("Staging") { return .downloading }
        // Просто «Running Update,» проскакивает между шагами, меняться из-за него нечему.
        if text.trimmingCharacters(in: CharacterSet(charactersIn: ", ")) == "Running Update" { return now == nil || now == .stopped ? .preparing : nil }
        return .preparing
    }

    /// «download 1435424992/4035644016»
    private static func pair(_ text: Substring, _ name: String) -> (Int64, Int64)? {
        guard let start = text.range(of: name)?.upperBound else { return nil }
        let parts = text[start...].prefix { $0.isNumber || $0 == "/" }.split(separator: "/").compactMap { Int64($0) }
        return parts.count == 2 && parts[1] > 0 ? (parts[0], parts[1]) : nil
    }
}

extension Steam {
    /// `opened`: когда открыли нынешний Steam, `nil`: он закрыт. То, что осталось в журнале от прошлого запуска, уже не идёт.
    public func downloads(_ log: DownloadLog, opened: Date?) -> [Int: SteamDownload] {
        let states = log.read()
        func isLive(_ state: DownloadLog.State) -> Bool { opened.map { state.touched >= $0.addingTimeInterval(-1) } ?? false }
        let isBusy = states.values.contains { $0.stage != .stopped && isLive($0) }
        var result: [Int: SteamDownload] = [:]
        for (id, manifest) in manifests() {
            // Бит 4: игра уже установлена, это её обновление. Играть оно не мешает.
            guard (manifest["StateFlags"]?.int ?? 0) & 4 == 0 else { continue }
            func number(_ key: String) -> Int64 { Int64(manifest[key]?.int ?? 0) }
            var load = SteamDownload(stage: .stopped, received: number("BytesDownloaded"), total: number("BytesToDownload"), staged: number("BytesStaged"), stageTotal: number("BytesToStage"))
            if let state = states[id] {
                if isLive(state) { load.stage = state.stage }
                // В записи считаются и общие библиотеки, их Steam докачивает отдельно и раньше самой игры.
                let shared = max(load.total - state.total, 0), sharedFiles = max(load.stageTotal - state.stageTotal, 0)
                let counted = state.received + state.extra
                // На паузе точное число уже стоит в самой записи.
                // При первой загрузке общие библиотеки уже учтены в скорости, а в точном числе после паузы их нет.
                let done = counted + (state.received > 0 ? shared : 0)
                if load.stage != .stopped, state.total > 0, done >= load.received {
                    let total = max(load.total, state.total)
                    (load.received, load.total) = (load.stage == .downloading ? min(done, total / 100 * 99) : min(done, total), total)
                    (load.rate, load.heard) = (state.rate, state.heard)
                    (load.staged, load.stageTotal) = (state.staged + (state.staged > 0 ? sharedFiles : 0), max(load.stageTotal, state.stageTotal))
                }
            }
            if load.stage == .preparing, load.total > 0, load.received >= load.total { load.stage = .installing }
            if load.stage == .stopped { load.isQueued = isBusy }
            // Диск без «пустых» файлов сразу занимает весь размер: по нему ничего не узнать.
            if load.stage == .downloading { load.written = written(id).flatMap { load.stageTotal > 10_000_000 && load.received * 2 < load.total && $0 >= load.stageTotal / 100 * 98 ? nil : $0 } }
            result[id] = load
        }
        return result
    }

    /// Steam заранее отводит файлам полный размер, поэтому считаем не его, а место, занятое на самом деле.
    private func written(_ id: Int) -> Int64? {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey]
        for library in libraries() {
            let folder = library.appending(path: "downloading/\(id)")
            guard FileManager.default.fileExists(atPath: folder.path), let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys)) else { continue }
            return files.reduce(Int64(0)) { sum, file in sum + Int64((try? (file as? URL)?.resourceValues(forKeys: keys))?.totalFileAllocatedSize ?? 0) }
        }
        return nil
    }
}
