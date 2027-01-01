import Observation
import SwiftUI
import WindowsEngine

// MARK: - Варианты

struct RGB: Codable, Hashable {
    var red, green, blue: Double

    var color: Color { Color(.sRGB, red: red, green: green, blue: blue) }

    init(_ red: Double, _ green: Double, _ blue: Double) { (self.red, self.green, self.blue) = (red, green, blue) }

    init(_ color: Color) {
        let value = NSColor(color).usingColorSpace(.sRGB) ?? .orange
        self.init(value.redComponent, value.greenComponent, value.blueComponent)
    }

    /// Какой текст читается на этом цвете: чёрный или белый.
    var prefersBlackText: Bool {
        func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue) > 0.18
    }
}

enum Accent: String, Codable, CaseIterable {
    case ember, amber, lime, mint, cyan, blue, violet, rose

    var rgb: RGB {
        switch self {
        case .ember: RGB(1.00, 0.46, 0.22)
        case .amber: RGB(1.00, 0.76, 0.24)
        case .lime: RGB(0.55, 0.86, 0.16)
        case .mint: RGB(0.30, 0.90, 0.68)
        case .cyan: RGB(0.25, 0.80, 0.96)
        case .blue: RGB(0.42, 0.62, 1.00)
        case .violet: RGB(0.70, 0.56, 1.00)
        case .rose: RGB(1.00, 0.47, 0.64)
        }
    }

    var title: String {
        switch self {
        case .ember: tr("Магма")
        case .amber: tr("Янтарь")
        case .lime: tr("Лайм")
        case .mint: tr("Мята")
        case .cyan: tr("Лёд")
        case .blue: tr("Сапфир")
        case .violet: tr("Аметист")
        case .rose: tr("Кварц")
        }
    }
}

enum Theme: String, Codable, CaseIterable {
    case basalt, oled, graphite, midnight, ocean, forest, plum, wine

    var title: String {
        switch self {
        case .basalt: tr("Базальт")
        case .oled: tr("Чёрный")
        case .graphite: tr("Графит")
        case .ocean: tr("Океан")
        case .wine: tr("Вино")
        case .midnight: tr("Полночь")
        case .plum: tr("Слива")
        case .forest: tr("Лес")
        }
    }

    var rgb: RGB {
        switch self {
        case .basalt: RGB(0.075, 0.082, 0.102)
        case .oled: RGB(0, 0, 0)
        case .graphite: RGB(0.150, 0.150, 0.160)
        case .ocean: RGB(0.020, 0.110, 0.150)
        case .wine: RGB(0.160, 0.040, 0.065)
        case .midnight: RGB(0.045, 0.070, 0.170)
        case .plum: RGB(0.120, 0.055, 0.150)
        case .forest: RGB(0.040, 0.110, 0.088)
        }
    }
}

enum BackdropStyle: String, Codable, CaseIterable {
    case art, wallpaper, gradient, plain

    var title: String {
        switch self {
        case .art: tr("Арт игры")
        case .wallpaper: tr("Своя картинка")
        case .gradient: tr("Градиент")
        case .plain: tr("Без фона")
        }
    }
}

enum EffectLevel: String, Codable, CaseIterable {
    case off, soft, vivid

    var title: String {
        switch self {
        case .off: tr("Без анимации")
        case .soft: tr("Мягкая")
        case .vivid: tr("Яркая")
        }
    }

    var strength: Double {
        switch self {
        case .off: 0
        case .soft: 0.5
        case .vivid: 1
        }
    }
}

enum CardShape: String, Codable, CaseIterable {
    case tall, wide
    var title: String { self == .tall ? tr("Обложки") : tr("Широкие") }
}

enum StartScreen: String, Codable, CaseIterable {
    case home, library, favorites

    var title: String {
        switch self {
        case .home: tr("Главная")
        case .library: tr("Все игры")
        case .favorites: tr("Избранное")
        }
    }

    var screen: Screen {
        switch self {
        case .home: .home
        case .library: .library(.all)
        case .favorites: .library(.favorites)
        }
    }
}

enum BannerChoice: String, Codable, CaseIterable {
    case last, mostPlayed, random, off

    var title: String {
        switch self {
        case .last: tr("Последняя игра")
        case .mostPlayed: tr("Больше всего часов")
        case .random: tr("Случайная")
        case .off: tr("Без картинки")
        }
    }
}

enum HomeSection: String, Codable, CaseIterable {
    case recent, favorites, mostPlayed, macUnplayed

    var title: String {
        switch self {
        case .recent: tr("История")
        case .favorites: tr("Избранное")
        case .mostPlayed: tr("Больше всего часов")
        case .macUnplayed: tr("Есть для Mac, но ты ещё не играл")
        }
    }
}

/// Готовые варианты вместо ползунков. Настройка хранит число, а показываем ближайший к нему вариант.
protocol Step: CaseIterable, Hashable {
    var value: Double { get }
    var title: String { get }
}

extension Step {
    static func nearest(to value: Double) -> Self {
        allCases.min { abs($0.value - value) < abs($1.value - value) }!
    }
}

enum CardSize: Step {
    case small, medium, large

    var value: Double {
        switch self {
        case .small: 138
        case .medium: 170
        case .large: 220
        }
    }

    var title: String {
        switch self {
        case .small: tr("Маленькие")
        case .medium: tr("Средние")
        case .large: tr("Большие")
        }
    }
}

enum Corners: Step {
    case sharp, soft, round

    var value: Double {
        switch self {
        case .sharp: 4
        case .soft: 14
        case .round: 26
        }
    }

    var title: String {
        switch self {
        case .sharp: tr("Строгие")
        case .soft: tr("Мягкие")
        case .round: tr("Круглые")
        }
    }
}

enum Density: Step {
    case tight, normal, loose

    var value: Double {
        switch self {
        case .tight: 12
        case .normal: 22
        case .loose: 34
        }
    }

    var title: String {
        switch self {
        case .tight: tr("Плотно")
        case .normal: tr("Обычно")
        case .loose: tr("Просторно")
        }
    }
}

enum Brightness: Step {
    case dark, normal, bright

    var value: Double {
        switch self {
        case .dark: 0.3
        case .normal: 0.55
        case .bright: 0.85
        }
    }

    var title: String {
        switch self {
        case .dark: tr("Тёмный")
        case .normal: tr("Обычный")
        case .bright: tr("Яркий")
        }
    }
}

enum PictureSize: String, Codable, CaseIterable {
    case full, balanced, fast

    var title: String {
        switch self {
        case .full: tr("Красиво")
        case .balanced: tr("Баланс")
        case .fast: tr("Быстро")
        }
    }

    /// Доля от размера экрана по каждой стороне.
    var scale: Double {
        switch self {
        case .full: 1
        case .balanced: 0.8
        case .fast: 0.67
        }
    }
}

struct SpeedProfile: Codable, Equatable {
    var size: PictureSize = .full
    /// 0 — без предела.
    var frameLimit = 0
    /// MetalFX дорисовывает картинку, если игра сама рисует меньше экрана.
    var upscales = false
}

// MARK: - Хранение

struct Settings: Codable, Equatable {
    var language: AppLanguage = .system
    var theme: Theme = .basalt
    var accent: Accent = .ember
    /// Свой цвет. Если задан, заменяет `accent`.
    var customAccent: RGB?
    /// На странице игры кнопки и подсветка берут цвет из её арта.
    var usesGameColors = true
    var backdrop: BackdropStyle = .art
    var backdropBrightness = 0.55
    var wallpaper: String?
    var blursWallpaper = false

    var effects: EffectLevel = .vivid
    var tilt = 13.0
    var glows = true
    var hasRim = true
    /// Радужный перелив на обложке под курсором. Готовые стили его не меняют: это дело вкуса.
    var hasRainbow = true
    var cardShape: CardShape = .tall
    var cardWidth = 170.0
    var cornerRadius = 14.0
    var spacing = 22.0
    var showsTitles = true
    var showsPlaytime = true
    var showsBadges = true
    var showsSize = true
    /// Выключено: оценку не показываем и требования из магазина не скачиваем.
    var showsSpeed = true

    var startScreen: StartScreen = .home
    var banner: BannerChoice = .last
    var homeSections = HomeSection.allCases
    var isSidebarCompact = false
    var showsCounts = true
    var hiddenFilters: Set<LibraryFilter> = []
    var folders: [Folder] = []
    /// Раздел «Папки» в меню слева и раскрыт ли он.
    var showsFolders = true
    var showsFolderList = true

    var sort: LibrarySort = .recent
    var hidesCoverless = false
    var favorites: Set<Int> = []
    var hiddenGames: Set<Int> = []

    /// Скорость для всех игр Windows и отдельные настройки для некоторых.
    var speed = SpeedProfile()
    var gameSpeed: [Int: SpeedProfile] = [:]
    var lightensSteam = true
    /// Перед тяжёлой игрой показывать, что занимает память.
    var checksMemory = true
    /// Прятать Basalt, пока идёт игра.
    var hidesWhilePlaying = true
    /// Раз в день спрашивать у GitHub, есть ли новая версия.
    var checksUpdates = true
    /// Журнал работы на этом Mac. Никуда не отправляется.
    var keepsJournal = true
    var basicDiagnostics = true
    var extendedDiagnostics = false
    var notifiesDownloads = true
    var showsFrameCounter = false
    var acceleratesOldMath = true
    /// Кадров не больше, чем показывает экран.
    var matchesScreen = true
    /// Игры, которым старый DirectX в один поток не подошёл.
    /// DirectX 9 в одном потоке: лёгким играм помогает, тяжёлые может замедлить, поэтому включает человек.
    var calmGames: Set<Int> = []
    var frameLimits: [Int: Int] = [:]
    var showsOverlay = false
    var launchArguments: [Int: String] = [:]
    var windowModes: [Int: WindowMode] = [:]
    /// Игры, для которых ускорение старых вычислений выключено вручную.
    var plainMathGames: Set<Int> = []
    /// Режим DirectX 12, выбранный вручную. Остальным играм он включается по требованиям из магазина.
    var directX12Games: [Int: Bool] = [:]

    /// Перелив, наклон, свечение и контур одной настройкой.
    var motion: EffectLevel {
        get { effects }
        set {
            effects = newValue
            (tilt, glows, hasRim) = switch newValue {
            case .off: (0, false, true)
            case .soft: (7, false, true)
            case .vivid: (13, true, true)
            }
        }
    }

    /// Картинка и предел кадров для игры выбираются отдельно: чего она не меняла, то берёт из общих настроек.
    func speed(of game: Int) -> SpeedProfile {
        var profile = gameSpeed[game] ?? speed
        profile.frameLimit = frameLimit(of: game) ?? speed.frameLimit
        return profile
    }

    /// Свой предел кадров игры. 0: сколько показывает экран, даже если в общих настройках выбрано другое.
    func frameLimit(of game: Int) -> Int? { frameLimits[game] }

    /// До 0.1.22 предел («Тихий режим») хранился вместе с картинкой. Переносим его один раз, чтобы у игр ничего не поменялось.
    private mutating func moveFrameLimits() {
        for (game, profile) in gameSpeed {
            if profile.frameLimit > 0 || speed.frameLimit > 0 { frameLimits[game] = profile.frameLimit }
            gameSpeed[game]?.frameLimit = 0
        }
    }

    static func hasLanguage(_ data: Data) -> Bool {
        ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["language"] != nil
    }

    /// Накладывает сохранённое на значения по умолчанию, чтобы новые настройки не сбрасывали старые.
    static func decode(_ data: Data) -> Settings? {
        guard let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let base = try? JSONEncoder().encode(Settings()),
              var merged = try? JSONSerialization.jsonObject(with: base) as? [String: Any] else { return nil }
        // Mac и Windows были разделами меню, а стали кнопками над списком.
        let filters = (saved["hiddenFilters"] as? [String])?.filter { LibraryFilter(rawValue: $0) != nil }
        for (key, stored) in saved {
            let value = key == "hiddenFilters" ? filters ?? stored : stored
            // Одно испорченное значение не должно стереть остальные.
            var attempt = merged
            attempt[key] = value
            if let data = try? JSONSerialization.data(withJSONObject: attempt),
               (try? JSONDecoder().decode(Settings.self, from: data)) != nil { merged = attempt }
        }
        guard var settings = (try? JSONSerialization.data(withJSONObject: merged)).flatMap({ try? JSONDecoder().decode(Settings.self, from: $0) }) else { return nil }
        if saved["frameLimits"] == nil { settings.moveFrameLimits() }
        return settings
    }
}

enum Preset: String, CaseIterable {
    case magma, neon, glass, night, sunset, woods, gold, minimal

    var title: String {
        switch self {
        case .magma: tr("Магма")
        case .neon: tr("Неон")
        case .glass: tr("Лёд")
        case .minimal: tr("Минимум")
        case .night: tr("Ночь")
        case .sunset: tr("Закат")
        case .woods: tr("Лес")
        case .gold: tr("Золото")
        }
    }

    /// Меняет только внешний вид: избранное, скрытые игры и разделы остаются.
    func apply(to s: inout Settings) {
        s.customAccent = nil
        (s.backdropBrightness, s.backdrop, s.usesGameColors) = (Brightness.normal.value, .art, true)
        s.cornerRadius = Corners.soft.value
        s.motion = .vivid
        switch self {
        case .magma: (s.theme, s.accent) = (.basalt, .ember)
        case .neon:
            (s.theme, s.accent) = (.oled, .lime)
            (s.cornerRadius, s.backdropBrightness) = (Corners.sharp.value, Brightness.dark.value)
        case .glass:
            (s.theme, s.accent, s.motion) = (.midnight, .cyan, .soft)
            (s.cornerRadius, s.backdropBrightness) = (Corners.round.value, Brightness.bright.value)
        case .night: (s.theme, s.accent, s.backdrop, s.motion) = (.plum, .violet, .gradient, .soft)
        case .sunset: (s.theme, s.accent, s.backdrop, s.cornerRadius) = (.wine, .rose, .gradient, Corners.round.value)
        case .woods: (s.theme, s.accent, s.backdrop, s.motion) = (.forest, .mint, .gradient, .soft)
        case .gold: (s.theme, s.accent, s.backdrop) = (.oled, .amber, .gradient)
        case .minimal: (s.theme, s.accent, s.motion, s.backdrop, s.usesGameColors) = (.graphite, .blue, .off, .plain, false)
        }
    }

    /// Случайный вид для кнопки «Удиви меня». Свою картинку в фоне не трогает.
    static func surprise(_ s: inout Settings) {
        let old = (s.theme, s.accent)
        s.customAccent = nil
        s.theme = Theme.allCases.filter { $0 != old.0 }.randomElement()!
        s.accent = Accent.allCases.filter { $0 != old.1 }.randomElement()!
        s.cornerRadius = Corners.allCases.randomElement()!.value
        s.motion = [.soft, .vivid].randomElement()!
        if s.backdrop != .wallpaper { s.backdrop = [.art, .gradient].randomElement()! }
    }

    var sample: Settings {
        var settings = Settings()
        apply(to: &settings)
        return settings
    }
}

@MainActor @Observable @dynamicMemberLookup
final class Preferences {
    var values: Settings {
        didSet {
            guard values != oldValue, let data = try? JSONEncoder().encode(values) else { return }
            defaults.set(data, forKey: Self.key)
            if values.language != oldValue.language { applyLanguage() }
        }
    }
    private(set) var isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    private let defaults: UserDefaults
    private static let key = "settings"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        values = defaults.data(forKey: Self.key).flatMap(Settings.decode) ?? Self.fromFirstVersion(defaults)
        // До появления переводов интерфейс был только русским: у тех, кто им пользовался, он таким и останется.
        if let data = defaults.data(forKey: Self.key), !Settings.hasLanguage(data) { values.language = .russian }
        Translator.shared.use(values.language)
        NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled }
        }
    }

    subscript<Value>(dynamicMember path: WritableKeyPath<Settings, Value>) -> Value {
        get { values[keyPath: path] }
        set { values[keyPath: path] = newValue }
    }

    private func applyLanguage() {
        Translator.shared.use(values.language)
        saveMenuLanguage()
    }

    /// Меню macOS берёт язык отсюда один раз, при запуске приложения.
    func saveMenuLanguage() {
        if let code = values.language.code { defaults.set([code], forKey: "AppleLanguages") } else { defaults.removeObject(forKey: "AppleLanguages") }
    }

    var accentRGB: RGB { values.customAccent ?? values.accent.rgb }
    var accentColor: Color { accentRGB.color }

    var holo: HoloStyle { HoloStyle(settings: values, isPaused: isLowPower) }

    /// Игру удалили начисто: её настроек больше не помним. Избранное, папки и скрытие оставляем, они про библиотеку.
    func forget(_ game: Int) {
        (values.gameSpeed[game], values.frameLimits[game], values.launchArguments[game], values.windowModes[game], values.directX12Games[game]) = (nil, nil, nil, nil, nil)
        values.calmGames.remove(game)
        values.plainMathGames.remove(game)
    }

    /// Возвращает вид к исходному. Избранное и скрытые игры не трогает.
    func reset() {
        var fresh = Settings()
        (fresh.favorites, fresh.hiddenGames, fresh.plainMathGames, fresh.gameSpeed, fresh.directX12Games, fresh.language, fresh.keepsJournal, fresh.checksUpdates, fresh.folders) = (values.favorites, values.hiddenGames, values.plainMathGames, values.gameSpeed, values.directX12Games, values.language, values.keepsJournal, values.checksUpdates, values.folders)
        (fresh.basicDiagnostics, fresh.extendedDiagnostics) = (values.basicDiagnostics, values.extendedDiagnostics)
        (fresh.calmGames, fresh.frameLimits, fresh.launchArguments, fresh.showsOverlay, fresh.hidesWhilePlaying, fresh.lightensSteam) = (values.calmGames, values.frameLimits, values.launchArguments, values.showsOverlay, values.hidesWhilePlaying, values.lightensSteam)
        (fresh.matchesScreen, fresh.windowModes, fresh.checksMemory) = (values.matchesScreen, values.windowModes, values.checksMemory)
        removeWallpaper()
        values = fresh
    }

    func toggleFavorite(_ id: Int) {
        if values.favorites.remove(id) == nil { values.favorites.insert(id) }
    }

    // MARK: Обои

    private static let folder = EngineHome.standard

    var wallpaperURL: URL? { values.wallpaper.map { Self.folder.appending(path: $0) } }

    /// Копирует картинку к себе, чтобы фон не пропал, если исходный файл удалят.
    func setWallpaper(from source: URL) throws {
        try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        let name = "wallpaper-\(UUID().uuidString).\(source.pathExtension)"
        try FileManager.default.copyItem(at: source, to: Self.folder.appending(path: name))
        removeWallpaper()
        values.wallpaper = name
        values.backdrop = .wallpaper
    }

    private func removeWallpaper() {
        if let url = wallpaperURL { try? FileManager.default.removeItem(at: url) }
        values.wallpaper = nil
    }

    /// Первая версия хранила каждую настройку отдельным ключом.
    private static func fromFirstVersion(_ defaults: UserDefaults) -> Settings {
        var s = Settings()
        if let accent = defaults.string(forKey: "accent").flatMap(Accent.init) { s.accent = accent }
        if let effects = defaults.string(forKey: "effects").flatMap(EffectLevel.init) { s.effects = effects }
        if let width = defaults.object(forKey: "cardWidth") as? Double { s.cardWidth = min(max(width, 130), 240) }
        if let titles = defaults.object(forKey: "showsTitles") as? Bool { s.showsTitles = titles }
        if defaults.object(forKey: "liveBackdrop") as? Bool == false { s.backdrop = .plain }
        if defaults.bool(forKey: "opensLibrary") { s.startScreen = .library }
        if let sort = defaults.string(forKey: "librarySort").flatMap(LibrarySort.init) { s.sort = sort }
        s.hiddenGames = Set(defaults.array(forKey: "hiddenGames") as? [Int] ?? [])
        return s
    }
}
