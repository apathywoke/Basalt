import AppKit
import Observation
import Sparkle
import WindowsEngine

/// Новая версия Basalt: что в ней и сколько качать.
struct Release: Equatable {
    let version: String
    let notes: [String]
    let size: Int64

    /// В списке версий новости лежат на всех языках сразу: «[ru]», а под ним строки. Берём свой, а если его нет, английский.
    static func notes(in text: String, language: String) -> [String] {
        var sections: [String: [String]] = [:], current = "en"
        for line in text.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) }) where !line.isEmpty {
            if line.count == 4, line.hasPrefix("["), line.hasSuffix("]") { current = String(line.dropFirst().dropLast()) } else {
                sections[current, default: []].append(line.hasPrefix("- ") ? String(line.dropFirst(2)) : line)
            }
        }
        return sections[language] ?? sections["en"] ?? []
    }
}

/// Обновления Basalt. Скачивает, проверяет подпись и заменяет программу Sparkle, а здесь решаем, когда и что показать.
/// Список версий и сами версии лежат на GitHub. О человеке туда ничего не уходит.
@MainActor @Observable
final class Updates: NSObject {
    enum State: Equatable {
        case idle, needsMoving, checking, upToDate, found(Release), downloading(DownloadProgress), unpacking, ready, installing, failed(String)
    }

    static let shared = Updates()

    private(set) var state = State.idle
    /// Плашку убрали, но проверка или загрузка ещё идёт.
    var isHidden = false

    /// Идёт игра или установка: сейчас не до обновлений.
    @ObservationIgnored var isBusy: () -> Bool = { false }

    @ObservationIgnored private var updater: SPUUpdater?
    /// Проверку попросил человек, поэтому отвечаем и на «ничего нового», и на ошибку.
    @ObservationIgnored private var isAsked = false
    /// Человек нажал «Обновить»: если не выйдет, скажем об этом прямо.
    @ObservationIgnored private var isInstalling = false
    @ObservationIgnored private var choose: ((SPUUserUpdateChoice) -> Void)?
    @ObservationIgnored private var stop: (() -> Void)?
    @ObservationIgnored private var received: Int64 = 0
    @ObservationIgnored private var expected: Int64 = 0
    @ObservationIgnored private var meter = SpeedMeter()

    nonisolated static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?" }

    /// Сборка без ключа подписи обновляться не умеет: например, та, что собрал не автор.
    var isAvailable: Bool { updater != nil }

    /// Скачанную программу macOS до переноса в «Программы» запускает из временной папки. Заменить её там нельзя.
    nonisolated static func isTemporary(_ path: String) -> Bool { path.contains("/AppTranslocation/") || path.hasPrefix("/Volumes/") }
    var needsMoving: Bool { Self.isTemporary(Bundle.main.bundlePath) }

    func start(checks: Bool) {
        let info = Bundle.main.infoDictionary
        guard updater == nil, info?["SUPublicEDKey"] != nil, info?["SUFeedURL"] != nil else { return }
        let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: self)
        do {
            updater.sendsSystemProfile = false
            updater.automaticallyChecksForUpdates = checks
            updater.automaticallyDownloadsUpdates = false
            try updater.start()
            self.updater = updater
            // Из временной папки Sparkle даже не проверяет, есть ли новая версия. Говорим об этом один раз, дальше только
            // в настройках.
            if needsMoving {
                Journal.shared.warn("обновление", "программа запущена не из «Программ», обновляться не сможет")
                if checks, !UserDefaults.standard.bool(forKey: Self.toldKey) {
                    UserDefaults.standard.set(true, forKey: Self.toldKey)
                    (state, isHidden) = (.needsMoving, false)
                }
            }
            #if DEBUG
            // Проба обновлений (scripts/check-updates.sh): нажимать кнопки некому.
            if ProcessInfo.processInfo.environment["BASALT_UPDATE_TEST"] != nil { check() }
            #endif
        } catch { Journal.shared.fail("обновление", "не работает", error) }
    }

    private static let toldKey = "toldToMove"

    func setChecks(_ isOn: Bool) { updater?.automaticallyChecksForUpdates = isOn }

    func check() {
        if needsMoving { return (state, isHidden) = (.needsMoving, false) }
        guard let updater, updater.canCheckForUpdates else { return }
        (isAsked, isHidden) = (true, false)
        updater.checkForUpdates()
    }

    // MARK: Решения человека

    func install() {
        (isAsked, isInstalling) = (true, true)
        answer(.install)
    }

    func later() {
        answer(.dismiss)
        state = .idle
    }

    func cancelDownload() {
        stop?()
        (stop, isInstalling) = (nil, false)
        state = .idle
    }

    func close() { state = .idle }

    private func answer(_ choice: SPUUserUpdateChoice) {
        let reply = choose
        choose = nil
        reply?(choice)
    }

    #if DEBUG
    func preview(_ state: State) { (self.state, isHidden) = (state, false) }
    #endif
}

// MARK: Ответы Sparkle

extension Updates: SPUUserDriver {
    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        // О проверках спрашивает не Sparkle, а настройки Basalt.
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: updater?.automaticallyChecksForUpdates ?? true, sendSystemProfile: false))
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) { state = .checking }

    func showUpdateFound(with item: SUAppcastItem, state found: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        Journal.shared.note("обновление", "есть версия \(item.displayVersionString)")
        choose = reply
        isHidden = false
        state = .found(Release(version: item.displayVersionString, notes: Release.notes(in: item.itemDescription ?? "", language: Translator.shared.language.code ?? "en"),
                               size: Int64(item.contentLength)))
        #if DEBUG
        if ProcessInfo.processInfo.environment["BASALT_UPDATE_TEST"] != nil { install() }
        #endif
    }

    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) {}

    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
        Journal.shared.note("обновление", "новой версии нет")
        state = isAsked ? .upToDate : .idle
        isAsked = false
        acknowledgement()
    }

    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
        Journal.shared.fail("обновление", "не получилось", error)
        // Нет сети при обычной проверке раз в день: беспокоить незачем, завтра проверим снова.
        state = isAsked ? .failed(Self.explain(error)) : .idle
        if isInstalling { Problems.shared.show(tr("Обновление не установилось"), Self.explain(error)) }
        (isAsked, isInstalling, choose, stop) = (false, false, nil, nil)
        acknowledgement()
    }

    /// Называем настоящую причину. Про интернет говорим, только если дело в нём.
    nonisolated static func explain(_ error: Error) -> String {
        var chain: [NSError] = [], next: NSError? = error as NSError
        while let one = next, chain.count < 5 {
            chain.append(one)
            next = one.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        func has(_ codes: SUError...) -> Bool { chain.contains { one in one.domain == SUSparkleErrorDomain && codes.contains { Int($0.rawValue) == one.code } } }
        if has(.runningTranslocated, .runningFromDiskImageError) { return tr("Перенеси Basalt в папку «Программы» и открой оттуда: здесь macOS не даст его заменить.") }
        if has(.signatureError, .validationError) { return tr("Файл обновления не прошёл проверку подписи, поэтому Basalt его не поставил. Попробуй позже.") }
        if chain.contains(where: { $0.domain == NSURLErrorDomain }) || has(.downloadError, .appcastError) {
            return tr("Проверь интернет и попробуй ещё раз. Basalt продолжает работать как раньше.")
        }
        return tr("Обновиться не вышло. Попробуй позже или скачай новую версию со страницы на GitHub.")
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        stop = cancellation
        (received, expected, meter) = (0, 0, SpeedMeter())
        state = .downloading(DownloadProgress(received: 0, total: 0))
    }

    func showDownloadDidReceiveExpectedContentLength(_ length: UInt64) { expected = Int64(length) }

    func showDownloadDidReceiveData(ofLength length: UInt64) {
        received += Int64(length)
        let speed = meter.add(received, at: ProcessInfo.processInfo.systemUptime)
        state = .downloading(DownloadProgress(received: received, total: max(expected, received), speed: speed))
    }

    func showDownloadDidStartExtractingUpdate() {
        stop = nil
        state = .unpacking
    }

    func showExtractionReceivedProgress(_ progress: Double) {}

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        choose = reply
        // Пока шла загрузка, могли начать игру. Тогда ждём человека.
        if isBusy() { state = .ready } else {
            state = .installing
            answer(.install)
        }
    }

    func showInstallingUpdate(withApplicationTerminated isClosed: Bool, retryTerminatingApplication: @escaping () -> Void) {
        Journal.shared.note("обновление", "ставлю")
        state = .installing
    }

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) { acknowledgement() }

    func showUpdateInFocus() { isHidden = false }

    func dismissUpdateInstallation() {
        (choose, stop) = (nil, nil)
        switch state {
        case .upToDate, .failed: break
        default: state = .idle
        }
    }
}

extension Updates: SPUUpdaterDelegate {
    func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        if isBusy() { throw CocoaError(.userCancelled) }
    }
}
