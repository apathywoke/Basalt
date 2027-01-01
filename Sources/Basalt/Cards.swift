import SteamLibrary
import SwiftUI

extension Int64 {
    /// «266 МБ»
    var sizeText: String { formatted(.byteCount(style: .file, spellsOutZero: false).locale(Translator.shared.locale)) }
    /// Для карточек, без лишних цифр: «64 ГБ», «1,4 ГБ», «104 МБ»
    var shortSizeText: String {
        let gigabytes = Double(self) / 1_000_000_000
        if gigabytes < 0.95 { return tr("\(Swift.max(Int((Double(self) / 1_000_000).rounded()), 1)) МБ") }
        return gigabytes < 9.95 ? tr("\(gigabytes.formatted(.number.precision(.fractionLength(0...1)).locale(Translator.shared.locale))) ГБ") : tr("\(Int(gigabytes.rounded())) ГБ")
    }
}

extension Date {
    // Даты на языке интерфейса, какой бы язык ни стоял в системе.
    var longText: String { formatted(Date.FormatStyle(date: .long, time: .omitted, locale: Translator.shared.locale)) }
    var relativeText: String {
        var style = Date.RelativeFormatStyle(presentation: .named)
        style.locale = Translator.shared.locale
        return formatted(style)
    }
}

extension Game {
    var playtimeText: String {
        switch minutesPlayed {
        case 0: wasPlayed ? tr("Меньше минуты") : tr("Не запускалась")
        case ..<60: tr("\(minutesPlayed) мин")
        default: tr("\((minutesPlayed / 60).formatted(.number.locale(Translator.shared.locale))) ч")
        }
    }
}

/// Чего ждать от игры на этом Mac.
enum SpeedVerdict: Equatable {
    case fps(Int)
    /// Настоящая цифра с прошлого запуска.
    case measured(Int)
    /// Античит не пускает Windows-версию на Mac.
    case blocked
    /// Режим DirectX 12 ещё не подключён.
    case needsDirectX12

    var text: String {
        switch self {
        // До первой игры это расчёт, а не замер, поэтому числа не обещаем.
        case .fps(50...): tr("Хорошая производительность")
        case .fps(30...): tr("Нормальная производительность")
        case .fps: tr("Низкая производительность")
        case .measured(let value): "\(value) FPS"
        case .blocked: tr("Не запустится")
        case .needsDirectX12: tr("Нужен DirectX 12")
        }
    }

    /// На странице игры слово «производительность» уже стоит в заголовке.
    var shortText: String {
        switch self {
        case .fps(50...): tr("Хорошая")
        case .fps(30...): tr("Нормальная")
        case .fps: tr("Низкая")
        case .measured, .blocked: text
        case .needsDirectX12: tr("Нужно дополнение")
        }
    }

    var color: Color {
        switch self {
        case .fps(50...), .measured(50...): Color(red: 0.35, green: 0.85, blue: 0.45)
        case .fps(30...), .measured(28...): Color(red: 1, green: 0.8, blue: 0.25)
        case .fps, .measured, .needsDirectX12: Color(red: 1, green: 0.5, blue: 0.25)
        case .blocked: Color(red: 0.95, green: 0.3, blue: 0.3)
        }
    }

    /// То же словами: не все знают, много это или мало.
    var words: String? {
        switch self {
        case .fps(50...): tr("Должна идти плавно")
        case .fps(30...): tr("Играть можно")
        case .fps(15...): tr("Может подтормаживать")
        case .fps: tr("Скорее не потянет")
        case .measured(50...): tr("Идёт плавно")
        case .measured(28...): tr("Идёт нормально")
        case .measured: tr("Игре тяжело на этом Mac")
        case .needsDirectX12: "DirectX 12"
        case .blocked: nil
        }
    }
}

extension SpeedStore {
    func verdict(for game: Game, isNative: Bool, hasDirectX12: Bool, measured: Int?) -> SpeedVerdict? {
        if !isNative, game.antiCheat == .blocking { return .blocked }
        if !isNative, let measured { return .measured(measured) }
        if !isNative, !hasDirectX12, entries[game.id]?.directX == 12 { return .needsDirectX12 }
        return estimate(for: game, isNative: isNative).map(SpeedVerdict.fps)
    }
}

private struct CardHoverKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Курсор над карточкой: на ней можно показать подробности.
    var isCardHovered: Bool {
        get { self[CardHoverKey.self] }
        set { self[CardHoverKey.self] = newValue }
    }
}

struct SpeedBadge: View {
    let game: Game
    @Environment(\.isCardHovered) private var isCardHovered
    @Environment(Preferences.self) private var preferences
    @Environment(SpeedStore.self) private var speed
    @Environment(LibraryStore.self) private var store
    @Environment(EngineStore.self) private var engine

    var body: some View {
        if case .downloading(let part) = store.copy(of: game, engine)?.state {
            label(Loads.shared.item(game.id)?.badgeText ?? part.map { "\(Int($0 * 100))%" } ?? tr("Скачивается")) { Image(systemName: "arrow.down").font(.system(size: 10, weight: .bold)) }
        } else if store.needsSteam(game, engine) {
            label(tr("Нужен Steam")) { Image(systemName: "puzzlepiece.extension.fill").font(.system(size: 10, weight: .bold)) }
        } else if preferences.showsSpeed, let verdict = speed.verdict(for: game, isNative: store.runsNatively(game, engine), hasDirectX12: engine.hasDirectX12, measured: engine.history.fps(of: game.id)) {
            // Оценка это подсказка, а не предупреждение: пока курсор не над карточкой, хватит точки, и название игры не закрыто.
            if case .fps = verdict, !isCardHovered {
                Circle().fill(verdict.color).frame(width: 9, height: 9).padding(6).background(.black.opacity(0.72), in: .circle).padding(8)
            } else {
                label(verdict.text) { Circle().fill(verdict.color).frame(width: 7, height: 7) }
            }
        }
    }

    /// Длинная подпись на узкой обложке встаёт в две строки, а на самой маленькой ещё и мельче.
    private func label(_ text: String, @ViewBuilder mark: () -> some View) -> some View {
        let mark = mark(), lines = text.split(separator: " ", maxSplits: 1).joined(separator: "\n")
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 5) { mark; Text(text).lineLimit(1).fixedSize() }
            HStack(spacing: 6) { mark; Text(lines).fixedSize() }
            HStack(spacing: 5) { mark; Text(lines).font(.system(size: 9.5, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.7) }
        }
        .font(.system(size: 11, weight: .semibold)).monospacedDigit()
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(.black.opacity(0.72), in: .rect(cornerRadius: 12, style: .continuous))
        .padding(6)
    }
}

/// Пока игра скачивается, обложка серая и снизу вверх наполняется цветом.
struct DownloadReveal: ViewModifier {
    let state: InstallState?
    @Environment(Preferences.self) private var preferences
    @Environment(\.gameTint) private var gameTint

    func body(content: Content) -> some View {
        if case .downloading(let part) = state {
            content.saturation(0).brightness(-0.12).opacity(0.55).background(.black)
                .overlay {
                    GeometryReader { proxy in
                        content.mask(alignment: .bottom) { Rectangle().frame(height: proxy.size.height * (part ?? 0)) }
                    }
                }
                .overlay(alignment: .bottom) {
                    GeometryReader { proxy in
                        let accent = (gameTint ?? preferences.accentRGB).color
                        Rectangle().fill(accent).shadow(color: accent, radius: 5).frame(height: 2)
                            .offset(y: proxy.size.height * (1 - (part ?? 0)) - 1)
                            .opacity(part == nil ? 0 : 1)
                    }
                }
                .animation(.easeOut(duration: 0.6), value: part)
        } else {
            content
        }
    }
}

/// Корзина на карточке установленной игры.
struct RemoveButton: View {
    let game: Game
    @Environment(Navigator.self) private var navigator
    @State private var isHovered = false

    var body: some View {
        Button { navigator.removing = game } label: {
            Image(systemName: "trash")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(isHovered ? 1 : 0.75))
                .frame(width: 28, height: 28)
                .background(isHovered ? AnyShapeStyle(Color(red: 0.86, green: 0.22, blue: 0.2)) : AnyShapeStyle(.white.opacity(0.13)), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(tr("Удалить игру"))
        .accessibilityLabel(tr("Удалить \(game.name)"))
    }
}

struct CoverArt: View {
    let game: Game
    var showsSpeed = false
    @Environment(Preferences.self) private var preferences
    @Environment(LibraryStore.self) private var store
    @Environment(EngineStore.self) private var engine

    var body: some View {
        Color.clear
            .aspectRatio(2 / 3, contentMode: .fit)
            .overlay {
                Artwork(url: game.cover, pixels: 640) {
                    ZStack {
                        LinearGradient(colors: [Color(white: 0.22), Color(white: 0.10)], startPoint: .top, endPoint: .bottom)
                        Text(game.name).font(.headline).multilineTextAlignment(.center).lineLimit(5).padding(14)
                    }
                }
                .modifier(DownloadReveal(state: store.copy(of: game, engine)?.state))
            }
            .overlay(alignment: .topTrailing) {
                if preferences.showsBadges { CardBadges(game: game) }
            }
            .overlay(alignment: .bottomLeading) { if showsSpeed { SpeedBadge(game: game) } }
            .clipped()
    }
}

struct CardBadges: View {
    let game: Game
    @Environment(Preferences.self) private var preferences

    var body: some View {
        HStack(spacing: 6) {
            if preferences.favorites.contains(game.id) { badge("heart.fill", preferences.accentColor) }
            if game.platform == .mac { badge("apple.logo", .white) }
        }
        .padding(8)
    }

    private func badge(_ symbol: String, _ color: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .semibold)).foregroundStyle(color)
            .frame(width: 24, height: 24)
            .background(.black.opacity(0.65), in: .circle)
    }
}

/// Подпись под карточкой. Состав зависит от настроек.
struct CardCaption: View {
    let game: Game
    @Environment(Preferences.self) private var preferences
    @Environment(LibraryStore.self) private var store
    @Environment(EngineStore.self) private var engine

    /// «579 ч · 83 ГБ».
    static func details(_ game: Game, _ copy: GameCopy?, _ size: Int64?, _ settings: Settings) -> String {
        if case .downloading = copy?.state { return tr("Скачивается") }
        let size = settings.showsSize ? size?.shortSizeText : nil
        return [settings.showsPlaytime ? game.playtimeText : nil, size].compactMap(\.self).joined(separator: " · ")
    }

    var body: some View {
        let copy = store.copy(of: game, engine), details = Self.details(game, copy, store.size(of: game, engine), preferences.values)
        if preferences.showsTitles || !details.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                if preferences.showsTitles { Text(game.name).font(.system(size: 13, weight: .semibold)).lineLimit(1) }
                if !details.isEmpty { Text(details).font(.system(size: 12)).foregroundStyle(.white.opacity(0.62)).lineLimit(1) }
            }
            .padding(.trailing, store.canRemove(game, engine) ? 34 : 0)
        }
    }
}

struct GameMenu: ViewModifier {
    let game: Game
    @Environment(LibraryStore.self) private var store
    @Environment(EngineStore.self) private var engine
    @Environment(SpeedStore.self) private var speed
    @Environment(Preferences.self) private var preferences
    @Environment(Navigator.self) private var navigator

    func body(content: Content) -> some View {
        content
            .help(game.name)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
            .draggable(GameDrag.text(game)) {
                Artwork(url: game.cover, pixels: 240) { Color(white: 0.2) }.frame(width: 70, height: 105).clipShape(.rect(cornerRadius: 8, style: .continuous))
            }
            .contextMenu {
                if Play.isReady(game, store, engine) { Button(tr("Играть")) { Play.start(game, store, engine, preferences.values) } }
                Button(tr("Открыть")) { navigator.open(game) }
                Button(preferences.favorites.contains(game.id) ? tr("Убрать из избранного") : tr("В избранное")) {
                    preferences.toggleFavorite(game.id)
                }
                Menu(tr("В папку")) { FolderMenu(game: game) }
                Divider()
                Button(tr("Скрыть из библиотеки")) { navigator.hide(game, preferences) }
                if store.canRemove(game, engine) { Button(tr("Удалить с диска…"), role: .destructive) { navigator.removing = game } }
            }
    }

    private var label: String {
        let size = store.size(of: game, engine)?.shortSizeText
        let verdict = preferences.showsSpeed ? speed.verdict(for: game, isNative: store.runsNatively(game, engine), hasDirectX12: engine.hasDirectX12, measured: engine.history.fps(of: game.id))?.text : nil
        var progress: String?
        if case .downloading(let part) = store.copy(of: game, engine)?.state { progress = Loads.shared.item(game.id)?.shortText(others: 0) ?? part.map { tr("Скачивается, \(Int($0 * 100))%") } ?? tr("Скачивается") }
        return [game.name, progress, game.playtimeText, size, verdict].compactMap(\.self).joined(separator: ", ")
    }
}

struct CoverCard: View {
    let game: Game
    @Environment(Navigator.self) private var navigator
    @Environment(LibraryStore.self) private var store
    @Environment(EngineStore.self) private var engine
    @State private var place = Place()
    @State private var isHovered = false

    var body: some View {
        Button { navigator.open(game, from: place.frame) } label: {
            VStack(alignment: .leading, spacing: 10) {
                HoloCard(game: game, place: place, onHover: { isHovered = $0; if $0 { navigator.highlight(game) } }) { CoverArt(game: game, showsSpeed: true).environment(\.isCardHovered, isHovered) }
                CardCaption(game: game)
            }
        }
        .buttonStyle(.plain)
        .modifier(GameMenu(game: game))
        // Отдельно от карточки: кнопка внутри кнопки не нажимается.
        .overlay(alignment: .bottomTrailing) { if store.canRemove(game, engine) { RemoveButton(game: game).padding(.bottom, 3) } }
    }
}

/// Широкая карточка с фоном игры. Ширину задаёт контейнер.
struct WideCard: View {
    let game: Game
    /// Подпись под названием вместо обычной справа.
    var detail: String?
    @Environment(Preferences.self) private var preferences
    @Environment(Navigator.self) private var navigator
    @Environment(LibraryStore.self) private var store
    @Environment(EngineStore.self) private var engine
    @State private var place = Place()
    @State private var isHovered = false

    var body: some View {
        let copy = store.copy(of: game, engine), details = detail ?? CardCaption.details(game, copy, store.size(of: game, engine), preferences.values)
        Button { navigator.open(game, from: place.frame) } label: {
            HoloCard(game: game, place: place, onHover: { isHovered = $0; if $0 { navigator.highlight(game) } }) {
                Color.clear
                    .aspectRatio(1.875, contentMode: .fit)
                    .overlay {
                        Artwork(url: game.hero ?? game.cover, pixels: 1100) { Color(white: 0.16) }.modifier(DownloadReveal(state: copy?.state))
                    }
                    .overlay {
                        LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .center, endPoint: .bottom)
                    }
                    .overlay(alignment: .bottomLeading) {
                        HStack(alignment: .bottom) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(game.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                                if let detail { Text(detail).font(.system(size: 13)).foregroundStyle(.white.opacity(0.8)).lineLimit(1) }
                            }
                            Spacer()
                            if detail == nil, !details.isEmpty {
                                Text(details).font(.system(size: 13)).foregroundStyle(.white.opacity(0.8)).fixedSize()
                            }
                        }
                        .padding(16)
                    }
                    .overlay(alignment: .topTrailing) { if preferences.showsBadges { CardBadges(game: game).padding(.trailing, store.canRemove(game, engine) ? 34 : 0) } }
                    .overlay(alignment: .topLeading) { SpeedBadge(game: game).environment(\.isCardHovered, isHovered) }
                    .clipped()
            }
        }
        .buttonStyle(.plain)
        .modifier(GameMenu(game: game))
        .overlay(alignment: .topTrailing) { if store.canRemove(game, engine) { RemoveButton(game: game).padding(6) } }
    }
}

struct GameLogo: View {
    let game: Game
    var height: CGFloat = 100

    var body: some View {
        if game.logo == nil {
            Text(game.name).font(.system(size: 42, weight: .bold)).lineLimit(2).shadow(radius: 12)
        } else {
            Artwork(url: game.logo, pixels: 900, contentMode: .fit, isTrimmed: true) { Color.clear }
                .frame(maxWidth: 340, maxHeight: height, alignment: .bottomLeading)
                .shadow(color: .black.opacity(0.5), radius: 14)
                .accessibilityLabel(game.name)
        }
    }
}
