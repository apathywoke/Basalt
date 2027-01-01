import IOKit.ps
import Observation
import SwiftUI
import WindowsEngine

/// Одна запись диагностики. Ни имени, ни аккаунта, ни путей, ни постоянного номера человека тут нет, а вместо времени только день.
struct DiagnosticRecord: Codable, Equatable {
    enum Kind: String, Codable { case game, error }

    /// Только в расширенной.
    struct Details: Codable, Equatable {
        var usualFPS: Int?
        var hitches: Int?
        var reasons: [String: Int]?
        var samples: [FrameSample]?
        var freezes: [Freeze]?
        var mode: String?
        var exitCodes: [Int]?
        var screen: String?
        var freeDisk: Int?
        var onBattery: Bool?
        var journal: [String]?
    }

    var kind: Kind
    var day: String
    var basalt: String, system: String, chip: String, memory: String
    var game: Int?
    var seconds: Int?
    var fps: Int?
    var slowPercent: Int?
    /// Чем кончилась, если плохо: `crashed`, `noStart`, `froze`, `hung`.
    var ending: String?
    var area: String?
    var what: String?
    var code: String?
    /// Одинаковые ошибки за день складываем в одну запись.
    var times: Int?
    var details: Details?
}

/// Диагностика двух уровней. Базовая: что сломалось. Расширенная: почему. Обе лежат на этом Mac и никуда не отправляются.
/// Всё считается после игры, а во время неё движок раз в 10 секунд пишет одну строку.
@MainActor @Observable
final class Diagnostics {
    enum Level: Int { case off, basic, extended }

    static let shared = Diagnostics()
    static let limit = 200, lifetime = 30

    private(set) var records: [DiagnosticRecord] = []
    private(set) var level = Level.off
    @ObservationIgnored private let file: URL
    @ObservationIgnored private var lastRun: [Int: Date] = [:]
    @ObservationIgnored private static let disk = DispatchQueue(label: "app.basalt.diagnostics", qos: .utility)

    init(file: URL = EngineHome.standard.appending(path: "Diagnostics/records.json")) { self.file = file }

    static func level(_ settings: Settings) -> Level { !settings.basicDiagnostics ? .off : settings.extendedDiagnostics ? .extended : .basic }

    /// Выключили: собранное стираем сразу, а не только перестаём дополнять.
    func set(_ new: Level, now: Date = Date()) {
        guard new != level else { return }
        let old = level
        level = new
        if new == .off {
            records = []
            let file = file
            Self.disk.async { try? FileManager.default.removeItem(at: file) }
            return
        }
        if old == .off {
            records = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([DiagnosticRecord].self, from: $0) } ?? []
            if prune(now) { save(now) }
        }
        if new == .basic, records.contains(where: { $0.details != nil }) {
            for index in records.indices { records[index].details = nil }
            save()
        }
    }

    func erase() {
        records = []
        save()
    }

    // MARK: Что записываем

    /// Сколько памяти игра брала по прошлым записям, МБ. Нужно тем, кто играл ещё до проверки памяти.
    func memory(of id: Int) -> Int? { records.filter { $0.game == id }.compactMap { $0.details?.samples?.map(\.memory).max() }.max() }

    /// Игра открылась: дальше новая запись, даже если прошлая закончилась только что.
    func began(_ id: Int) { lastRun[id] = nil }

    /// Игра закончилась.
    func played(_ id: Int, _ session: PlayedSession, mode: String?, now: Date = Date()) {
        guard level != .off else { return }
        change(id, now) { record in
            record.seconds = session.seconds
            record.fps = session.fps
            record.slowPercent = Int(session.slowShare * 100)
            guard level == .extended else { return }
            let trace = session.trace
            var details = record.details ?? Self.surroundings()
            details.usualFPS = trace.usual
            details.hitches = trace.samples.isEmpty ? nil : trace.hitches
            details.reasons = trace.samples.isEmpty ? nil : Dictionary(uniqueKeysWithValues: trace.reasons.map { ($0.key.rawValue, $0.value) })
            details.samples = trace.samples.isEmpty ? nil : trace.shortened()
            details.freezes = trace.freezes.isEmpty ? nil : Array(trace.freezes.sorted { $0.length > $1.length }.prefix(20))
            details.mode = mode
            record.details = details
        }
    }

    /// Игра закончилась плохо. Итог кадров приходит отдельно, раньше или позже, и попадает в ту же запись.
    func ended(_ id: Int, _ ending: String, seconds: Int? = nil, codes: [Int] = [], now: Date = Date()) {
        guard level != .off else { return }
        change(id, now) { record in
            record.ending = ending
            if record.seconds == nil { record.seconds = seconds }
            guard level == .extended else { return }
            var details = record.details ?? Self.surroundings()
            if !codes.isEmpty { details.exitCodes = codes }
            details.journal = Journal.shared.tail(25)
            record.details = details
        }
    }

    func failed(_ area: String, _ what: String, _ code: String?, now: Date = Date()) {
        guard level != .off else { return }
        let day = Self.day(now)
        if let index = records.lastIndex(where: { $0.kind == .error && $0.day == day && $0.area == area && $0.what == what && $0.code == code }) {
            records[index].times = (records[index].times ?? 1) + 1
        } else {
            var record = Self.blank(.error, day)
            (record.area, record.what, record.code, record.times) = (area, what, code, 1)
            if level == .extended {
                record.details = Self.surroundings()
                record.details?.journal = Journal.shared.tail(25)
            }
            records.append(record)
        }
        save()
    }

    private func change(_ id: Int, _ now: Date, _ body: (inout DiagnosticRecord) -> Void) {
        let isSame = lastRun[id].map { now.timeIntervalSince($0) < 60 } ?? false
        lastRun[id] = now
        if isSame, let index = records.lastIndex(where: { $0.kind == .game && $0.game == id }) { body(&records[index]) } else {
            var record = Self.blank(.game, Self.day(now))
            record.game = id
            body(&record)
            records.append(record)
        }
        save()
    }

    #if DEBUG
    func preview(_ records: [DiagnosticRecord]) { self.records = records }
    #endif

    // MARK: Мелочи

    private static func blank(_ kind: DiagnosticRecord.Kind, _ day: String) -> DiagnosticRecord {
        let mac = MacInfo.current
        return DiagnosticRecord(kind: kind, day: day, basalt: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?", system: mac.system, chip: mac.chip, memory: mac.memory)
    }

    private static func surroundings() -> DiagnosticRecord.Details {
        var details = DiagnosticRecord.Details()
        if let screen = NSScreen.main { details.screen = "\(Int(screen.frame.width))x\(Int(screen.frame.height)) \(screen.maximumFramesPerSecond) Hz" }
        let free = try? URL.applicationSupportDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        details.freeDisk = free.map { Int($0 / 1_000_000_000) }
        if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() {
            details.onBattery = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? == kIOPMBatteryPowerKey
        }
        return details
    }

    private static func day(_ date: Date) -> String { date.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day()) }

    private func prune(_ now: Date) -> Bool {
        let oldest = Self.day(now.addingTimeInterval(-Double(Self.lifetime) * 86_400)), count = records.count
        records.removeAll { $0.day < oldest }
        return records.count != count
    }

    private func save(_ now: Date = Date()) {
        _ = prune(now)
        if records.count > Self.limit { records.removeFirst(records.count - Self.limit) }
        let records = records, file = file
        Self.disk.async {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(records) { try? data.write(to: file, options: .atomic) }
        }
    }

    /// Для проверок: ждёт, пока всё окажется на диске.
    static func flush() { disk.sync {} }

    /// Запись целиком, такой, какая она есть.
    static func text(_ record: DiagnosticRecord) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(record)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}

// MARK: - Настройки

struct DiagnosticsPanel: View {
    @Environment(Preferences.self) private var preferences
    @Environment(Navigator.self) private var navigator

    var body: some View {
        @Bindable var preferences = preferences
        Panel(title: tr("Диагностика")) {
            Switch(tr("Базовая"), tr("Какая игра шла, её FPS, вылеты и ошибки Basalt и Steam. Без имени аккаунта и почты"), $preferences.values.basicDiagnostics)
            if preferences.basicDiagnostics {
                Switch(tr("Расширенная"), tr("Помогает понять, почему падают кадры: нагрев, память, процессор. При ошибке добавляет последние записи журнала"), $preferences.values.extendedDiagnostics)
                Line(tr("Всё остаётся на этом Mac"), tr("Никуда не отправляется. Каждую запись можно посмотреть")) {
                    Button(tr("Посмотреть")) { navigator.isShowingDiagnostics = true }.buttonStyle(QuietButton())
                }
            }
        }
    }
}

struct DiagnosticsDialog: View {
    @Environment(LibraryStore.self) private var store
    @Environment(Navigator.self) private var navigator

    private func title(_ record: DiagnosticRecord) -> String {
        guard record.kind == .game else { return tr("Ошибка Basalt или Steam") }
        let name = store.games.first { $0.id == record.game }?.name ?? "\(record.game ?? 0)"
        return ([name] + [record.fps.map { "\($0) FPS" }].compactMap(\.self)).joined(separator: " · ")
    }

    var body: some View {
        let records = Diagnostics.shared.records
        Dialog(width: 580, close: { navigator.isShowingDiagnostics = false }) {
            Text(tr("Что записано")).font(.system(size: 20, weight: .bold)).accessibilityAddTraits(.isHeader)
            Text(tr("Здесь всё целиком, ничего не спрятано. Записи старше 30 дней удаляются сами."))
                .font(.system(size: 13)).foregroundStyle(.white.opacity(0.7)).fixedSize(horizontal: false, vertical: true)
            if records.isEmpty {
                Text(tr("Пока пусто. Записи появятся после игры или ошибки.")).font(.system(size: 14)).foregroundStyle(.white.opacity(0.7)).padding(.vertical, 20)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        ForEach(Array(records.enumerated().reversed()), id: \.offset) { _, record in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(title(record)).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                                    Spacer()
                                    Text(record.day).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                                }
                                Text(Diagnostics.text(record)).font(.system(size: 11, design: .monospaced)).foregroundStyle(.white.opacity(0.75)).textSelection(.enabled)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(14)
                }
                .frame(maxHeight: 380)
                .background(.black.opacity(0.3), in: .rect(cornerRadius: 12, style: .continuous))
            }
            HStack(spacing: 12) {
                if !records.isEmpty { Button(tr("Удалить всё")) { Diagnostics.shared.erase() }.buttonStyle(QuietButton(height: 44)) }
                Spacer()
                Button(tr("Готово")) { navigator.isShowingDiagnostics = false }.buttonStyle(PrimaryButton()).keyboardShortcut(.defaultAction)
            }
            .padding(.top, 6)
        }
    }
}
