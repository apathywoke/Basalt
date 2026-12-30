import SteamLibrary
import SwiftUI

/// Папка, которую собрал сам человек. Игра может лежать в нескольких сразу.
struct Folder: Codable, Equatable, Identifiable, Hashable {
    var id = UUID()
    var name = ""
    var symbol = "folder"
    var games: [Int] = []

    static let symbols = ["folder", "star", "bolt", "flame", "moon", "gamecontroller", "person.2", "trophy", "puzzlepiece", "car", "theatermasks", "hourglass"]
}

extension Preferences {
    func folder(_ id: UUID) -> Folder? { values.folders.first { $0.id == id } }

    func save(_ folder: Folder) {
        if let index = values.folders.firstIndex(where: { $0.id == folder.id }) { values.folders[index] = folder } else { values.folders.append(folder) }
    }

    func remove(_ folder: Folder) { values.folders.removeAll { $0.id == folder.id } }

    func add(_ game: Int, to id: UUID) {
        guard let index = values.folders.firstIndex(where: { $0.id == id }), !values.folders[index].games.contains(game) else { return }
        values.folders[index].games.append(game)
    }

    func toggle(_ game: Int, in id: UUID) {
        guard let index = values.folders.firstIndex(where: { $0.id == id }) else { return }
        if values.folders[index].games.contains(game) { values.folders[index].games.removeAll { $0 == game } } else { values.folders[index].games.append(game) }
    }

    func move(_ folder: Folder, by step: Int) {
        guard let index = values.folders.firstIndex(where: { $0.id == folder.id }), values.folders.indices.contains(index + step) else { return }
        values.folders.swapAt(index, index + step)
    }
}

/// Игра, которую тащат мышью. Обычный текст с меткой: чужой текст папка не примет.
enum GameDrag {
    static func text(_ game: Game) -> String { "basalt-game:\(game.id)" }
    static func id(_ text: String) -> Int? { text.hasPrefix("basalt-game:") ? Int(text.dropFirst(12)) : nil }
}

/// Раздел «Папки» в меню слева. Сворачивается, чтобы не мешать тем, у кого папок много.
struct FolderSection: View {
    let isCompact: Bool
    @Environment(Preferences.self) private var preferences
    @Environment(Navigator.self) private var navigator
    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if isCompact { Rectangle().fill(.white.opacity(0.1)).frame(height: 1).padding(8) } else { header }
            if preferences.showsFolderList || isCompact {
                ForEach(preferences.folders) { FolderRow(folder: $0, isCompact: isCompact) }
                if preferences.folders.isEmpty, !isCompact {
                    Button { navigator.folder = FolderDraft() } label: {
                        Label(tr("Новая папка"), systemImage: "plus").font(.system(size: 13)).foregroundStyle(.white.opacity(0.6))
                            .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 34, alignment: .leading).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.top, 10)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Button { withAnimation(.easeOut(duration: 0.2)) { preferences.showsFolderList.toggle() } } label: {
                HStack(spacing: 6) {
                    Text(tr("Папки")).font(.system(size: 12, weight: .semibold))
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(preferences.showsFolderList ? 90 : 0))
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityValue(preferences.showsFolderList ? tr("Открыто") : tr("Закрыто"))
            Button { navigator.folder = FolderDraft() } label: {
                Image(systemName: "plus").font(.system(size: 12, weight: .semibold)).frame(width: 24, height: 24)
                    .background(.white.opacity(isHovered ? 0.14 : 0), in: .rect(cornerRadius: 7)).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .onHover { isHovered = $0 }
            .help(tr("Новая папка")).accessibilityLabel(tr("Новая папка"))
        }
        .foregroundStyle(.white.opacity(0.6))
        .padding(.leading, 10).padding(.trailing, 6)
        .frame(height: 28)
    }
}

private struct FolderRow: View {
    let folder: Folder
    let isCompact: Bool
    @Environment(LibraryStore.self) private var store
    @Environment(Preferences.self) private var preferences
    @Environment(Navigator.self) private var navigator
    @State private var isTargeted = false

    var body: some View {
        SidebarRow(screen: .folder(folder.id), title: folder.name, symbol: folder.symbol,
                   count: preferences.showsCounts ? store.visible(.all, folder: folder, sort: .name, settings: preferences.values).count : nil)
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(preferences.accentColor, lineWidth: 2).opacity(isTargeted ? 1 : 0).allowsHitTesting(false) }
            .dropDestination(for: String.self) { items, _ in
                let games = items.compactMap(GameDrag.id)
                for game in games { preferences.add(game, to: folder.id) }
                return !games.isEmpty
            } isTargeted: { isTargeted = $0 }
            .contextMenu {
                Button(tr("Изменить папку…")) { navigator.folder = FolderDraft(folder: folder, isNew: false) }
                Button(tr("Поднять выше")) { preferences.move(folder, by: -1) }.disabled(preferences.folders.first == folder)
                Button(tr("Опустить ниже")) { preferences.move(folder, by: 1) }.disabled(preferences.folders.last == folder)
            }
    }
}

/// «В папку» в меню игры: галочки у тех папок, где она уже лежит.
struct FolderMenu: View {
    let game: Game
    @Environment(Preferences.self) private var preferences
    @Environment(Navigator.self) private var navigator

    var body: some View {
        ForEach(preferences.folders) { folder in
            Toggle(isOn: Binding(get: { folder.games.contains(game.id) }, set: { _ in preferences.toggle(game.id, in: folder.id) })) { Label(folder.name, systemImage: folder.symbol) }
        }
        if !preferences.folders.isEmpty { Divider() }
        Button(tr("Новая папка…")) { navigator.folder = FolderDraft(folder: Folder(games: [game.id])) }
    }
}

struct FolderDraft: Equatable {
    var folder = Folder()
    var isNew = true
}

/// Создание и правка папки: имя, значок и игры в одном окне.
struct FolderEditor: View {
    @State var draft: FolderDraft
    @Environment(LibraryStore.self) private var store
    @Environment(Preferences.self) private var preferences
    @Environment(Navigator.self) private var navigator
    @State private var search = ""
    @State private var isAsking = false
    @FocusState private var isNaming: Bool

    private var name: String { draft.folder.name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Dialog(width: 480, close: { navigator.folder = nil }) {
            Text(draft.isNew ? tr("Новая папка") : tr("Изменить папку")).font(.system(size: 20, weight: .bold))
            field { TextField(tr("Название"), text: $draft.folder.name).focused($isNaming).onSubmit(save) }
            Flow(spacing: 6) {
                ForEach(Folder.symbols, id: \.self) { symbol in
                    let isSelected = draft.folder.symbol == symbol
                    Button { draft.folder.symbol = symbol } label: {
                        Image(systemName: symbol).symbolVariant(isSelected ? .fill : .none).font(.system(size: 14))
                            .foregroundStyle(isSelected ? (preferences.accentRGB.prefersBlackText ? .black : .white) : .white.opacity(0.8))
                            .frame(width: 30, height: 30)
                            .background(isSelected ? AnyShapeStyle(preferences.accentColor) : AnyShapeStyle(.white.opacity(0.08)), in: .rect(cornerRadius: 8)).contentShape(.rect)
                    }
                    .buttonStyle(.plain).accessibilityLabel(symbol).accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            HStack {
                Text(tr("Игры в папке")).font(.system(size: 14, weight: .medium))
                Text("\(draft.folder.games.count)").font(.system(size: 13)).foregroundStyle(.white.opacity(0.6)).monospacedDigit()
            }
            field { TextField(tr("Найти игру"), text: $search) }
            list
            HStack(spacing: 12) {
                if !draft.isNew {
                    Button(isAsking ? tr("Точно удалить?") : tr("Удалить папку")) { if isAsking { remove() } else { isAsking = true } }
                        .buttonStyle(QuietButton()).foregroundStyle(isAsking ? .red : .white).help(tr("Игры останутся в библиотеке"))
                }
                Spacer()
                Button(tr("Отмена")) { navigator.folder = nil }.buttonStyle(QuietButton()).keyboardShortcut(.cancelAction)
                Button(tr("Сохранить"), action: save).buttonStyle(PrimaryButton()).disabled(name.isEmpty)
            }
            .padding(.top, 4)
        }
        .onAppear { isNaming = true }
    }

    private func field(@ViewBuilder _ content: () -> some View) -> some View {
        content().textFieldStyle(.plain).padding(.horizontal, 14).frame(height: 38).background(.white.opacity(0.08), in: .rect(cornerRadius: 10))
    }

    private var list: some View {
        // Уже выбранные сверху: видно, что в папке, и легко убрать лишнее. Порядок не прыгает, пока ставишь галочки.
        let chosen = Set(navigator.folder?.folder.games ?? [])
        let games = store.visible(.all, sort: .name, search: search, settings: preferences.values)
        let ordered = games.filter { chosen.contains($0.id) } + games.filter { !chosen.contains($0.id) }
        return ScrollView {
            LazyVStack(spacing: 2) {
                ForEach(ordered) { game in
                    let isIn = draft.folder.games.contains(game.id)
                    Button { if isIn { draft.folder.games.removeAll { $0 == game.id } } else { draft.folder.games.append(game.id) } } label: {
                        HStack(spacing: 10) {
                            Image(systemName: isIn ? "checkmark.circle.fill" : "circle").foregroundStyle(isIn ? preferences.accentColor : .white.opacity(0.35))
                            Text(game.name).font(.system(size: 13)).lineLimit(1)
                            Spacer()
                        }
                        .padding(.horizontal, 10).frame(height: 30).contentShape(.rect)
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(isIn ? .isSelected : [])
                }
            }
            .padding(6)
        }
        .frame(height: 210)
        .background(.black.opacity(0.25), in: .rect(cornerRadius: 12, style: .continuous))
    }

    private func save() {
        guard !name.isEmpty else { return }
        draft.folder.name = name
        preferences.save(draft.folder)
        navigator.folder = nil
        if draft.isNew { navigator.show(.folder(draft.folder.id)) }
    }

    private func remove() {
        preferences.remove(draft.folder)
        navigator.forget(.folder(draft.folder.id))
        navigator.folder = nil
    }
}

/// Шапка папки: коллаж из фонов её игр.
struct FolderBanner: View {
    let folder: Folder
    let games: [Game]
    @Environment(Navigator.self) private var navigator
    @Environment(Preferences.self) private var preferences

    var body: some View {
        let shown = Array(games.filter { $0.hero != nil || $0.cover != nil }.prefix(4))
        HStack(spacing: 3) {
            ForEach(shown) { game in
                Color.clear.overlay { Artwork(url: game.hero ?? game.cover, pixels: 1100) { Color(white: 0.14) } }.clipped()
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: games.isEmpty ? 110 : 230)
        .overlay { LinearGradient(colors: [.black.opacity(0.15), .black.opacity(0.75)], startPoint: .top, endPoint: .bottom) }
        .mask { LinearGradient(stops: [.init(color: .black, location: 0.7), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom) }
        .background { Color.clear.contentShape(.rect).gesture(WindowDragGesture()) }
        .overlay(alignment: .bottomLeading) {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: folder.symbol).symbolVariant(.fill).font(.system(size: 26)).foregroundStyle(preferences.accentColor)
                VStack(alignment: .leading, spacing: 3) {
                    Text(folder.name).font(.system(size: 30, weight: .bold)).lineLimit(1).accessibilityAddTraits(.isHeader)
                    Text(summary).font(.system(size: 13)).foregroundStyle(.white.opacity(0.75))
                }
                Spacer()
                Button { navigator.folder = FolderDraft(folder: folder, isNew: false) } label: { Label(tr("Изменить"), systemImage: "pencil") }.buttonStyle(QuietButton())
            }
            .padding(.horizontal, 32).padding(.bottom, 16)
        }
    }

    private var summary: String {
        let hours = games.reduce(0) { $0 + $1.minutesPlayed } / 60
        return [tr("Игр: \(games.count)"), hours > 0 ? tr("сыграно \(hours) ч") : nil].compactMap(\.self).joined(separator: " · ")
    }
}
