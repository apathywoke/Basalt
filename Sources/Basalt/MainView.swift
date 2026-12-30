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

    /// Место, где человек уже был. Для игры помним и карточку, из которой её открыли.
    private struct Stop: Equatable {
        let screen: Screen, game: Game?, origin: CGRect?
        static func == (a: Stop, b: Stop) -> Bool { a.screen == b.screen && a.game == b.game }
    }

    private var past: [Stop] = []
    private var future: [Stop] = []
    /// Свайп, который сейчас ведут пальцами.
    private(set) var swipe: (direction: Swipe.Direction, part: Double)?

    var canGoBack: Bool { !past.isEmpty || game != nil }
    var canGoForward: Bool { !future.isEmpty }

    private var here: Stop { Stop(screen: screen, game: game, origin: origin) }

    private func leave(for next: Stop) {
        guard next != here else { return }
        past.append(here)
        if past.count > 50 { past.removeFirst() }
        future = []
    }

    private func arrive(_ stop: Stop, closingDialogs: Bool = true) {
        pending?.cancel()
        // Страница возвращается в карточку, только если под ней тот же экран.
        if game == nil || stop.game != nil || stop.screen != screen { origin = stop.game != nil && stop.screen == screen ? stop.origin : nil }
        if let game = stop.game { highlighted = game }
        if closingDialogs { (removing, options, license, isSigningOut) = (nil, nil, nil, false) }
        (screen, game) = (stop.screen, stop.game)
    }

    func show(_ screen: Screen) {
        let next = Stop(screen: screen, game: nil, origin: nil)
        leave(for: next)
        // Меню слева: страница игры не прыгает в карточку чужого экрана.
        origin = nil
        arrive(next)
    }

    /// Первый экран после запуска или выхода: возвращаться с него некуда.
    func restart(at screen: Screen) {
        show(screen)
        (past, future) = ([], [])
    }

    func open(_ game: Game, from place: CGRect? = nil) {
        let next = Stop(screen: screen, game: game, origin: place)
        leave(for: next)
        arrive(next, closingDialogs: false)
        origin = place
    }

    func goBack() {
        // На страницу игры могли попасть и без истории.
        guard let stop = past.popLast() ?? (game == nil ? nil : Stop(screen: screen, game: nil, origin: nil)) else { return }
        future.append(here)
        arrive(stop)
    }

    func goForward() {
        guard let stop = future.popLast() else { return }
        past.append(here)
        arrive(stop)
    }

    /// Пальцы ведут страницу.
    func pull(_ direction: Swipe.Direction, _ part: Double) { swipe = (direction, part) }

    /// Пальцы убрали. `nil`: передумали.
    func release(_ direction: Swipe.Direction?) {
        withAnimation(.smooth(duration: Grow.duration)) {
            swipe = nil
            switch direction {
            case .back: goBack()
            case .forward: goForward()
            case nil: break
            }
        }
    }

    /// Насколько страница игры уже сжалась к своей карточке вслед за пальцами.
    var shrink: Double { game != nil && swipe?.direction == .back ? (swipe?.part ?? 0) * 0.35 : 0 }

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
            .overlay { SwipeArrow() }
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
