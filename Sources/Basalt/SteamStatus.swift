import SwiftUI

extension EngineStore.Connection {
    /// Зелёный: можно играть. Жёлтый: подожди. Красный: нужно войти.
    var color: Color {
        switch self {
        case .library, .signedIn, .saved: Color(red: 0.30, green: 0.85, blue: 0.42)
        case .connecting, .leaving: Color(red: 1, green: 0.78, blue: 0.25)
        case .signedOut, .offline: Color(red: 0.96, green: 0.30, blue: 0.28)
        }
    }

    var title: String {
        switch self {
        case .library, .signedIn: tr("Steam подключён")
        case .saved: tr("Steam готов")
        case .connecting: tr("Подключаюсь")
        case .leaving: tr("Выхожу из Steam")
        case .signedOut: tr("Нужно войти в Steam")
        case .offline: tr("Нет связи со Steam")
        }
    }

    var detail: String {
        switch self {
        case .library: tr("Библиотека видна. Вход для игр Windows понадобится после установки движка.")
        case .signedIn: tr("Всё в порядке, можно играть.")
        case .saved: tr("Вход сохранён. Steam сейчас закрыт и откроется сам вместе с игрой.")
        case .connecting: tr("Обычно это занимает до минуты.")
        case .leaving: tr("Закрываю Steam и стираю сохранённый вход.")
        case .signedOut: tr("Без входа игры Windows не запустятся. Пароль вводишь в окне Steam, Basalt его не видит.")
        case .offline: tr("Проверь интернет. Если он работает, открой Steam и посмотри, что он пишет.")
        }
    }
}

struct StatusDot: View {
    let connection: EngineStore.Connection
    var size: CGFloat = 8

    var body: some View {
        Circle().fill(connection.color).frame(width: size, height: size)
            .shadow(color: connection.color.opacity(0.7), radius: 4)
            .animation(.easeInOut(duration: 0.3), value: connection)
            .accessibilityHidden(true)
    }
}

/// Аккаунт внизу меню. Нажатие открывает вход и выход в настройках.
struct AccountRow: View {
    let isCompact: Bool
    @Environment(LibraryStore.self) private var store
    @Environment(EngineStore.self) private var engine
    @Environment(Navigator.self) private var navigator
    @State private var isHovered = false

    var body: some View {
        if let account = store.account {
            let connection = engine.connection
            Button {
                navigator.show(.settings)
                navigator.settingsTab = .account
            } label: {
                HStack(spacing: 10) {
                    Avatar(url: account.avatar, size: 32)
                        .overlay(alignment: .bottomTrailing) {
                            if isCompact { StatusDot(connection: connection, size: 10).background { Circle().fill(.black).padding(-2) } }
                        }
                    if !isCompact {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(account.displayName).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                            HStack(spacing: 6) {
                                Text(connection.title).font(.system(size: 11)).foregroundStyle(.white.opacity(0.62)).lineLimit(1)
                                Spacer(minLength: 0)
                                StatusDot(connection: connection)
                            }
                        }
                    }
                }
                .padding(10)
                .background(.white.opacity(isHovered ? 0.07 : 0), in: .rect(cornerRadius: 10))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .onHover { isHovered = $0 }
            .help(connection.title)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(account.displayName), \(connection.title)")
            .accessibilityAddTraits(.isButton)
        }
    }
}

/// Вопрос перед выходом: после него понадобится пароль.
struct SignOutDialog: View {
    @Environment(EngineStore.self) private var engine
    @Environment(Navigator.self) private var navigator

    var body: some View {
        Dialog(close: { navigator.isSigningOut = false }) {
            Text(tr("Выйти из Steam?")).font(.system(size: 20, weight: .bold))
            Text(tr("Steam закроется, загрузки остановятся. Чтобы снова играть, нужно будет ввести пароль. Скачанные игры останутся на месте."))
                .font(.system(size: 14)).foregroundStyle(.white.opacity(0.75)).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                Spacer()
                Button(tr("Отмена")) { navigator.isSigningOut = false }.buttonStyle(QuietButton()).keyboardShortcut(.cancelAction)
                Button(tr("Выйти")) {
                    engine.signOut()
                    navigator.isSigningOut = false
                }
                .buttonStyle(DangerButton())
            }
            .padding(.top, 8)
        }
    }
}
