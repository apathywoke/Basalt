import AppKit
import Observation
import WindowsEngine

/// Ошибки, о которых человеку нужно сказать, хотя он в этот момент ничего не нажимал.
@MainActor @Observable
final class Problems {
    struct Problem: Equatable {
        let title: String, detail: String
    }

    static let shared = Problems()
    var current: Problem?

    func show(_ title: String, _ detail: String) { current = Problem(title: title, detail: detail) }
}

/// Замечает, что прошлый запуск кончился падением, и ведёт записи о запуске и выходе.
@MainActor
enum Health {
    /// Отчёт macOS о прошлом падении.
    private(set) static var lastCrash: URL?
    private static var marker: URL { EngineHome.standard.appending(path: "running.txt") }
    private static let reports = URL.homeDirectory.appending(path: "Library/Logs/DiagnosticReports")

    static func start() {
        NSSetUncaughtExceptionHandler { exception in
            Journal.shared.lastWords("исключение \(exception.name.rawValue): \(exception.reason ?? "без причины") | \(exception.callStackSymbols.prefix(12).joined(separator: " | "))")
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                Journal.shared.note("программа", "выход")
                Journal.shared.flush()
                try? FileManager.default.removeItem(at: marker)
            }
        }
        guard Journal.shared.isOn else { return }
        Journal.shared.note("программа", "запуск \(summary)")
        checkLastRun(marker, reports)
        mark()
    }

    static func mark() { try? "\(ProcessInfo.processInfo.processIdentifier)".write(to: marker, atomically: true, encoding: .utf8) }
    static func unmark() { try? FileManager.default.removeItem(at: marker) }

    /// Метка остаётся, только если Basalt закрылся не сам. Но это бывает и при выключении Mac, поэтому о сбое говорим,
    /// лишь когда macOS записала отчёт.
    static func checkLastRun(_ marker: URL, _ reports: URL) {
        guard let text = try? String(contentsOf: marker, encoding: .utf8), let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)),
              pid != ProcessInfo.processInfo.processIdentifier, kill(pid, 0) != 0,
              let started = (try? marker.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else { return }
        let files = (try? FileManager.default.contentsOfDirectory(at: reports, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        func date(_ file: URL) -> Date { (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
        lastCrash = files.filter { $0.lastPathComponent.hasPrefix("Basalt-") && $0.pathExtension == "ips" && date($0) >= started }.max { date($0) < date($1) }
        if lastCrash != nil {
            Journal.shared.fail("программа", "в прошлый раз упала, есть отчёт macOS")
            Problems.shared.show(tr("В прошлый раз Basalt закрылся из-за сбоя"), tr("Игры и настройки на месте. Если это повторяется, собери отчёт и отправь его разработчику."))
        } else {
            Journal.shared.warn("программа", "в прошлый раз закрыта принудительно, отчёта о сбое нет")
        }
    }

    static var summary: String {
        let mac = MacInfo.current, bundle = Bundle.main.infoDictionary
        return "Basalt \(bundle?["CFBundleShortVersionString"] as? String ?? "?") (\(bundle?["CFBundleVersion"] as? String ?? "?")), macOS \(mac.system), \(mac.chip), память \(mac.memory), язык \(Translator.shared.language.rawValue)" // журнал
    }

    /// Сведения для отчёта: без имени, серийного номера и списка игр.
    static func system(_ engine: EngineStore) -> String {
        let free = try? URL.applicationSupportDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        return [summary, "отчёт: \(Date().formatted(.iso8601))", "свободно на диске: \(free.map { $0.shortSizeText } ?? "?")", "движок: \(engine.phase.logText)", // журнал
                "DirectX 12: \(engine.directX12.logText)", "Steam: \(engine.connection)", "игр в движке: \(engine.installs.count)", "Rosetta: \(EngineInstaller.hasRosetta)"].joined(separator: "\n") + "\n" // журнал
    }

    /// Собирает отчёт и спрашивает, куда сохранить. Отправляет его сам человек, если захочет. `false`: файла нет, человек передумал.
    @discardableResult
    static func saveReport(_ engine: EngineStore, problem: String? = nil) async -> Bool {
        let system = system(engine), crash = lastCrash
        do {
            let archive = try await Task.detached(priority: .userInitiated) { try Journal.shared.makeReport(system: system, crash: crash, problem: problem) }.value
            defer { try? FileManager.default.removeItem(at: archive.deletingLastPathComponent()) }
            let panel = NSSavePanel()
            panel.nameFieldStringValue = archive.lastPathComponent
            panel.message = tr("Внутри журнал Basalt, сообщения Steam и сведения о Mac. Имени, почты и паролей там нет.")
            guard await panel.begin() == .OK, let target = panel.url else { return false }
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.copyItem(at: archive, to: target)
            NSWorkspace.shared.activateFileViewerSelecting([target])
            return true
        } catch {
            Journal.shared.fail("отчёт", "не собрался", error)
            Problems.shared.show(tr("Отчёт не сохранился"), tr("Попробуй ещё раз или выбери другую папку."))
            return false
        }
    }
}

extension EngineStore.Phase {
    /// Для журнала: без процентов, иначе загрузка заполнила бы его целиком.
    var logText: String {
        switch self {
        case .missing: "не установлен" // журнал
        case .installing(let step, _): "установка, \(step.rawValue)" // журнал
        case .paused(let part): "загрузка на паузе, \(Int(part.part * 100))%" // журнал
        case .ready: "готов" // журнал
        case .failed(let text): "ошибка, \(text)" // журнал
        }
    }
}

extension EngineStore.DirectX12State {
    var logText: String {
        switch self {
        case .missing: "нет" // журнал
        case .found: "открыт образ" // журнал
        case .connecting: "установка" // журнал
        case .ready(let version): "готов, \(version)" // журнал
        case .failed(let text): "ошибка, \(text)" // журнал
        }
    }
}
