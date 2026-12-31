import AppKit
import Observation
import SteamLibrary
import UserNotifications
import WindowsEngine

/// Уведомление macOS «игра скачалась». Только об играх, которые ставят впервые: об обновлениях молчим.
@MainActor @Observable
final class Notices: NSObject {
    static let shared = Notices()

    @ObservationIgnored var isOn = true
    /// В настройках Mac уведомления Basalt запрещены.
    private(set) var isDenied = false
    @ObservationIgnored var name: (Int) -> String? = { _ in nil }
    @ObservationIgnored var open: (Int) -> Void = { _ in }
    /// Подменяются в проверках.
    @ObservationIgnored var send: ((Int) -> Void)?
    @ObservationIgnored var defaults: UserDefaults? = UserDefaults.standard

    /// Чего ждём и когда об этом попросили. Помним и после перезапуска.
    private var expected: [Int: Date] = [:] { didSet { if expected != oldValue { save() } } }
    private static let key = "expectedGames"
    /// Попросили, но загрузка так и не началась: человек передумал в окне Steam.
    private static let patience: TimeInterval = 600

    /// Пока чего-то ждём, за загрузкой следим и тогда, когда Basalt не на виду.
    var isWaiting: Bool { !expected.isEmpty }

    func start() {
        let saved = defaults?.dictionary(forKey: Self.key) as? [String: Date] ?? [:]
        expected = Dictionary(uniqueKeysWithValues: saved.compactMap { key, date in Int(key).map { ($0, date) } })
        center?.delegate = self
        Task { await look() }
    }

    private func save() { defaults?.set(Dictionary(uniqueKeysWithValues: expected.map { ("\($0)", $1) }), forKey: Self.key) }

    /// Игру только что попросили установить.
    func expect(_ id: Int, now: Date = Date()) { expected[id] = now }

    /// Сравнивает, что стояло раньше и что стоит теперь. `old` пустой и при самом первом взгляде, поэтому без просьбы ничего не сообщаем.
    func follow(_ old: [Int: InstallState], _ new: [Int: InstallState], now: Date = Date()) {
        for (id, since) in expected {
            switch new[id] {
            case .installed:
                expected[id] = nil
                announce(id)
            case .downloading:
                if case .downloading = old[id] {} else { ask() }
                // Качается: терпение считаем заново, большая игра идёт и час.
                if now.timeIntervalSince(since) > 60 { expected[id] = now }
            // Игры для Mac и Windows проверяются по отдельности, поэтому пропажу в одном списке концом не считаем.
            case nil: if now.timeIntervalSince(since) > Self.patience { expected[id] = nil }
            }
        }
    }

    // MARK: macOS

    /// Вне настоящей программы, например в проверках, macOS уведомлений не даёт.
    @ObservationIgnored private lazy var center: UNUserNotificationCenter? = Bundle.main.bundleURL.pathExtension == "app" ? .current() : nil

    /// Разрешение просим, когда оно впервые нужно, а не при запуске.
    private func ask() {
        guard isOn, let center else { return }
        Task {
            do { _ = try await center.requestAuthorization(options: [.alert, .sound]) } catch { Journal.shared.warn("уведомления", Journal.describe(error)) }
            await look()
        }
    }

    func look() async {
        guard let center else { return }
        let status = await center.notificationSettings().authorizationStatus
        if isDenied != (status == .denied) { isDenied = status == .denied }
    }

    private func announce(_ id: Int) {
        guard isOn else { return }
        if let send { return send(id) }
        guard let center, let name = name(id) else { return }
        let content = UNMutableNotificationContent()
        (content.title, content.body, content.sound) = (name, tr("Игра скачалась, можно играть"), .default)
        content.userInfo = ["game": id]
        Task {
            do { try await center.add(UNNotificationRequest(identifier: "game-\(id)", content: content, trigger: nil)) } catch { Journal.shared.warn("уведомления", Journal.describe(error)) }
        }
    }

    static func showSettings() {
        let id = Bundle.main.bundleIdentifier ?? ""
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)") { NSWorkspace.shared.open(url) }
    }
}

extension Notices: UNUserNotificationCenterDelegate {
    /// Basalt на виду, но человек может быть на другой его странице.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .sound] }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let id = response.notification.request.content.userInfo["game"] as? Int else { return }
        await MainActor.run {
            NSApp.activate()
            open(id)
        }
    }
}
