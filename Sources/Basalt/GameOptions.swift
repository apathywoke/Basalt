import SteamLibrary
import SwiftUI
import WindowsEngine

extension WindowMode {
    @MainActor var title: String {
        switch self {
        case .auto: tr("Как решит игра")
        case .full: tr("Весь экран")
        case .borderless: tr("Окно во весь экран")
        case .window: tr("В окне")
        }
    }
}

/// Настройки одной игры. Показываем только то, что на неё действительно действует.
struct GameOptions: View {
    let game: Game
    @Environment(Preferences.self) private var preferences
    @Environment(EngineStore.self) private var engine
    @Environment(Navigator.self) private var navigator

    @State private var height: CGFloat = 400
    @State private var showsMore = false

    /// Раздел открыт сразу, если в нём уже что-то выбрано или игра только что не запустилась.
    private var needsMore: Bool {
        preferences.launchArguments[game.id] != nil || preferences.directX12Games[game.id] != nil || preferences.calmGames.contains(game.id) || preferences.plainMathGames.contains(game.id) || engine.state(of: game) == .closedEarly
    }

    private var usesDirectX12: Bool { engine.usesDirectX12(game, preferences.values) }
    private var canShrink: Bool { engine.canShrink(game, preferences.values) }

    var body: some View {
        Dialog(width: 520, close: { navigator.options = nil }) {
            VStack(alignment: .leading, spacing: 4) {
                Text(tr("Настройки игры")).font(.system(size: 20, weight: .bold)).accessibilityAddTraits(.isHeader)
                Text(game.name).font(.system(size: 13)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
            }
            // В маленьком окне середина прокручивается, а название и «Готово» остаются на месте.
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    speed.padding(.top, 6)
                    windowMode
                    Divider().padding(.top, 6)
                    more
                }
                .onAppear { showsMore = needsMore }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: height)
            HStack {
                Text(tr("Подействует при следующем запуске.")).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                Spacer()
                Button(tr("Готово")) { navigator.options = nil }.buttonStyle(PrimaryButton()).keyboardShortcut(.defaultAction)
            }
            .padding(.top, 8)
        }
    }

    /// Редкое: параметры запуска и то, что пробуют, когда игра не идёт.
    @ViewBuilder private var more: some View {
        Button { withAnimation(.easeOut(duration: 0.2)) { showsMore.toggle() } } label: {
            HStack(spacing: 8) {
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).rotationEffect(.degrees(showsMore ? 90 : 0))
                Text(tr("Дополнительно")).font(.system(size: 14, weight: .medium))
                Text(tr("Если игра не запускается или глючит")).font(.system(size: 13)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                Spacer(minLength: 0)
            }
            .frame(height: 30).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityValue(showsMore ? tr("Открыто") : tr("Закрыто"))
        if showsMore {
            trouble
            LaunchField(id: game.id)
            Line(tr("Не помогло?"), tr("Собери отчёт об этой игре")) {
                Button(tr("Сообщить о проблеме")) {
                    navigator.options = nil
                    navigator.report = ReportDraft(game: game)
                }
                .buttonStyle(QuietButton())
            }
        }
    }

    /// Как открывать игру. Только то, что она точно умеет; про GTA и другие игры на своих движках молчим.
    @ViewBuilder private var windowMode: some View {
        if let modes = engine.kind(of: game.id)?.windowModes {
            let chosen = preferences.windowModes[game.id] ?? .auto
            Field(tr("Как открывать")) {
                VStack(alignment: .leading, spacing: 8) {
                    Flow(spacing: 8) {
                        ForEach(modes, id: \.self) { mode in
                            Chip(title: mode.title, isSelected: chosen == mode) { preferences.windowModes[game.id] = mode == .auto ? nil : mode }
                        }
                    }
                    if let hint = windowHint(chosen) {
                        Text(hint).font(.system(size: 12)).foregroundStyle(.white.opacity(0.65)).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private func windowHint(_ mode: WindowMode) -> String? {
        if LaunchArguments.setsWindow(preferences.launchArguments[game.id] ?? "") { return tr("Размер или окно уже заданы в параметрах запуска, они важнее.") }
        if mode == .window, canShrink, preferences.values.speed(of: game.id).size != .full { return tr("«Баланс» и «Быстро» работают только на весь экран.") }
        return nil
    }

    /// Обычное для игр разрешение поменьше экрана: такое точно найдётся в списке.
    static var smallerSize: (Int, Int) {
        let width = NSScreen.main?.frame.width ?? 1710
        return [(2560, 1600), (1920, 1200), (1680, 1050), (1440, 900)].first { Double($0.0) <= width * 0.85 } ?? (1280, 800)
    }

    private var profile: Binding<SpeedProfile> {
        Binding(get: { preferences.values.speed(of: game.id) }, set: { new in
            // Предел кадров живёт отдельно, с картинкой его не копируем.
            preferences.gameSpeed[game.id] = new
            preferences.gameSpeed[game.id]?.frameLimit = 0
        })
    }

    @ViewBuilder private var speed: some View {
        if canShrink {
            SpeedChoice(speed: profile, isShared: preferences.gameSpeed[game.id] == nil) { preferences.gameSpeed[game.id] = nil }
        } else {
            let size = Self.smallerSize
            Hint(symbol: "bolt.fill", title: tr("Хочешь быстрее?"),
                 text: tr("В настройках самой игры поставь разрешение поменьше, например \(size.0)×\(size.1), и убавь тени и текстуры."))
        }
        if usesDirectX12 {
            Hint(symbol: "speedometer", title: tr("Кадров в секунду"), text: tr("Для игр с DirectX 12 предел кадров выбирай в настройках самой игры."))
        } else {
            FrameChoice(limit: Binding(get: { preferences.values.frameLimit(of: game.id) }, set: { preferences.frameLimits[game.id] = $0 }), shared: preferences.speed.frameLimit)
        }
    }

    /// Способ запуска: сам, DirectX 12 или обычный.
    private var way: Bool? { preferences.directX12Games[game.id] }

    @ViewBuilder private var trouble: some View {
        Text(tr("Поменяй что-то одно и попробуй снова.")).font(.system(size: 13)).foregroundStyle(.white.opacity(0.65))
        if engine.hasDirectX12 {
            Field(tr("Способ запуска")) {
                Flow(spacing: 8) {
                    Chip(title: tr("Сам выберет"), isSelected: way == nil) { preferences.directX12Games[game.id] = nil }
                    Chip(title: "DirectX 12", isSelected: way == true) { preferences.directX12Games[game.id] = true }
                    Chip(title: tr("Обычный"), isSelected: way == false) { preferences.directX12Games[game.id] = false }
                }
            }
        }
        // Про DirectX игры известно не всегда. Если точно новее девятого, переключатель ни на что не влияет.
        if !usesDirectX12, engine.requiredDirectX(game.id).map({ $0 < 10 }) ?? true {
            Switch(tr("Меньше нагрузки на Mac"), tr("Для простых игр с DirectX 9 и старше. Тяжёлые игры могут стать медленнее"), Binding(
                get: { preferences.calmGames.contains(game.id) },
                set: { if $0 { preferences.calmGames.insert(game.id) } else { preferences.calmGames.remove(game.id) } }
            ))
        }
        if preferences.acceleratesOldMath, EngineStore.canAccelerate(game), !usesDirectX12 {
            Switch(tr("Ускорение старых игр"), tr("Помогает играм примерно до 2012 года"), Binding(
                get: { !preferences.plainMathGames.contains(game.id) },
                set: { if $0 { preferences.plainMathGames.remove(game.id) } else { preferences.plainMathGames.insert(game.id) } }
            ))
        }
    }
}

/// Одно решение вместо процентов и коэффициентов: что важнее, картинка или скорость.
struct SpeedChoice: View {
    @Binding var speed: SpeedProfile
    /// Игра пользуется общей настройкой. `nil`: это и есть общая настройка.
    var isShared: Bool?
    var share: () -> Void = {}

    var body: some View {
        Field(tr("Что важнее?")) {
            HStack(spacing: 10) {
                if let isShared {
                    Tile(title: tr("Как у всех"), detail: tr("Общая настройка"), isSelected: isShared, action: share) { icon("square.grid.2x2.fill") }
                }
                ForEach(PictureSize.allCases, id: \.self) { size in
                    Tile(title: size.title, detail: detail(size), isSelected: isShared != true && speed.size == size) {
                        speed.size = size
                    } picture: { icon(symbol(size)) }
                }
            }
        }
    }

    private func icon(_ name: String) -> some View { Image(systemName: name).font(.system(size: 20, weight: .medium)).frame(height: 30) }

    private func symbol(_ size: PictureSize) -> String {
        switch size {
        case .full: "sparkles"
        case .balanced: "circle.lefthalf.filled"
        case .fast: "hare.fill"
        }
    }

    private func detail(_ size: PictureSize) -> String {
        switch size {
        case .full: tr("Самая чёткая картинка")
        case .balanced: tr("Быстрее, почти без потерь")
        case .fast: tr("Больше кадров, картинка мягче")
        }
    }
}

/// Предел кадров: 30, 60 или 120. Под кнопками сразу сказано, что даст выбранное.
struct FrameChoice: View {
    /// В общих настройках 0: сколько показывает экран. У игры `nil`: как в общих настройках.
    @Binding var limit: Int?
    /// Общий предел, если выбираем для одной игры.
    var shared: Int?
    @Environment(EngineStore.self) private var engine
    @Environment(Preferences.self) private var preferences

    var body: some View {
        let isAutomatic = shared == nil ? (limit ?? 0) == 0 : limit == nil
        Field(tr("Кадров в секунду")) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    if shared != nil { Chip(title: tr("Как у всех"), isSelected: isAutomatic) { limit = nil } }
                    // Игре эта кнопка нужна, только когда общий предел другой.
                    if shared != 0 || limit == 0 {
                        Chip(title: preferences.matchesScreen ? tr("Как экран") : tr("Без предела"), isSelected: limit == 0) { limit = 0 }
                    }
                    ForEach([30, 60, 120], id: \.self) { count in
                        Chip(title: "\(count)", isSelected: !isAutomatic && limit == count) { limit = count }
                            .accessibilityLabel(tr("\(count) кадров в секунду"))
                    }
                }
                Text(Self.hint(isAutomatic ? shared ?? 0 : limit ?? 0, screen: engine.screenRate(), matchesScreen: preferences.matchesScreen))
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.65)).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    static func hint(_ limit: Int, screen: Int, matchesScreen: Bool) -> String {
        if limit == 0 { return matchesScreen && screen > 0 ? tr("Не больше \(screen): столько показывает экран") : tr("Без предела") }
        if screen > 0, limit > screen { return tr("Экран показывает до \(screen), поэтому разницы не будет, а Mac нагреется сильнее") }
        if limit <= 30 { return tr("Не больше 30 кадров: Mac меньше греется и дольше держит заряд") }
        return tr("Не больше \(limit). Это предел, быстрее от него игра не станет")
    }
}

struct Hint: View {
    let symbol: String
    let title: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(.tint).frame(width: 20)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .medium))
                Text(text).font(.system(size: 13)).foregroundStyle(.white.opacity(0.72)).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.06), in: .rect(cornerRadius: 12, style: .continuous))
    }
}
