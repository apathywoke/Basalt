import Foundation

/// Ход загрузки: всё, что нужно показать человеку.
public struct DownloadProgress: Equatable, Sendable {
    public var received: Int64
    public var total: Int64
    /// Байт в секунду. `nil`, пока рано судить.
    public var speed: Double?

    public init(received: Int64, total: Int64, speed: Double? = nil) { (self.received, self.total, self.speed) = (received, total, speed) }

    public var part: Double { total > 0 ? min(Double(received) / Double(total), 1) : 0 }
    public var secondsLeft: Double? {
        guard let speed, speed > 1000 else { return nil }
        return Double(max(total - received, 0)) / speed
    }
}

/// Скорость за последние секунды: без скачков от каждого пакета, но и без памяти о давно прошедшем.
public struct SpeedMeter {
    public init() {}

    private var samples: [(time: TimeInterval, bytes: Int64)] = []
    private let window: TimeInterval = 8
    /// Пока новый файл только начался, показываем прежнюю скорость, чтобы цифры не мигали.
    private(set) var last: Double?

    /// Докачка начинается не с нуля. Уже лежащее на диске скоростью не считаем.
    public mutating func restart() { samples = [] }

    public mutating func add(_ bytes: Int64, at time: TimeInterval) -> Double? {
        samples.append((time, bytes))
        while samples.count > 2, time - samples[1].time >= window { samples.removeFirst() }
        guard let first = samples.first, time - first.time >= 1 else { return last }
        last = Double(bytes - first.bytes) / (time - first.time)
        return last
    }
}

/// Качает файл рядом с целью в `<имя>.part`. Обрыв связи или выход из программы не страшны: продолжит с того же места.
final class Downloader: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    enum Failure: Error { case status(Int), empty }

    private let part: URL
    private let report: @Sendable (Int64) -> Void
    // Дальше всё меняется только в очереди сессии.
    private var handle: FileHandle?
    private var received: Int64 = 0
    private var failure: Error?
    private var reported = Date.distantPast
    private var continuation: CheckedContinuation<Void, Error>?

    private init(part: URL, report: @escaping @Sendable (Int64) -> Void) { (self.part, self.report) = (part, report) }

    /// - Parameter resumes: продолжать ли начатое раньше. Нельзя, если по адресу со временем появляется другой файл.
    static func fetch(_ source: URL, to target: URL, resumes: Bool, attempts: Int = 6, pause: Duration = .seconds(2), report: @escaping @Sendable (Int64) -> Void) async throws {
        let files = FileManager.default, part = target.appendingPathExtension("part")
        try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !resumes { try? files.removeItem(at: part) }
        var attempt = 1
        while true {
            do {
                try await Downloader(part: part, report: report).run(source)
                break
            } catch {
                try Task.checkCancellation()
                // Ошибка сервера вроде 404 сама не пройдёт, а обрыв связи и перегрузка проходят.
                if case Failure.status(let code) = error, code < 500, code != 429, code != 416 { throw error }
                if case Failure.status(416) = error { try? files.removeItem(at: part) }
                Journal.shared.warn("загрузка", "\(target.lastPathComponent), попытка \(attempt) из \(attempts): \(Journal.describe(error))")
                guard attempt < attempts else { throw error }
                try await Task.sleep(for: pause * attempt)
                attempt += 1
            }
        }
        try? files.removeItem(at: target)
        try files.moveItem(at: part, to: target)
    }

    private func run(_ source: URL) async throws {
        let size = (try? FileManager.default.attributesOfItem(atPath: part.path)[.size] as? Int64) ?? 0
        var request = URLRequest(url: source, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        if size > 0 { request.setValue("bytes=\(size)-", forHTTPHeaderField: "Range") }
        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.dataTask(with: request)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                session.delegateQueue.addOperation {
                    self.continuation = continuation
                    task.resume()
                }
            }
        } onCancel: { task.cancel() }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse) async -> URLSession.ResponseDisposition {
        guard let response = response as? HTTPURLResponse else { return .allow }
        guard response.statusCode == 200 || response.statusCode == 206 else {
            failure = Failure.status(response.statusCode)
            return .cancel
        }
        do {
            // 200 вместо 206: сервер продолжать не умеет и шлёт файл с начала.
            if response.statusCode == 200 || !FileManager.default.fileExists(atPath: part.path) { try Data().write(to: part) }
            let file = try FileHandle(forWritingTo: part)
            received = Int64(try file.seekToEnd())
            handle = file
            report(received)
            return .allow
        } catch {
            failure = error
            return .cancel
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        do { try handle?.write(contentsOf: data) } catch {
            // Например, кончилось место.
            failure = error
            return dataTask.cancel()
        }
        received += Int64(data.count)
        if -reported.timeIntervalSinceNow > 0.2 {
            reported = Date()
            report(received)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        try? handle?.close()
        if let error = failure ?? error { continuation?.resume(throwing: error) } else if received == 0 { continuation?.resume(throwing: Failure.empty) } else {
            report(received)
            continuation?.resume()
        }
        continuation = nil
    }
}

/// Файл, который Basalt качает для работы. Сумма не даст поставить подменённый или битый.
struct Component: Sendable {
    let name: String, source: URL, file: String, bytes: Int64
    /// У установщика Steam постоянной суммы нет: Valve обновляет его по тому же адресу. Вместо неё проверяем подпись Valve.
    let sha256: String?

    func isIntact(_ file: URL) -> Bool {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return false }
        guard let expected = sha256 else { return ValveSignature.isValid(data) }
        return Int64(data.count) == bytes && data.sha256 == expected
    }

    /// Качает по очереди и сообщает общий ход. Готовые файлы второй раз не качает.
    static func fetch(_ components: [Component], into folder: URL, report: @escaping @Sendable (DownloadProgress) -> Void) async throws {
        let total = components.reduce(0) { $0 + $1.bytes }, meter = Locked(SpeedMeter())
        var done: Int64 = 0
        for component in components {
            let target = folder.appending(path: component.file), before = done
            if !component.isIntact(target) {
                Journal.shared.note("загрузка", "\(component.name), \(component.bytes) байт")
                meter.with { $0.restart() }
                do {
                    try await Downloader.fetch(component.source, to: target, resumes: component.sha256 != nil) { received in
                        let all = min(before + received, total)
                        let speed = meter.with { $0.add(all, at: ProcessInfo.processInfo.systemUptime) }
                        report(DownloadProgress(received: all, total: total, speed: speed))
                    }
                } catch {
                    if error is CancellationError || Task.isCancelled { throw CancellationError() }
                    if (error as? CocoaError)?.code == .fileWriteOutOfSpace { throw EngineProblem.noSpace }
                    throw EngineProblem.download(component.name)
                }
                guard component.isIntact(target) else {
                    Journal.shared.fail("загрузка", "\(component.name): файл не прошёл проверку")
                    try? FileManager.default.removeItem(at: target)
                    throw EngineProblem.damaged(component.name)
                }
            }
            done += component.bytes
            report(DownloadProgress(received: done, total: total, speed: meter.with { $0.last }))
        }
    }
}

final class Locked<Value>: @unchecked Sendable {
    private var value: Value
    private let lock = NSLock()
    init(_ value: Value) { self.value = value }
    func with<Result>(_ body: (inout Value) -> Result) -> Result { lock.withLock { body(&value) } }
}
