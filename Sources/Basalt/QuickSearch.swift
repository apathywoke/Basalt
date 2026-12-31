import SteamLibrary
import SwiftUI

/// Поиск по первым буквам, по инициалам и даже с забытой русской раскладкой: «вщеф» найдёт Dota.
enum QuickMatch {
    private static let layout = Dictionary(uniqueKeysWithValues: zip("йцукенгшщзхъфывапролджэячсмитьбю", "qwertyuiop[]asdfghjkl;'zxcvbnm,.")) // не текст

    static func variants(_ query: String) -> [String] {
        let plain = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard plain.contains(where: { layout[$0] != nil }) else { return plain.isEmpty ? [] : [plain] }
        return [plain, String(plain.map { layout[$0] ?? $0 }), plain.applyingTransform(.toLatin, reverse: false)?.folding(options: .diacriticInsensitive, locale: nil)].compactMap(\.self)
    }

    /// Чем меньше, тем точнее. `nil`: не подходит.
    static func score(_ name: String, _ variants: [String]) -> Int? {
        let plain = name.lowercased().folding(options: .diacriticInsensitive, locale: nil)
        let words = plain.split { !$0.isLetter && !$0.isNumber }
        let initials = String(words.compactMap(\.first))
        return variants.compactMap { query -> Int? in
            if plain.hasPrefix(query) { return 0 }
            if words.contains(where: { $0.hasPrefix(query) }) { return 1 }
            if query.count > 1, initials.hasPrefix(query) { return 2 }
            return plain.contains(query) ? 3 : nil
        }.min()
    }

    static func find(_ query: String, in games: [Game], installed: Set<Int>, limit: Int = 60) -> [Game] {
        let variants = variants(query)
        func order(_ a: Game, _ b: Game) -> Bool {
            (installed.contains(a.id) ? 0 : 1, b.lastPlayed ?? .distantPast, a.name) < (installed.contains(b.id) ? 0 : 1, a.lastPlayed ?? .distantPast, b.name)
        }
        // Пустая строка: то, во что играли недавно.
        if variants.isEmpty { return Array(games.filter(\.wasPlayed).sorted { ($0.lastPlayed ?? .distantPast) > ($1.lastPlayed ?? .distantPast) }.prefix(7)) }
        return games.compactMap { game in score(game.name, variants).map { (game, $0) } }
            .sorted { $0.1 == $1.1 ? order($0.0, $1.0) : $0.1 < $1.1 }.prefix(limit).map(\.0)
    }
}

/// ⌘K: пара букв, Enter, и игра запускается.
struct QuickSearch: View {
    @Environment(LibraryStore.self) private var store
    @Environment(EngineStore.self) private var engine
    @Environment(Preferences.self) private var preferences
    @Environment(Navigator.self) private var navigator
    @State private var query = ""
    @State private var selected = 0
    @FocusState private var isFocused: Bool

    var body: some View {
        let games = QuickMatch.find(query, in: store.visible(.all, sort: .name, settings: preferences.values), installed: store.installed(engine))
        ZStack(alignment: .top) {
            Color.black.opacity(0.55).contentShape(.rect).onTapGesture(perform: close)
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Image(systemName: "magnifyingglass").font(.system(size: 18, weight: .medium)).foregroundStyle(.white.opacity(0.6))
                    TextField(tr("Во что сыграем?"), text: $query).textFieldStyle(.plain).font(.system(size: 20)).focused($isFocused)
                        .onSubmit { if games.indices.contains(selected) { choose(games[selected]) } }
                        .onKeyPress(.downArrow) { move(1, games.count) }
                        .onKeyPress(.upArrow) { move(-1, games.count) }
                        .onKeyPress(keys: [.return], phases: .down) { press in
                            guard press.modifiers.contains(.command), games.indices.contains(selected) else { return .ignored }
                            open(games[selected])
                            return .handled
                        }
                        .onExitCommand(perform: close)
                }
                .padding(.horizontal, 20).frame(height: 60)
                if !games.isEmpty {
                    Divider()
                    ScrollViewReader { scroll in
                        ScrollView {
                            LazyVStack(spacing: 2) { ForEach(Array(games.enumerated()), id: \.element.id) { index, game in Button { choose(game) } label: { row(game, index == selected) }.buttonStyle(.plain).focusable(false).id(game.id) } }.padding(8)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        // Семь строк на виду, остальное прокруткой.
                        .frame(height: min(CGFloat(games.count), 7) * 56 + 14)
                        .onChange(of: selected) { if games.indices.contains(selected) { scroll.scrollTo(games[selected].id) } }
                        .onChange(of: query) { if let first = games.first { scroll.scrollTo(first.id, anchor: .bottom) } }
                    }
                    Text(tr("↩ играть или открыть · ⌘↩ страница игры")).font(.system(size: 11)).foregroundStyle(.white.opacity(0.5)).padding(.bottom, 10)
                } else {
                    Text(tr("Ничего не нашлось")).font(.system(size: 14)).foregroundStyle(.white.opacity(0.6)).padding(22)
                }
            }
            .frame(width: 560)
            .background(Color(white: 0.13), in: .rect(cornerRadius: 18, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.14)).allowsHitTesting(false) }
            .shadow(color: .black.opacity(0.5), radius: 40, y: 14)
            .padding(.top, 110)
            .accessibilityAddTraits(.isModal)
        }
        .onAppear { isFocused = true }
        .onChange(of: query) { selected = 0 }
    }

    private func row(_ game: Game, _ isSelected: Bool) -> some View {
        HStack(spacing: 12) {
            Artwork(url: game.cover, pixels: 120) { Color(white: 0.2) }.frame(width: 30, height: 45).clipShape(.rect(cornerRadius: 5, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(game.name).font(.system(size: 14, weight: .medium)).lineLimit(1)
                Text(game.playtimeText).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
            }
            Spacer()
            if Play.isReady(game, store, engine) {
                Label(tr("Играть"), systemImage: "play.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(isSelected ? AnyShapeStyle(preferences.accentColor) : AnyShapeStyle(.white.opacity(0.7)))
            }
        }
        .padding(.horizontal, 10).frame(height: 54)
        .background(.white.opacity(isSelected ? 0.11 : 0), in: .rect(cornerRadius: 10, style: .continuous))
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private func move(_ step: Int, _ count: Int) -> KeyPress.Result {
        if count > 0 { selected = min(max(selected + step, 0), count - 1) }
        return .handled
    }

    private func close() { navigator.isSearching = false }

    private func open(_ game: Game) {
        close()
        navigator.open(game)
    }

    private func choose(_ game: Game) {
        guard Play.isReady(game, store, engine) else { return open(game) }
        close()
        Play.start(game, store, engine, preferences.values)
    }
}

/// Запуск игры из любого места: с кнопки, из поиска, из меню карточки.
@MainActor
enum Play {
    static func isReady(_ game: Game, _ store: LibraryStore, _ engine: EngineStore) -> Bool {
        if store.runsNatively(game, engine) { return store.installs[game.id] == .installed && store.launching != game.id }
        let state = engine.state(of: game)
        return state == .ready || state == .closedEarly
    }

    static func start(_ game: Game, _ store: LibraryStore, _ engine: EngineStore, _ settings: Settings) {
        if store.runsNatively(game, engine) { if store.openInSteam(game) { engine.showNativeLaunch(game) } } else { engine.play(game, games: store.games, settings: settings) }
    }
}
