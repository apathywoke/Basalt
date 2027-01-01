import Observation
import SteamLibrary
import SwiftUI

enum Screen: Hashable {
    case home
    case library(LibraryFilter)
    case folder(UUID)
    case stores
    case settings
}

@MainActor @Observable
final class Navigator {
    private(set) var screen: Screen = .home
    private(set) var game: Game?
    var settingsTab: SettingsTab = .general
    /// Игра, которую просят удалить: поверх окна открыт вопрос.
    var removing: Game?
    /// Открыт вопрос о выходе из Steam.
    var isSigningOut = false
    /// Открыт вопрос об удалении Steam.
    var isRemovingStore = false
    /// Открыт список записей диагностики.
    var isShowingDiagnostics = false
    /// Скачанный у Apple образ: открыта лицензия, после неё начнётся установка.
    var license: URL?
    var hasDialog: Bool { isShowingDiagnostics || isRemovingStore || report != nil || ending != nil || folder != nil || isSearching || options != nil || removing != nil || isSigningOut || license != nil }
    /// Игра, для которой открыты настройки.
    var options: Game?
    /// Отчёт о проблеме с игрой.
    var report: ReportDraft?
    /// Игра, которую просят завершить.
    var ending: Game?
    /// Папка, которую создают или меняют.
    var folder: FolderDraft?
    /// Открыт быстрый поиск.
    var isSearching = false
    /// Магазин подключают прямо сейчас: после установки сразу откроется вход, а в конце покажем итог.
    var isSettingUp = false
    /// Игра, которую только что скрыли: пока видна плашка, это можно отменить.
    var hidden: Game?
    /// У каждой плашки свой отсчёт, даже если снова скрыли ту же игру.
    private(set) var hiddenCount = 0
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
    /// Переход, который идёт прямо сейчас: его ведут пальцы или доводит анимация.
    private(set) var slide: Slide?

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
        if closingDialogs { (removing, options, license, folder, isSigningOut, isSearching, isRemovingStore, report, ending) = (nil, nil, nil, nil, false, false, false, nil, nil) }
        (screen, game) = (stop.screen, stop.game)
    }

    func show(_ screen: Screen) {
        settle()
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

    func hide(_ game: Game, _ preferences: Preferences) {
        preferences.hiddenGames.insert(game.id)
        hidden = game
        hiddenCount += 1
        AccessibilityNotification.Announcement(tr("Игра скрыта")).post()
    }

    /// Папку удалили: возвращаться на её страницу некуда.
    func forget(_ gone: Screen) {
        settle()
        past.removeAll { $0.screen == gone }
        future.removeAll { $0.screen == gone }
        if screen == gone { (origin, game, screen) = (nil, nil, .library(.all)) }
    }

    func open(_ game: Game, from place: CGRect? = nil) {
        settle()
        let next = Stop(screen: screen, game: game, origin: place)
        leave(for: next)
        arrive(next, closingDialogs: false)
        origin = place
    }

    func goBack() {
        settle()
        // На страницу игры могли попасть и без истории.
        guard let stop = past.popLast() ?? (game == nil ? nil : Stop(screen: screen, game: nil, origin: nil)) else { return }
        future.append(here)
        arrive(stop)
    }

    func goForward() {
        settle()
        guard let stop = future.popLast() else { return }
        past.append(here)
        arrive(stop)
    }

    // MARK: Сдвиг страниц

    struct Slide: Equatable {
        let direction: Swipe.Direction
        /// 0: страница на месте, 1: сменилась соседней.
        var part: Double
        let id = UUID()
    }

    /// Лист, который можно сдвинуть: экран или страница игры поверх него.
    enum Leaf: Hashable { case screen(Screen), game(Int) }

    enum Role: Equatable {
        case still, hidden
        /// Лист сверху уезжает или приезжает, а тот, что под ним, чуть отстаёт и темнеет.
        case above(Double), below(Double)
    }

    private func leaf(_ stop: Stop) -> Leaf { stop.game.map { .game($0.id) } ?? .screen(stop.screen) }

    private func target(_ direction: Swipe.Direction) -> Stop? {
        direction == .forward ? future.last : past.last ?? (game == nil ? nil : Stop(screen: screen, game: nil, origin: nil))
    }

    func role(of own: Leaf) -> Role {
        guard let slide, let next = target(slide.direction) else { return own == leaf(here) || own == .screen(screen) ? .still : .hidden }
        // Назад: уезжает нынешняя, открывая прошлую. Вперёд: следующая наезжает на нынешнюю.
        let isBack = slide.direction == .back, away = isBack ? slide.part : 1 - slide.part
        if own == (isBack ? leaf(here) : leaf(next)) { return .above(away) }
        if own == (isBack ? leaf(next) : leaf(here)) { return .below(away) }
        return .hidden
    }

    /// Соседние экраны держим живыми: они готовы показаться из-под страницы и помнят, где остановилась прокрутка.
    /// Экраны, на которые можно попасть одним свайпом: им картинки нужны сразу, остальным только место прокрутки.
    func isNear(_ own: Screen) -> Bool { own == screen || own == target(.back)?.screen || own == target(.forward)?.screen }

    var liveScreens: [Screen] {
        var result = [screen]
        for stop in Array(past.suffix(3).reversed()) + Array(future.suffix(2).reversed()) where !result.contains(stop.screen) { result.append(stop.screen) }
        return result
    }

    /// Страница игры, а во время перехода ещё и та, что откроется следом.
    var liveGames: [Game] {
        var result = [game].compactMap(\.self)
        if let slide, let next = target(slide.direction)?.game, !result.contains(next) { result.append(next) }
        return result
    }

    private func quietly(_ change: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, change)
    }

    /// Пальцы ведут страницу.
    func pull(_ direction: Swipe.Direction, _ part: Double) {
        if slide?.direction == direction { slide?.part = part } else {
            quietly {
                settle()
                if target(direction) != nil { slide = Slide(direction: direction, part: part) }
            }
        }
    }

    /// Пальцы убрали: доводим до конца или, если `false`, возвращаем на место.
    func release(_ isDone: Bool) {
        guard let slide else { return }
        let id = slide.id
        withAnimation(.smooth(duration: 0.32)) { self.slide?.part = isDone ? 1 : 0 } completion: { self.end(id, isDone) }
        // Если окно спрятано, macOS может не сообщить о конце анимации.
        Task {
            try? await Task.sleep(for: .milliseconds(700))
            end(id, isDone)
        }
    }

    private func end(_ id: UUID, _ isDone: Bool) {
        guard slide?.id == id else { return }
        quietly { isDone ? settle() : (slide = nil) }
    }

    /// Начали новое, не дождавшись конца прошлого: сразу встаём туда, куда ехали.
    private func settle() {
        guard let slide else { return }
        let isDone = slide.part >= 1
        self.slide = nil
        if isDone { slide.direction == .back ? goBack() : goForward() }
    }

    /// Тот же переход без пальцев: клавиши и кнопки мыши.
    func turn(_ direction: Swipe.Direction) {
        quietly { settle() }
        guard target(direction) != nil else { return }
        pull(direction, 0)
        release(true)
    }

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
                ForEach(navigator.liveScreens, id: \.self) { screen in
                    let role = navigator.role(of: .screen(screen))
                    Group {
                        switch screen {
                        case .home: HomeView()
                        case .library(let filter): LibraryView(filter: filter)
                        case .folder(let id): LibraryView(filter: .all, folderID: id)
                        case .stores: StoresView()
                        case .settings: SettingsView()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(alignment: .topLeading) { if case .above = role { PageBackdrop() } }
                    .modifier(PageMotion(role: role, width: navigator.page.frame.width))
                    .transformEnvironment(\.holdsArt) { $0 = $0 && navigator.isNear(screen) }
                    // Экран под страницей игры сохраняет прокрутку, но не реагирует на мышь.
                    .allowsHitTesting(role == .still && navigator.game == nil)
                    .accessibilityHidden(role != .still || navigator.game != nil)
                    .zIndex(role.level)
                }
                ForEach(navigator.liveGames) { game in
                    let role = navigator.role(of: .game(game.id))
                    GameView(game: game).tinted(by: game)
                        .modifier(PageMotion(role: role, width: navigator.page.frame.width))
                        .allowsHitTesting(role == .still)
                        .transition(Grow(navigator: navigator, cover: game.cover))
                        // Иначе при закрытии страница ныряет под карточки.
                        .zIndex(role.level + 1)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(PageClip(isOn: navigator.slide != nil))
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { navigator.page.frame = $0 }
        }
        .animation(.smooth(duration: Grow.duration), value: navigator.game)
        .animation(.easeOut(duration: 0.2), value: navigator.screen)
        .background {
            Backdrop(game: navigator.highlighted ?? store.banner(preferences.values, engine) ?? store.featured)
        }
        .overlay(alignment: .bottomTrailing) {
            // Про сбой скажет плашка, хвалить скорость тут не к месту.
            if let summary = engine.history.latest, engine.trouble?.game != summary.game, let game = store.games.first(where: { $0.id == summary.game }) {
                SummaryCard(game: game, record: summary.record, note: summary.note).tinted(by: game).id(summary.record.ended)
                    .padding(24).transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.smooth(duration: 0.4), value: engine.history.latest)
        .overlay(alignment: .bottom) {
            // Игру могли уже вернуть в настройках, тогда отменять нечего.
            if let game = navigator.hidden, preferences.hiddenGames.contains(game.id) {
                HiddenNote(game: game, number: navigator.hiddenCount).id(navigator.hiddenCount).padding(.bottom, 24).padding(.leading, preferences.isSidebarCompact ? 76 : 240)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.smooth(duration: 0.3), value: navigator.hidden)
        .animation(.smooth(duration: 0.3), value: preferences.hiddenGames)
        .overlay {
            ZStack {
                if let game = navigator.options { GameOptions(game: game).tinted(by: game).transition(.opacity) }
                if let game = navigator.removing { RemovalDialog(game: game).transition(.opacity) }
                if let game = navigator.ending { EndGameDialog(game: game).transition(.opacity) }
                if let draft = navigator.report { ReportDialog(draft: draft).tinted(by: draft.game).transition(.opacity) }
                if navigator.isSigningOut { SignOutDialog().transition(.opacity) }
                if navigator.isShowingDiagnostics { DiagnosticsDialog().transition(.opacity) }
                if navigator.isRemovingStore { RemoveStoreDialog().transition(.opacity) }
                if let file = navigator.license { LicenseDialog(file: file).transition(.opacity) }
                if let draft = navigator.folder { FolderEditor(draft: draft).id(draft.folder.id).transition(.opacity) }
                if navigator.isSearching { QuickSearch().transition(.opacity) }
            }
            // Окно, закрытое посреди появления, может остаться невидимым и ловить нажатия.
            .allowsHitTesting(navigator.hasDialog)
        }
        .animation(.easeOut(duration: 0.18), value: navigator.removing)
        .animation(.easeOut(duration: 0.18), value: navigator.isShowingDiagnostics)
        .animation(.easeOut(duration: 0.18), value: navigator.options)
        .animation(.easeOut(duration: 0.18), value: navigator.ending)
        .animation(.easeOut(duration: 0.18), value: navigator.report)
        .animation(.easeOut(duration: 0.18), value: navigator.isSigningOut)
        .animation(.easeOut(duration: 0.18), value: navigator.isRemovingStore)
        .animation(.easeOut(duration: 0.18), value: navigator.license)
        .animation(.easeOut(duration: 0.18), value: navigator.folder)
        .animation(.easeOut(duration: 0.12), value: navigator.isSearching)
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
        let installed = store.ready(engine)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 34, height: 34)
                if !isCompact { Text("Basalt").font(.system(size: 20, weight: .bold)) }
            }
            .padding(.leading, 6)
            .padding(.bottom, 20)

            // Папок может быть сколько угодно, а настройки и аккаунт должны остаться внизу.
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    SidebarRow(screen: .home, title: tr("Главная"), symbol: "house")
                    ForEach(LibraryFilter.allCases.filter { !preferences.hiddenFilters.contains($0) }, id: \.self) { filter in
                        SidebarRow(screen: .library(filter), title: filter.title, symbol: filter.symbol,
                                   count: preferences.showsCounts ? store.count(filter, settings: preferences.values, installed: installed) : nil)
                    }
                    if preferences.showsFolders { FolderSection(isCompact: isCompact) }
                }
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
            LoadCard()
            StoresRow()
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

/// «Игра скрыта · Отменить». Уходит сама, но ждёт, пока на ней мышь.
struct HiddenNote: View {
    let game: Game
    let number: Int
    @Environment(Preferences.self) private var preferences
    @Environment(Navigator.self) private var navigator
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "eye.slash").font(.system(size: 16, weight: .medium)).foregroundStyle(.white.opacity(0.7))
            VStack(alignment: .leading, spacing: 2) {
                Text(tr("Скрыто: \(game.name)")).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Text(tr("Вернуть можно и позже: Настройки, раздел «Игры»")).font(.system(size: 12)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
            }
            Button(tr("Отменить")) {
                preferences.hiddenGames.remove(game.id)
                navigator.hidden = nil
            }
            .buttonStyle(QuietButton(height: 32))
        }
        .padding(.leading, 18).padding(.trailing, 12).padding(.vertical, 11)
        .frame(maxWidth: 520).fixedSize(horizontal: true, vertical: true)
        .background(Color(white: 0.15), in: .capsule)
        .overlay { Capsule().strokeBorder(.white.opacity(0.14)).allowsHitTesting(false) }
        .shadow(color: .black.opacity(0.45), radius: 24, y: 8)
        // Иначе щелчок по тексту проваливается на обложку под плашкой.
        .contentShape(.rect)
        .onTapGesture {}
        .onHover { isHovered = $0 }
        .task(id: isHovered) {
            guard !isHovered else { return }
            try? await Task.sleep(for: .seconds(7))
            if !Task.isCancelled, navigator.hiddenCount == number { navigator.hidden = nil }
        }
    }
}
