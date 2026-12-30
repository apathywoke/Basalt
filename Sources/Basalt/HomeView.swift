import SteamLibrary
import SwiftUI

struct HomeView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(Preferences.self) private var preferences

    var body: some View {
        let settings = preferences.values
        let banner = store.banner(settings)
        ScrollView {
            VStack(alignment: .leading, spacing: 38) {
                if let banner {
                    FeaturedBanner(game: banner).tinted(by: banner)
                } else {
                    Text(store.isLoading ? tr("Читаю библиотеку") : tr("Твоя библиотека"))
                        .font(.system(size: 28, weight: .bold)).padding(.horizontal, 32).padding(.top, 36)
                }
                if store.isCollecting { CollectingNote().padding(.horizontal, 32) }
                ForEach(settings.homeSections, id: \.self) { section in
                    let games = store.games(for: section, settings: settings).prefix(14)
                    if !games.isEmpty {
                        row(section.title) {
                            ForEach(games) { game in
                                if section == .recent || settings.cardShape == .wide {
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

    private func row(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.system(size: 20, weight: .bold)).padding(.horizontal, 32).accessibilityAddTraits(.isHeader)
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
                            Text(status.isCalm ? tr("В игре \(game.playtimeText)") : status.title).font(.system(size: 14, weight: .semibold))
                            if let detail = status.isCalm ? game.lastPlayed.map({ tr("Последний запуск \($0.relativeText)") }) : status.detail {
                                Text(detail).font(.system(size: 13)).foregroundStyle(.white.opacity(0.75)).lineLimit(2)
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
    @Environment(LibraryStore.self) private var store
    @Environment(EngineStore.self) private var engine
    @Environment(Preferences.self) private var preferences
    @State private var search = ""
    @FocusState private var isSearching: Bool
    @Environment(\.isPageShown) private var isPageShown

    var body: some View {
        let games = store.visible(filter, sort: preferences.sort, search: search, settings: preferences.values, installed: store.installed(engine))
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Text(filter.title).font(.system(size: 28, weight: .bold)).lineLimit(1).accessibilityAddTraits(.isHeader)
                if filter == .downloaded, !games.isEmpty {
                    let total = games.compactMap { store.copy(of: $0, engine)?.size }.reduce(0, +)
                    Text(total > 0 ? tr("Занимают \(total.shortSizeText)") : "").font(.system(size: 14)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                }
                Spacer()
                searchField
                sortMenu
            }
            .padding(.horizontal, 32)
            .padding(.top, 34)
            .padding(.bottom, 14)
            .background { Color.clear.contentShape(.rect).gesture(WindowDragGesture()) }

            ScrollView {
                if store.isCollecting { CollectingNote().padding(.horizontal, 32) }
                if let problem = store.problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .padding(16)
                        .background(.black.opacity(0.4), in: .rect(cornerRadius: 12))
                        .padding(.horizontal, 32)
                }
                let width = preferences.cardShape == .wide ? max(preferences.cardWidth * 1.7, 240) : preferences.cardWidth
                LazyVGrid(columns: [GridItem(.adaptive(minimum: width, maximum: width * 1.35), spacing: preferences.spacing)],
                          spacing: preferences.spacing + 6) {
                    ForEach(games) { game in
                        if preferences.cardShape == .wide { WideCard(game: game) } else { CoverCard(game: game) }
                    }
                }
                .padding(.horizontal, 32)
                .padding(.vertical, 20)
            }
            .overlay { if games.isEmpty { emptyState } }
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.6))
            TextField(tr("Найти игру"), text: $search)
                .textFieldStyle(.plain).focused($isSearching)
                .onExitCommand { search = ""; isSearching = false }
            if !search.isEmpty {
                Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.white.opacity(0.6)).accessibilityLabel(tr("Очистить поиск"))
            }
        }
        .padding(.horizontal, 14)
        .frame(width: 230, height: 36)
        .background(.white.opacity(0.10), in: .capsule)
        .overlay { Capsule().strokeBorder(isSearching ? preferences.accentColor : .white.opacity(0.08), lineWidth: isSearching ? 2 : 1) }
        .background { Button("") { isSearching = true }.keyboardShortcut("f").disabled(!isPageShown).opacity(0).accessibilityHidden(true) }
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
        if store.isLoading {
            ProgressView(tr("Читаю библиотеку"))
        } else if !search.isEmpty {
            ContentUnavailableView(tr("Ничего не нашлось"), systemImage: "magnifyingglass", description: Text(tr("Проверь, как написано «\(search)».")))
        } else if store.problem == nil, !store.isCollecting {
            ContentUnavailableView(tr("Здесь пока пусто"), systemImage: filter.symbol,
                                   description: Text(emptyHint))
        }
    }

    private var emptyHint: String {
        switch filter {
        case .favorites: tr("Открой игру и нажми на сердце, чтобы она появилась здесь.")
        case .downloaded: tr("Здесь будут игры, которые ты установишь.")
        default: tr("Открой Steam, чтобы он обновил список игр.")
        }
    }
}
