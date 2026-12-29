import Observation
import SteamLibrary
import SwiftUI

enum Screen: Hashable {
    case home
    case library(LibraryFilter)
    case settings
}

@MainActor @Observable
final class Navigator {
    private(set) var screen: Screen = .home
    private(set) var game: Game?
    var settingsTab: SettingsTab = .look
    /// Игра, которую просят удалить: поверх окна открыт вопрос.
    var removing: Game?
    /// Открыт вопрос о выходе из Steam.
    var isSigningOut = false
    /// Скачанный у Apple образ: открыта лицензия, после неё начнётся установка.
    var license: URL?
    var hasDialog: Bool { options != nil || removing != nil || isSigningOut || license != nil }
    /// Игра, для которой открыты настройки.
    var options: Game?
    /// Карточка, из которой открыли страницу, и сама область страницы. Обе в координатах окна.
    @ObservationIgnored private var origin: CGRect?
    @ObservationIgnored let page = Place()
    private(set) var highlighted: Game?
    private var pending: Task<Void, Never>?

    func show(_ screen: Screen) {
        origin = nil
        (game, removing, options, license, isSigningOut) = (nil, nil, nil, nil, false)
        self.screen = screen
    }

    func open(_ game: Game, from place: CGRect? = nil) {
        pending?.cancel()
        origin = place
        highlighted = game
        self.game = game
    }

    func close() { game = nil }

    /// Куда должна вернуться страница. Карточку, уехавшую за край, не ищем.
    var localOrigin: CGRect? {
        guard let origin, origin.width > 0, page.frame.intersects(origin) else { return nil }
        return origin.offsetBy(dx: -page.frame.minX, dy: -page.frame.minY)
    }

    /// Фон меняется с задержкой, чтобы не мигать, пока курсор проезжает по карточкам.
    func highlight(_ game: Game) {
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .milliseconds(180))
            if !Task.isCancelled { highlighted = game }
        }
    }
}

struct MainView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(EngineStore.self) private var engine
    @Environment(Preferences.self) private var preferences
    @Environment(Navigator.self) private var navigator

    var body: some View {
        HStack(spacing: 0) {
            Sidebar()
            ZStack {
                Group {
                    switch navigator.screen {
                    case .home: HomeView()
                    case .library(let filter): LibraryView(filter: filter).id(filter)
                    case .settings: SettingsView()
                    }
                }
                // Экран под страницей игры сохраняет прокрутку, но не реагирует на мышь.
                .allowsHitTesting(navigator.game == nil)
                .accessibilityHidden(navigator.game != nil)
                if let game = navigator.game {
                    GameView(game: game).tinted(by: game).id(game.id).transition(Grow(navigator: navigator, cover: game.cover))
                        // Иначе при закрытии страница ныряет под карточки.
                        .zIndex(1)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { navigator.page.frame = $0 }
        }
        .animation(.smooth(duration: Grow.duration), value: navigator.game)
        .background {
            Backdrop(game: navigator.highlighted ?? store.banner(preferences.values) ?? store.featured)
        }
        .overlay(alignment: .bottomTrailing) {
            if let summary = engine.history.latest, let game = store.games.first(where: { $0.id == summary.game }) {
                SummaryCard(game: game, record: summary.record).tinted(by: game).id(summary.record.ended)
                    .padding(24).transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.smooth(duration: 0.4), value: engine.history.latest)
        .overlay {
            ZStack {
                if let game = navigator.options { GameOptions(game: game).tinted(by: game).transition(.opacity) }
                if let game = navigator.removing { RemovalDialog(game: game).transition(.opacity) }
                if navigator.isSigningOut { SignOutDialog().transition(.opacity) }
                if let file = navigator.license { LicenseDialog(file: file).transition(.opacity) }
            }
            // Окно, закрытое посреди появления, может остаться невидимым и ловить нажатия.
            .allowsHitTesting(navigator.hasDialog)
        }
        .animation(.easeOut(duration: 0.18), value: navigator.removing)
        .animation(.easeOut(duration: 0.18), value: navigator.options)
        .animation(.easeOut(duration: 0.18), value: navigator.isSigningOut)
        .animation(.easeOut(duration: 0.18), value: navigator.license)
        .overlay {
            ZStack { if let launch = engine.launch { LaunchView(launch: launch).tinted(by: launch.game).id(launch.game.id).transition(.opacity) } }
                .allowsHitTesting(engine.launch != nil)
        }
        .animation(.easeInOut(duration: 0.35), value: engine.launch)
        .ignoresSafeArea(edges: .top)
    }
}

/// Вопрос перед удалением. Окончательно спрашивает и удаляет сам Steam.
struct RemovalDialog: View {
    let game: Game
    @Environment(LibraryStore.self) private var store
    @Environment(EngineStore.self) private var engine
    @Environment(Navigator.self) private var navigator

    var body: some View {
        Dialog(close: { navigator.removing = nil }) {
            Text(tr("Удалить «\(game.name)»?")).font(.system(size: 20, weight: .bold)).fixedSize(horizontal: false, vertical: true)
            Text(message).font(.system(size: 14)).foregroundStyle(.white.opacity(0.75)).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                Spacer()
                Button(tr("Отмена")) { navigator.removing = nil }.buttonStyle(QuietButton()).keyboardShortcut(.cancelAction)
                Button(tr("Удалить")) {
                    store.uninstall(game, engine)
                    navigator.removing = nil
                }
                .buttonStyle(DangerButton())
            }
            .padding(.top, 8)
        }
    }

    private var message: String {
        let space = store.copy(of: game, engine)?.size.map { tr("Освободится \($0.shortSizeText).") + " " } ?? ""
        return space + tr("Дальше откроется Steam и попросит подтвердить удаление. Игра останется в библиотеке, её можно будет скачать снова.")
    }
}

struct Sidebar: View {
    @Environment(LibraryStore.self) private var store
    @Environment(Preferences.self) private var preferences
    @Environment(Navigator.self) private var navigator

    @Environment(EngineStore.self) private var engine

    private var isCompact: Bool { preferences.isSidebarCompact }

    var body: some View {
        let installed = store.installed(engine)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 34, height: 34)
                if !isCompact { Text("Basalt").font(.system(size: 20, weight: .bold)) }
            }
            .padding(.leading, 6)
            .padding(.bottom, 20)

            SidebarRow(screen: .home, title: tr("Главная"), symbol: "house")
            ForEach(LibraryFilter.allCases.filter { !preferences.hiddenFilters.contains($0) }, id: \.self) { filter in
                SidebarRow(screen: .library(filter), title: filter.title, symbol: filter.symbol,
                           count: preferences.showsCounts ? store.count(filter, settings: preferences.values, installed: installed) : nil)
            }
            Spacer()
            SidebarRow(screen: .settings, title: tr("Настройки"), symbol: "gearshape")
            AccountRow(isCompact: isCompact)
        }
        .padding(.horizontal, 14)
        .padding(.top, 54)
        .padding(.bottom, 14)
        .frame(width: isCompact ? 76 : 240)
        .frame(maxHeight: .infinity)
        .background { Color.black.opacity(0.38).gesture(WindowDragGesture()) }
        .overlay(alignment: .trailing) { Rectangle().fill(.white.opacity(0.07)).frame(width: 1) }
    }
}

struct SidebarRow: View {
    let screen: Screen
    let title: String
    let symbol: String
    var count: Int?
    @Environment(Preferences.self) private var preferences
    @Environment(Navigator.self) private var navigator
    @State private var isHovered = false

    var body: some View {
        let isSelected = navigator.screen == screen
        Button { navigator.show(screen) } label: {
            HStack(spacing: 11) {
                Image(systemName: symbol)
                    .symbolVariant(isSelected ? .fill : .none)
                    .foregroundStyle(isSelected ? preferences.accentColor : .white.opacity(0.75))
                    .frame(width: 20)
                if !preferences.isSidebarCompact {
                    Text(title).font(.system(size: 14, weight: isSelected ? .semibold : .regular)).lineLimit(1).fixedSize()
                    Spacer(minLength: 4)
                }
                if let count, !preferences.isSidebarCompact {
                    Text(count.formatted(.number.locale(Translator.shared.locale))).font(.system(size: 12)).monospacedDigit().foregroundStyle(.white.opacity(0.55))
                }
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 38, maxHeight: 38)
            .background(.white.opacity(isSelected ? 0.13 : isHovered ? 0.07 : 0), in: .rect(cornerRadius: 10))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(preferences.isSidebarCompact ? title : "")
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
