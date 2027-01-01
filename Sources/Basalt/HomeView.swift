import SteamLibrary
import SwiftUI

struct HomeView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(EngineStore.self) private var engine
    @Environment(Preferences.self) private var preferences
    @Environment(Navigator.self) private var navigator

    var body: some View {
        if store.account == nil {
            if store.hasStarted { EmptyHome() } else { Color.clear }
        } else { library }
    }

    private var library: some View {
        let settings = preferences.values
        let banner = store.banner(settings, engine)
        return ScrollView {
            VStack(alignment: .leading, spacing: 38) {
                if let banner {
                    FeaturedBanner(game: banner).tinted(by: banner)
                } else {
                    Text(store.isLoading ? tr("Читаю библиотеку") : tr("Твоя библиотека"))
                        .font(.system(size: 28, weight: .bold)).padding(.horizontal, 32).padding(.top, 36)
                }
                if store.isCollecting { CollectingNote().padding(.horizontal, 32) }
                ForEach(settings.homeSections, id: \.self) { section in
                    let games = store.games(for: section, settings: settings, banner: banner).prefix(14)
                    if !games.isEmpty {
                        row(section.title, isHistory: section == .recent) {
                            ForEach(games) { game in
                                if section == .recent {
                                    // В истории важнее, когда играли, чем сколько игра весит.
                                    WideCard(game: game, detail: [game.lastPlayed?.relativeText, game.playtimeText].compactMap(\.self).joined(separator: " · "))
                                        .frame(width: max(settings.cardWidth * 1.9, 270))
                                } else if settings.cardShape == .wide {
                                    WideCard(game: game).frame(width: max(settings.cardWidth * 1.9, 270))
                                } else {
                                    CoverCard(game: game).frame(width: settings.cardWidth)
                                }
                            }
                        }
                    }
                }
            }
            .padding(.bottom, 40)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
    }

    private func row(_ title: String, isHistory: Bool, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text(title).font(.system(size: 20, weight: .bold)).accessibilityAddTraits(.isHeader)
                if isHistory {
                    Button { navigator.show(.library(.played)) } label: {
                        HStack(spacing: 4) {
                            Text(tr("Вся история"))
                            Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                        }
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.65)).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 32)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: preferences.spacing) { content() }
                    .padding(.horizontal, 32)
                    .padding(.vertical, 18)
            }
            .scrollIndicators(.never)
            .scrollClipDisabled()
        }
    }
}

struct FeaturedBanner: View {
    let game: Game
    @Environment(Navigator.self) private var navigator
    @Environment(LibraryStore.self) private var store
    @Environment(EngineStore.self) private var engine
    @Environment(Preferences.self) private var preferences

    var body: some View {
        let status = GameStatus.of(game, store, engine, preferences.values)
        Color.clear
            .frame(height: 430)
            .overlay { Artwork(url: game.hero ?? game.cover, pixels: 2200) { Color.clear } }
            .clipped()
            .overlay { LinearGradient(colors: [.black.opacity(0.7), .clear], startPoint: .leading, endPoint: .center) }
            .mask { LinearGradient(stops: [.init(color: .black, location: 0.6), .init(color: .clear, location: 1)],
                                   startPoint: .top, endPoint: .bottom) }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 20) {
                    GameLogo(game: game)
                    HStack(spacing: 14) {
                        PlayButton(game: game)
                        Button(tr("Подробнее")) { navigator.open(game) }.buttonStyle(QuietButton(height: 44))
                        VStack(alignment: .leading, spacing: 2) {
                            // В случайную игру могли ни разу не играть: «0 минут» под ней ни о чём не говорит.
                            let hasStory = status.isCalm && game.wasPlayed
                            Text(hasStory ? tr("В игре \(game.playtimeText)") : status.title).font(.system(size: 14, weight: .semibold))
                            if let detail = hasStory ? game.lastPlayed.map({ tr("Последний запуск \($0.relativeText)") }) : status.detail {
                                Text(detail).font(.system(size: 13)).foregroundStyle(.white.opacity(0.75)).lineLimit(4).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 460, alignment: .leading)
                            }
                        }
                        .padding(.leading, 6)
                    }
                }
                .padding(32)
            }
    }
}

/// Первые минуты после входа список неполный: Steam ещё качает данные.
struct CollectingNote: View {
    @Environment(LibraryStore.self) private var store
    @Environment(Preferences.self) private var preferences

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(tr("Собираю библиотеку")).font(.system(size: 14, weight: .semibold))
            ProgressTrack(part: nil, color: preferences.accentColor, height: 5)
            Text(store.games.isEmpty ? tr("Steam загружает список твоих игр. В первый раз это занимает несколько минут.")
                : tr("Уже нашлось игр: \(store.games.count). Остальные появятся сами.")).font(.system(size: 12)).foregroundStyle(.white.opacity(0.7))
        }
        .padding(16)
        .frame(maxWidth: 520, alignment: .leading)
        .background(.black.opacity(0.32), in: .rect(cornerRadius: 14, style: .continuous))
    }
}

struct LibraryView: View {
    let filter: LibraryFilter
    /// Страница папки. Список тот же, а сверху коллаж.
    var folderID: UUID?
    @Environment(LibraryStore.self) private var store
    @Environment(EngineStore.self) private var engine
    @Environment(Preferences.self) private var preferences
    @Environment(Navigator.self) private var navigator
    @State private var platform = PlatformFilter.all

    var body: some View {
        let folder = folderID.flatMap(preferences.folder)
        let everything = store.visible(filter, folder: folder ?? folderID.map { _ in Folder() }, sort: preferences.sort, settings: preferences.values, installed: filter == .downloaded ? store.ready(engine) : store.installed(engine))
        let loading = filter == .downloaded ? loads : []
        let macCount = everything.count { PlatformFilter.mac.includes($0) }, isMixed = macCount > 0 && macCount < everything.count
        // Остался один вид игр: кнопок нет, и отбирать нечего.
        let games = isMixed ? everything.filter(platform.includes) : everything
        VStack(spacing: 0) {
            if let folder { FolderBanner(folder: folder, games: everything) }
            HStack(spacing: 14) {
                if folder == nil {
                Text(filter.title).font(.system(size: 28, weight: .bold)).lineLimit(1).fixedSize().accessibilityAddTraits(.isHeader)
                if filter == .downloaded, !games.isEmpty {
                    let total = games.compactMap { store.copy(of: $0, engine)?.size }.reduce(0, +)
                    Text(total > 0 ? tr("Занимают \(total.shortSizeText)") : "").font(.system(size: 14)).foregroundStyle(.white.opacity(0.65)).lineLimit(1).fixedSize()
                }
                } else if isMixed { platforms(everything.count, macCount) }
                Spacer()
                searchField
                // История всегда идёт по времени.
                if filter != .played { sortMenu }
            }
            .padding(.horizontal, 32)
            .padding(.top, folder == nil ? 34 : 12)
            .padding(.bottom, 14)
            .background { Color.clear.contentShape(.rect).gesture(WindowDragGesture()) }

            if folder == nil, isMixed { platforms(everything.count, macCount).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 32).padding(.bottom, 6) }
            ScrollView {
                if store.isCollecting { CollectingNote().padding(.horizontal, 32) }
                if let problem = store.problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .padding(16)
                        .background(.black.opacity(0.4), in: .rect(cornerRadius: 12))
                        .padding(.horizontal, 32)
                }
                VStack(alignment: .leading, spacing: preferences.spacing + 6) {
                    if filter == .played {
                        ForEach(HistoryDay.split(games)) { day in
                            Text(day.id).font(.system(size: 17, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                                .padding(.top, 8).accessibilityAddTraits(.isHeader)
                            cards(day.games)
                        }
                    } else if !loading.isEmpty {
                        section(tr("Скачивается"), loading.count)
                        VStack(spacing: 10) {
                            ForEach(Array(loading.enumerated()), id: \.element.item.id) { index, load in LoadRow(item: load.item, game: load.game, isMain: index == 0) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if !games.isEmpty {
                            section(tr("Уже скачаны"), games.count).padding(.top, 10)
                            cards(games)
                        }
                    } else { cards(games) }
                }
                .padding(.horizontal, 32)
                .padding(.vertical, 20)
                // Без игр прокрутка сжалась бы до пустого содержимого, а вместе с ней и надпись поверх неё.
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .animation(.smooth(duration: 0.35), value: loading.map(\.item.id))
            .overlay { if games.isEmpty, loading.isEmpty { emptyState } }
        }
    }

    private var loads: [(item: Loads.Item, game: Game)] {
        Loads.shared.items.compactMap { item in
            // Докачанная через миг появится ниже: двух одинаковых рядом не показываем.
            if item.stage == .done, store.ready(engine).contains(item.id) { return nil }
            return store.games.first { $0.id == item.id && !preferences.hiddenGames.contains($0.id) }.map { (item, $0) }
        }
    }

    private func section(_ title: String, _ count: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(.system(size: 17, weight: .semibold)).foregroundStyle(.white.opacity(0.9)).accessibilityAddTraits(.isHeader)
            Text("\(count)").font(.system(size: 14)).monospacedDigit().foregroundStyle(.white.opacity(0.6))
        }
    }

    private func cards(_ games: [Game]) -> some View {
        let isWide = preferences.cardShape == .wide
        return CardGrid(games: games, width: isWide ? max(preferences.cardWidth * 1.7, 240) : preferences.cardWidth, spacing: preferences.spacing, ratio: isWide ? 1 / 1.875 : 1.5) { game in
            if isWide { WideCard(game: game) } else { CoverCard(game: game) }
        }
    }

    private func platforms(_ all: Int, _ mac: Int) -> some View {
        HStack(spacing: 8) {
            ForEach(PlatformFilter.allCases, id: \.self) { item in
                let count = item == .all ? all : item == .mac ? mac : all - mac
                Chip(title: "\(item.title)  \(count)", isSelected: platform == item) { platform = item }
            }
        }
    }

    /// Поиск один на весь Basalt: поле только открывает его.
    private var searchField: some View {
        Button { navigator.isSearching = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                Text(tr("Найти игру")).font(.system(size: 13)).lineLimit(1)
                Spacer(minLength: 8)
                Text(verbatim: "⌘K").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.75))
                    .padding(.horizontal, 7).frame(height: 22).background(.white.opacity(0.12), in: .rect(cornerRadius: 6, style: .continuous))
            }
            .foregroundStyle(.white.opacity(0.65))
            .padding(.leading, 14).padding(.trailing, 8)
            .frame(minWidth: 150, idealWidth: 230, maxWidth: 230).frame(height: 36)
            .background(.white.opacity(0.10), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .help(tr("Поиск по всем играм: ⌘K")).accessibilityLabel(tr("Найти игру"))
    }

    private var sortMenu: some View {
        @Bindable var preferences = preferences
        let sort = preferences.sort
        return Menu {
            Picker(tr("Сортировка"), selection: $preferences.values.sort) {
                ForEach(LibrarySort.allCases, id: \.self) { Text($0.title) }
            }
            .pickerStyle(.inline)
        } label: {
            Label(sort.title, systemImage: "arrow.up.arrow.down")
        }
        .menuStyle(.button)
        .buttonStyle(QuietButton())
        .fixedSize()
        .accessibilityLabel(tr("Сортировка: \(sort.title)"))
    }

    @ViewBuilder private var emptyState: some View {
        if let folderID, let folder = preferences.folder(folderID) {
            VStack(spacing: 14) {
                Image(systemName: folder.symbol).font(.system(size: 40)).foregroundStyle(.white.opacity(0.5))
                Text(tr("В папке пока пусто")).font(.system(size: 18, weight: .semibold))
                Text(tr("Перетащи обложку на папку в меню слева или выбери игры списком.")).font(.system(size: 13)).foregroundStyle(.white.opacity(0.65)).multilineTextAlignment(.center)
                Button(tr("Выбрать игры")) { navigator.folder = FolderDraft(folder: folder, isNew: false) }.buttonStyle(PrimaryButton())
            }
            .frame(maxWidth: 380)
        } else if store.account == nil {
            VStack(spacing: 14) {
                Image(systemName: "storefront").font(.system(size: 40)).foregroundStyle(.white.opacity(0.5))
                Text(tr("Здесь пока пусто")).font(.system(size: 18, weight: .semibold))
                Text(tr("Один раз установи Steam и войди в него. Потом здесь появятся твои игры.")).font(.system(size: 13)).foregroundStyle(.white.opacity(0.65)).multilineTextAlignment(.center)
                Button(tr("Подключить Steam")) { navigator.show(.stores) }.buttonStyle(PrimaryButton())
            }
            .frame(maxWidth: 380)
        } else if store.isLoading {
            ProgressView(tr("Читаю библиотеку"))
        } else if store.problem == nil, !store.isCollecting {
            ContentUnavailableView(tr("Здесь пока пусто"), systemImage: filter.symbol,
                                   description: Text(emptyHint))
        }
    }

    private var emptyHint: String {
        switch filter {
        case .favorites: tr("Открой игру и нажми на сердце, чтобы она появилась здесь.")
        case .downloaded: tr("Здесь будут игры, которые ты установишь.")
        case .played: tr("Здесь будут игры, в которые ты играл, последние сверху.")
        default: tr("Открой Steam, чтобы он обновил список игр.")
        }
    }
}
