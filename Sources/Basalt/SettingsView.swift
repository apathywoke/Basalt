import SteamLibrary
import SwiftUI
import WindowsEngine

enum SettingsTab: String, CaseIterable {
    case general, look, home, games

    var title: String {
        switch self {
        case .general: tr("Общие")
        case .look: tr("Оформление")
        case .home: tr("Главная и меню")
        case .games: tr("Игры")
        }
    }
}

struct SettingsView: View {
    @Environment(Navigator.self) private var navigator
    @Environment(Preferences.self) private var preferences

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 18) {
                Text(tr("Настройки")).font(.system(size: 28, weight: .bold)).accessibilityAddTraits(.isHeader)
                HStack(spacing: 8) {
                    ForEach(SettingsTab.allCases, id: \.self) { tab in
                        Chip(title: tab.title, isSelected: navigator.settingsTab == tab) { navigator.settingsTab = tab }
                    }
                }
            }
            .padding(.horizontal, 32)
            .padding(.top, 34)
            .padding(.bottom, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { Color.clear.contentShape(.rect).gesture(WindowDragGesture()) }

            HStack(alignment: .top, spacing: 28) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        switch navigator.settingsTab {
                        case .general: GeneralSettings()
                        case .look: LookSettings()
                        case .home: HomeSettings()
                        case .games: GamesSettings()
                        }
                    }
                    .frame(maxWidth: 760, alignment: .leading)
                    .padding(.vertical, 10)
                    .padding(.bottom, 30)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.never)
                .id(navigator.settingsTab)
                if navigator.settingsTab == .look { CardPreview() }
            }
            .padding(.horizontal, 32)
        }
        .tint(preferences.accentColor)
    }
}

// MARK: - Оформление

private struct LookSettings: View {
    @Environment(Preferences.self) private var preferences
    @Environment(LibraryStore.self) private var store
    @State private var isPickingImage = false
    @State private var imageProblem: String?

    var body: some View {
        @Bindable var preferences = preferences
        Panel(title: tr("Готовые стили")) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 138), spacing: 12)], spacing: 14) {
                ForEach(Preset.allCases, id: \.self) { preset in
                    Button { withAnimation(.easeOut(duration: 0.3)) { preset.apply(to: &preferences.values) } } label: { PresetSwatch(preset: preset) }
                        .buttonStyle(.plain)
                }
            }
            Line(tr("Не знаешь, что выбрать?"), tr("Basalt соберёт случайный вид. Нажимай, пока не понравится")) {
                Button { withAnimation(.easeOut(duration: 0.3)) { Preset.surprise(&preferences.values) } } label: { Label(tr("Удиви меня"), systemImage: "dice.fill") }
                    .buttonStyle(QuietButton())
            }
        }
        Panel(title: tr("Цвета")) {
            Field(tr("Цвет фона")) {
                Flow(spacing: 8) {
                    ForEach(Theme.allCases, id: \.self) { theme in
                        Chip(title: theme.title, isSelected: preferences.theme == theme, dot: theme.rgb.color) { preferences.theme = theme }
                    }
                }
            }
            Field(tr("Цвет кнопок")) { accents }
            Switch(tr("Цвет от игры"), tr("Кнопки и подсветка берут оттенок из обложки"), $preferences.values.usesGameColors)
        }
        Panel(title: tr("Фон")) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 10)], spacing: 10) {
                ForEach(BackdropStyle.allCases, id: \.self) { style in
                    Tile(title: style.title, detail: nil, isSelected: preferences.backdrop == style) {
                        if style == .wallpaper, preferences.wallpaper == nil { isPickingImage = true } else { preferences.backdrop = style }
                    } picture: { sample(style) }
                }
            }
            if preferences.backdrop == .wallpaper {
                Line(tr("Картинка"), tr("Basalt хранит свою копию")) {
                    Button(tr("Выбрать другую")) { isPickingImage = true }.buttonStyle(QuietButton())
                }
                Switch(tr("Размыть картинку"), tr("Текст поверх фона читается легче"), $preferences.values.blursWallpaper)
            }
            if let imageProblem { Text(imageProblem).font(.system(size: 13)).foregroundStyle(.yellow) }
            if preferences.backdrop != .plain { StepField(tr("Яркость"), $preferences.values.backdropBrightness, of: Brightness.self) }
        }
        .fileImporter(isPresented: $isPickingImage, allowedContentTypes: [.image]) { result in
            do {
                try preferences.setWallpaper(from: result.get())
                imageProblem = nil
            } catch {
                imageProblem = tr("Не удалось взять эту картинку. Выбери другую.")
            }
        }
        Panel(title: tr("Карточки")) {
            Choices(tr("Вид"), CardShape.allCases, \.title, $preferences.values.cardShape)
            StepField(tr("Размер"), $preferences.values.cardWidth, of: CardSize.self)
            StepField(tr("Расстояние"), $preferences.values.spacing, of: Density.self)
            StepField(tr("Углы"), $preferences.values.cornerRadius, of: Corners.self)
            Choices(tr("Анимация под курсором"), EffectLevel.allCases, \.title, $preferences.values.motion)
            // Без анимации перелива и так нет.
            if preferences.motion != .off {
                Switch(tr("Радужный перелив"), tr("Цветная рамка и блики, когда наводишь на обложку"), $preferences.values.hasRainbow)
            }
            Field(tr("Что показывать")) {
                Flow(spacing: 8) {
                    CheckChip(tr("Название"), $preferences.values.showsTitles)
                    CheckChip(tr("Время в игре"), $preferences.values.showsPlaytime)
                    CheckChip(tr("Размер на диске"), $preferences.values.showsSize)
                    CheckChip(tr("Производительность"), $preferences.values.showsSpeed)
                    CheckChip(tr("Значки"), $preferences.values.showsBadges)
                }
            }
        }
        Panel(title: tr("Сброс")) {
            Line(tr("Вернуть исходный вид"), tr("Избранное и скрытые игры останутся")) {
                Button(tr("Сбросить")) { withAnimation { preferences.reset() } }.buttonStyle(QuietButton())
            }
        }
    }

    private var accents: some View {
        Flow(spacing: 8) {
            ForEach(Accent.allCases, id: \.self) { accent in
                let isSelected = preferences.customAccent == nil && preferences.accent == accent
                Button {
                    preferences.customAccent = nil
                    preferences.accent = accent
                } label: { circle(accent.rgb.color, isSelected) }
                    .buttonStyle(.plain)
                    .help(accent.title)
                    .accessibilityLabel(accent.title)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
            ColorPicker(tr("Свой цвет"), selection: Binding(
                get: { preferences.accentColor }, set: { preferences.customAccent = RGB($0) }
            ), supportsOpacity: false)
            .labelsHidden().frame(height: 34).padding(.leading, 6).help(tr("Свой цвет"))
        }
    }

    private func circle(_ color: Color, _ isSelected: Bool) -> some View {
        Circle().fill(color).frame(width: 26, height: 26).padding(4)
            .overlay { Circle().strokeBorder(.white.opacity(isSelected ? 1 : 0), lineWidth: 2).allowsHitTesting(false) }
            .contentShape(.circle)
    }

    @ViewBuilder private func sample(_ style: BackdropStyle) -> some View {
        let theme = preferences.theme.rgb.color
        theme.frame(maxWidth: .infinity).frame(height: 58).overlay {
            switch style {
            case .art: Artwork(url: store.featured?.hero ?? store.featured?.cover, pixels: 320) { Color.clear }
            case .wallpaper:
                if let url = preferences.wallpaperURL { Artwork(url: url, pixels: 320) { Color.clear } } else { Image(systemName: "photo.badge.plus").font(.system(size: 20)) }
            case .gradient: LinearGradient(colors: [theme, preferences.accentColor.opacity(0.8)], startPoint: .bottomLeading, endPoint: .topTrailing)
            case .plain: EmptyView()
            }
        }
        .clipShape(.rect(cornerRadius: 8, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.white.opacity(0.12)).allowsHitTesting(false) }
    }
}

// MARK: - Главная и меню

private struct HomeSettings: View {
    @Environment(Preferences.self) private var preferences

    var body: some View {
        @Bindable var preferences = preferences
        Panel(title: tr("Главная")) {
            Choices(tr("При запуске открывать"), StartScreen.allCases, \.title, $preferences.values.startScreen)
            Choices(tr("Большая картинка сверху"), BannerChoice.allCases, \.title, $preferences.values.banner)
            Field(tr("Ряды с играми")) {
                VStack(spacing: 8) {
                    ForEach(Array(preferences.homeSections.enumerated()), id: \.element) { index, section in
                        HStack(spacing: 6) {
                            Text(section.title).font(.system(size: 14))
                            Spacer()
                            arrow("chevron.up", tr("Выше: \(section.title)"), index > 0) { move(index, by: -1) }
                            arrow("chevron.down", tr("Ниже: \(section.title)"), index < preferences.homeSections.count - 1) { move(index, by: 1) }
                            sectionToggle(section)
                        }
                    }
                    ForEach(HomeSection.allCases.filter { !preferences.homeSections.contains($0) }, id: \.self) { section in
                        HStack {
                            Text(section.title).font(.system(size: 14)).foregroundStyle(.white.opacity(0.62))
                            Spacer()
                            sectionToggle(section)
                        }
                    }
                }
            }
        }
        Panel(title: tr("Меню слева")) {
            Field(tr("Что показывать")) {
                Flow(spacing: 8) {
                    ForEach(LibraryFilter.allCases.filter { $0 != .all }, id: \.self) { filter in
                        CheckChip(filter.title, Binding(
                            get: { !preferences.hiddenFilters.contains(filter) },
                            set: { if $0 { preferences.hiddenFilters.remove(filter) } else { preferences.hiddenFilters.insert(filter) } }
                        ))
                    }
                    CheckChip(tr("Папки"), $preferences.values.showsFolders)
                    CheckChip(tr("Число игр"), $preferences.values.showsCounts)
                }
            }
            Switch(tr("Узкое меню"), tr("Только значки"), $preferences.values.isSidebarCompact)
        }
    }

    private func move(_ index: Int, by step: Int) {
        withAnimation(.easeOut(duration: 0.2)) { preferences.homeSections.swapAt(index, index + step) }
    }

    private func arrow(_ symbol: String, _ label: String, _ isEnabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).frame(width: 28, height: 28)
                .background(.white.opacity(0.10), in: .circle).contentShape(.circle)
        }
        .buttonStyle(.plain).disabled(!isEnabled).opacity(isEnabled ? 1 : 0.3).accessibilityLabel(label)
    }

    private func sectionToggle(_ section: HomeSection) -> some View {
        Toggle(section.title, isOn: Binding(
            get: { preferences.homeSections.contains(section) },
            set: { isOn in
                withAnimation(.easeOut(duration: 0.2)) {
                    if isOn { preferences.homeSections.append(section) } else { preferences.homeSections.removeAll { $0 == section } }
                }
            }
        )).labelsHidden().toggleStyle(.switch).padding(.leading, 8)
    }
}

// MARK: - Игры

private struct GamesSettings: View {
    @Environment(Navigator.self) private var navigator
    @Environment(EngineStore.self) private var engine
    @Environment(LibraryStore.self) private var store
    @Environment(Preferences.self) private var preferences
    @Environment(\.isPageShown) private var isPageShown
    @State private var showsExpert = CommandLine.arguments.contains("--expert")

    var body: some View {
        @Bindable var preferences = preferences
        Panel(title: tr("Как играть")) {
            SpeedChoice(speed: $preferences.values.speed)
            FrameChoice(limit: Binding(get: { preferences.speed.frameLimit }, set: { preferences.speed.frameLimit = $0 ?? 0 }))
            Switch(tr("Прятать Basalt во время игры"), tr("Для игр Windows, через 5 секунд после старта. Вернётся сам, когда игра закончится, а раньше его можно открыть из Dock"), $preferences.values.hidesWhilePlaying)
            Switch(tr("Показывать FPS в игре"), tr("Счётчик кадров в углу экрана"), $preferences.values.showsFrameCounter)
            Switch(tr("Оверлей Steam в играх"), tr("Чат и друзья по Shift+Tab. Занимает лишнюю память. Подействует, когда Steam откроется заново"), $preferences.values.showsOverlay)
            Text(tr("«Баланс» и «Быстро» действуют не во всех играх. Подсказка для остальных и отдельный выбор есть на странице игры, кнопка «Настройки игры»."))
            .font(.system(size: 12)).foregroundStyle(.white.opacity(0.62)).fixedSize(horizontal: false, vertical: true)
        }
        Panel(title: tr("Игры для Windows")) {
            if engine.phase == .ready { DirectX12Row() } else {
                Line(tr("DirectX 12"), tr("Нужен многим новым играм. Сначала подключи Steam, потом его можно будет добавить здесь.")) {
                    Button(tr("Открыть «Магазины»")) { navigator.show(.stores) }.buttonStyle(QuietButton())
                }
            }
        }
        .task(id: [engine.phase == .ready, isPageShown]) {
            guard isPageShown else { return }
            while !Task.isCancelled {
                await engine.refresh(games: store.games, settings: preferences.values)
                try? await Task.sleep(for: .seconds(3))
            }
        }
        Panel(title: tr("Список игр")) {
            Choices(tr("Порядок"), LibrarySort.allCases, \.title, $preferences.values.sort)
            Line(tr("Не видишь новую игру?"), tr("Прочитать список Steam заново")) {
                Button(store.isLoading ? tr("Обновляю") : tr("Обновить")) { Task { await store.reload() } }
                    .buttonStyle(QuietButton()).disabled(store.isLoading)
            }
            hiddenGames
        }
        VStack(alignment: .leading, spacing: 20) {
            Button { withAnimation(.easeOut(duration: 0.2)) { showsExpert.toggle() } } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).rotationEffect(.degrees(showsExpert ? 90 : 0))
                    Text(tr("Для знатоков")).font(.system(size: 14, weight: .medium))
                    Text(tr("Менять не обязательно")).font(.system(size: 13)).foregroundStyle(.white.opacity(0.55))
                }
                .padding(.horizontal, 6).frame(height: 32).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityValue(showsExpert ? tr("Открыто") : tr("Закрыто"))
            if showsExpert {
                Panel(title: tr("Для знатоков")) {
                    Switch(tr("Закрывать окно Steam во время игры"), tr("Освобождает память. Steam остаётся работать в фоне"), $preferences.values.lightensSteam)
                    Switch(tr("Не рисовать лишние кадры"), tr("Экран их всё равно не покажет, а Mac греется меньше. Для игр с DirectX 9–11"), $preferences.values.matchesScreen)
                    Switch(tr("Ускорять старые вычисления"), tr("Для игр примерно до 2012 года. Сетевые игры не затрагивает: античит принял бы это за взлом"), $preferences.values.acceleratesOldMath)
                    Switch(tr("Чёткое увеличение MetalFX"), tr("Помогает, только если игра сама рисует меньше экрана. Работает с DirectX 11"), $preferences.values.speed.upscales)
                    Switch(tr("Прятать игры без обложки"), tr("Обычно это старые или служебные записи"), $preferences.values.hidesCoverless)
                }
            }
        }
    }

    @ViewBuilder private var hiddenGames: some View {
        // Установленные сверху: они занимают место, хотя в библиотеке их не видно.
        let all = store.games.filter { preferences.hiddenGames.contains($0.id) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let hidden = all.filter { store.copy(of: $0, engine) != nil } + all.filter { store.copy(of: $0, engine) == nil }
        Field(tr("Скрытые игры")) {
            if hidden.isEmpty {
                Text(tr("Пока ничего не скрыто. Чтобы скрыть игру, нажми на карточку правой кнопкой."))
                    .font(.system(size: 13)).foregroundStyle(.white.opacity(0.65))
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(hidden) { game in
                        HStack {
                            Text(game.name).font(.system(size: 14)).lineLimit(1)
                            if let copy = store.copy(of: game, engine) {
                                Text(copy.size.map { tr("Занимает \($0.shortSizeText)") } ?? tr("Установлена"))
                                    .font(.system(size: 13)).foregroundStyle(.white.opacity(0.62)).lineLimit(1).fixedSize()
                            }
                            Spacer()
                            Button(tr("Вернуть")) { preferences.hiddenGames.remove(game.id) }
                                .buttonStyle(QuietButton()).accessibilityLabel(tr("Вернуть \(game.name)"))
                        }
                    }
                }
                if hidden.count > 1 { Button(tr("Вернуть все")) { preferences.hiddenGames = [] }.buttonStyle(QuietButton()) }
            }
        }
    }
}

// MARK: - Общие

private struct GeneralSettings: View {
    @Environment(Preferences.self) private var preferences
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var preferences = preferences
        Panel(title: tr("Язык")) {
            Flow(spacing: 8) {
                ForEach(AppLanguage.allCases, id: \.self) { language in
                    Chip(title: language.title, isSelected: preferences.language == language) { preferences.language = language }
                }
            }
            Text(tr("Меню у верхнего края экрана сменит язык после перезапуска Basalt.")).font(.system(size: 12)).foregroundStyle(.white.opacity(0.62))
        }
        AboutPanel()
        Panel(title: tr("Уведомления")) {
            Switch(tr("Сообщать, когда игра скачалась"), tr("Для игр, которые ставишь из Basalt, пока он открыт"), $preferences.values.notifiesDownloads)
            if preferences.notifiesDownloads, Notices.shared.isDenied {
                Line(tr("Уведомления выключены в настройках Mac"), tr("Включи их там для Basalt")) {
                    Button(tr("Открыть настройки Mac")) { Notices.showSettings() }.buttonStyle(QuietButton())
                }
            }
        }
        // Человек мог сходить в настройки Mac и вернуться.
        .task(id: scenePhase) { await Notices.shared.look() }
        DiagnosticsPanel()
        JournalPanel()
    }
}

// MARK: - Элементы

/// Образец сам «двигает курсор», поэтому любое изменение видно сразу.
private struct CardPreview: View {
    @Environment(\.isPageShown) private var isPageShown
    @Environment(LibraryStore.self) private var store
    @Environment(Preferences.self) private var preferences
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let game = store.featured {
            let style = preferences.holo
            VStack(alignment: .leading, spacing: 16) {
                TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || !isPageShown || (style.strength == 0 && style.tilt == 0))) { context in
                    let time = context.date.timeIntervalSinceReferenceDate
                    CoverArt(game: game, showsSpeed: true).modifier(HoloEffect(
                        pointer: CGPoint(x: 0.5 + 0.42 * cos(time * 1.1), y: 0.5 + 0.38 * sin(time * 1.1)), style: style))
                }
                CardCaption(game: game)
            }
            .frame(width: 200)
            .padding(.top, 24)
            .padding(.trailing, 8)
            .accessibilityHidden(true)
        }
    }
}

private struct PresetSwatch: View {
    let preset: Preset

    var body: some View {
        let sample = preset.sample
        VStack(alignment: .leading, spacing: 8) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(sample.theme.rgb.color)
                .overlay {
                    if sample.backdrop == .gradient {
                        LinearGradient(colors: [.clear, sample.accent.rgb.color.opacity(0.55)], startPoint: .bottomLeading, endPoint: .topTrailing)
                            .clipShape(.rect(cornerRadius: 12, style: .continuous))
                    }
                }
                .frame(height: 72)
                .overlay {
                    HStack(spacing: 6) {
                        ForEach(0..<3, id: \.self) { index in
                            RoundedRectangle(cornerRadius: sample.cornerRadius / 3)
                                .fill(index == 0 ? sample.accent.rgb.color : .white.opacity(0.25))
                                .frame(width: 24, height: 36)
                                .shadow(color: index == 0 && sample.glows ? sample.accent.rgb.color : .clear, radius: 8)
                        }
                    }
                }
                .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.16)).allowsHitTesting(false) }
            Text(preset.title).font(.system(size: 13, weight: .medium))
        }
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("Стиль \(preset.title)"))
        .accessibilityAddTraits(.isButton)
    }
}

struct Chip: View {
    let title: String
    let isSelected: Bool
    var dot: Color?
    var symbol: String?
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        // Выбранное просто светлее. Цветной на экране остаётся главная кнопка.
        Button(action: action) {
            HStack(spacing: 7) {
                if let dot {
                    Circle().fill(dot).frame(width: 12, height: 12).overlay { Circle().strokeBorder(.white.opacity(0.5)).allowsHitTesting(false) }
                }
                if let symbol { Image(systemName: symbol).font(.system(size: 11, weight: .bold)).frame(width: 12) }
                Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1).fixedSize()
            }
            .foregroundStyle(.white.opacity(isSelected || isHovered ? 1 : 0.72))
            .padding(.horizontal, 13)
            .frame(height: 32)
            .background(.white.opacity(isSelected ? 0.27 : isHovered ? 0.13 : 0.07), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Включается и выключается нажатием, таких может быть выбрано несколько.
struct CheckChip: View {
    let title: String
    @Binding var isOn: Bool

    init(_ title: String, _ isOn: Binding<Bool>) { (self.title, _isOn) = (title, isOn) }

    var body: some View { Chip(title: title, isSelected: isOn, symbol: isOn ? "checkmark" : "plus") { isOn.toggle() } }
}

/// Большая кнопка с картинкой: по ней видно, что получится.
struct Tile<Picture: View>: View {
    let title: String
    let detail: String?
    let isSelected: Bool
    let action: () -> Void
    @ViewBuilder var picture: Picture
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 7) {
                picture
                Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                if let detail {
                    Text(detail).font(.system(size: 11)).foregroundStyle(.white.opacity(0.65)).multilineTextAlignment(.center)
                        .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: detail == nil ? nil : .infinity)
            .background(.white.opacity(isSelected ? 0.17 : isHovered ? 0.10 : 0.05), in: .rect(cornerRadius: 14, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(isSelected ? 0.7 : 0.08), lineWidth: isSelected ? 2 : 1).allowsHitTesting(false) }
            .contentShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: false, vertical: true)
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([title, detail].compactMap(\.self).joined(separator: ", "))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// Один вариант из нескольких.
private struct Choices<Value: Hashable>: View {
    let title: String, values: [Value], name: (Value) -> String
    @Binding var selection: Value

    init(_ title: String, _ values: [Value], _ name: @escaping (Value) -> String, _ selection: Binding<Value>) {
        (self.title, self.values, self.name, _selection) = (title, values, name, selection)
    }

    var body: some View {
        Field(title) {
            Flow(spacing: 8) {
                ForEach(values, id: \.self) { value in Chip(title: name(value), isSelected: selection == value) { selection = value } }
            }
        }
    }
}

/// Готовые ступени вместо ползунка.
private struct StepField<Kind: Step>: View {
    let title: String
    @Binding var value: Double

    init(_ title: String, _ value: Binding<Double>, of kind: Kind.Type) { (self.title, _value) = (title, value) }

    var body: some View {
        Choices(title, Array(Kind.allCases), \.title, Binding(get: { Kind.nearest(to: value) }, set: { value = $0.value }))
    }
}

struct Field<Control: View>: View {
    let title: String
    let control: Control

    init(_ title: String, @ViewBuilder control: () -> Control) { (self.title, self.control) = (title, control()) }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.system(size: 14, weight: .medium))
            control
        }
    }
}

struct Line<Control: View>: View {
    let title: String
    let detail: String?
    let control: Control

    init(_ title: String, _ detail: String?, @ViewBuilder control: () -> Control) {
        (self.title, self.detail, self.control) = (title, detail, control())
    }

    var body: some View {
        HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .medium))
                if let detail { Text(detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.62)).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer()
            control
        }
    }
}

struct Switch: View {
    let title: String
    let detail: String?
    @Binding var isOn: Bool

    init(_ title: String, _ detail: String?, _ isOn: Binding<Bool>) { (self.title, self.detail, _isOn) = (title, detail, isOn) }

    var body: some View {
        Line(title, detail) { Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(.switch) }
    }
}
