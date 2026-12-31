import Observation
import SteamLibrary
import SwiftUI
import WindowsEngine

/// Загрузки игр. Считает их одно место на весь Basalt, поэтому в меню, на обложке и на странице игры всегда одна и та же цифра.
@MainActor @Observable
final class Loads {
    static let shared = Loads()

    enum Stage: Equatable { case preparing, downloading, installing, queued, paused, done }

    struct Item: Identifiable, Equatable {
        let id: Int
        let place: GameCopy.Place
        var stage: Stage
        var received: Int64 = 0
        var total: Int64 = 0
        /// Байт в секунду, в среднем за последние секунды.
        var speed: Double?
        /// Загрузка идёт, но ничего не приходит: Steam ждёт свой сервер.
        var isStarving = false

        /// `nil`, пока Steam не назвал размер.
        var part: Double? { total > 0 ? min(Double(received) / Double(total), 1) : nil }
        var isMoving: Bool { stage == .preparing || stage == .downloading || stage == .installing }
    }

    /// Сначала то, что качается сейчас, потом очередь и остановленное.
    private(set) var items: [Item] = []

    private struct Trace {
        var meter = LoadMeter()
        let born: Int
        /// Последнее число от Steam и диск в тот же миг. До следующего ведём по диску.
        var anchor: (heard: Int64, received: Int64, written: Int64, at: Date)?
        /// Сколько скачанного приходится на байт готовых файлов: игры сжаты по-разному, и даже внутри одной игры неровно.
        var density: Double?
        var notedAt: Date?
        var grown: (bytes: Int64, at: Date)?
        /// С какого времени Steam ничего не говорит об этой игре.
        var lostAt: Date?
        var doneAt: Date?
    }

    @ObservationIgnored private var traces: [Int: Trace] = [:]
    @ObservationIgnored private var births = 0
    /// Запись Steam бывает не прочитать, пока он её обновляет. Пропавшую на миг загрузку не прячем.
    private static let patience: TimeInterval = 12
    /// Сколько показываем «Готово».
    private static let farewell: TimeInterval = 6
    /// Сколько терпеть тишину, прежде чем сказать о ней.
    private static let silence: TimeInterval = 12

    /// О чём попросили Steam и он ещё не ответил. `true`: продолжить.
    private(set) var asked: Bool?
    @ObservationIgnored private var askedAt = Date.distantPast

    func ask(_ isOn: Bool, now: Date = Date()) { (asked, askedAt) = (isOn, now) }

    var isMoving: Bool { items.contains(where: \.isMoving) }
    func item(_ id: Int) -> Item? { items.first { $0.id == id } }

    /// Возвращает игры, которые только что докачались.
    @discardableResult
    func update(mac: [Int: SteamDownload], windows: [Int: SteamDownload], macReady: Set<Int> = [], windowsReady: Set<Int> = [], now: Date = Date()) -> Set<Int> {
        var finished: Set<Int> = [], new: [Item] = []
        for (place, found) in [(GameCopy.Place.mac, mac), (.windows, windows)] {
            let isBusy = found.values.contains { $0.stage != .stopped }
            for (id, load) in found where !new.contains(where: { $0.id == id }) {
                var item = item(id).flatMap { $0.stage == .done || $0.place != place ? nil : $0 } ?? Item(id: id, place: place, stage: .preparing)
                // Размер сменился: Steam пересчитал загрузку, и старая доля больше ничего не значит. Пустой размер значит лишь, что он ещё не назван.
                if load.total > 0, item.total != load.total {
                    // Общие библиотеки прибавляются к размеру уже по ходу дела. Это та же загрузка, и доля остаётся.
                    let isSame = item.total > 0 && abs(Double(load.total) / Double(item.total) - 1) < 0.2
                    (item.received, item.total) = (isSame ? Int64((item.part ?? 0) * Double(load.total)) : 0, load.total)
                    traces[id]?.meter = LoadMeter()
                }
                item.stage = switch load.stage {
                case .preparing: .preparing
                case .downloading: .downloading
                case .installing: .installing
                case .stopped: isBusy || load.isQueued ? .queued : .paused
                }
                var trace = traces[id] ?? newTrace()
                // Назад не идём: Steam иногда на миг сообщает меньше, чем было.
                item.received = max(item.received, load.received, Self.estimate(load, &trace, now))
                // Тишину слушаем по самому диску, а не по показанной цифре: та может и постоять.
                if item.stage != .downloading || load.written == nil { trace.grown = nil } else if let written = load.written, trace.grown.map({ written > $0.bytes }) ?? true { trace.grown = (written, now) }
                item.isStarving = trace.grown.map { now.timeIntervalSince($0.at) >= Self.silence } ?? false
                if item.stage == .downloading, trace.notedAt.map({ now.timeIntervalSince($0) >= 30 }) ?? true {
                    trace.notedAt = now
                    Journal.shared.note("загрузка", "\(id): от Steam \(load.received / 1_000_000) МБ, на диске \(load.written.map { "\($0 / 1_000_000)" } ?? "?") из \(load.stageTotal / 1_000_000) МБ, показано \(item.percentText ?? "?")")
                }
                (trace.lostAt, trace.doneAt) = (nil, nil)
                if item.stage == .downloading { item.speed = trace.meter.add(item.received, at: now) } else {
                    trace.meter = LoadMeter()
                    item.speed = nil
                }
                traces[id] = trace
                new.append(item)
            }
        }
        for var item in items where !new.contains(where: { $0.id == item.id }) {
            guard var trace = traces[item.id] else { continue }
            if (item.place == .mac ? macReady : windowsReady).contains(item.id) {
                if trace.doneAt == nil {
                    trace.doneAt = now
                    finished.insert(item.id)
                }
                (item.stage, item.received, item.speed) = (.done, item.total, nil)
            } else if trace.lostAt == nil { trace.lostAt = now }
            traces[item.id] = trace
            let isOver = trace.doneAt.map { now.timeIntervalSince($0) >= Self.farewell } ?? trace.lostAt.map { now.timeIntervalSince($0) >= Self.patience } ?? false
            if isOver { traces[item.id] = nil } else { new.append(item) }
        }
        func rank(_ item: Item) -> (Int, Int) { (item.stage == .done ? 1 : item.isMoving ? 0 : item.stage == .queued ? 2 : 3, traces[item.id]?.born ?? 0) }
        new.sort { rank($0) < rank($1) }
        if new != items { items = new }
        // Steam ответил или молчит слишком долго: кнопка снова обычная.
        if let asked, now.timeIntervalSince(askedAt) > 40 || !new.contains(where: { $0.place == .windows && $0.isMoving != asked && $0.stage != .queued && $0.stage != .done }) { self.asked = nil }
        return finished
    }

    /// Сколько скачано сейчас. Раз в минуту число называет Steam, между этими сверками растём вместе с файлами на диске.
    /// Последний процент оставляем самому Steam: только он знает, что всё готово.
    private static func estimate(_ load: SteamDownload, _ trace: inout Trace, _ now: Date) -> Int64 {
        guard load.stage == .downloading, load.stageTotal > 0 else {
            trace.anchor = nil
            return 0
        }
        let written = load.written ?? 0
        if let old = trace.anchor {
            if old.heard != load.received {
                let grown = written - old.written
                if grown > 20_000_000 { trace.density = min(max(Double(load.received - old.received) / Double(grown), 0.05), 1.1) }
                trace.anchor = (load.received, load.received, written, now)
            }
        } else {
            // Basalt открыли посреди загрузки: последнее число могло быть почти минуту назад. А если оно совсем старое, гадать не станем.
            let late = load.heard.map { max(now.timeIntervalSince($0), 0) }.flatMap { $0 <= 75 ? $0 : nil } ?? 0
            trace.anchor = (load.received, load.received + Int64(load.rate * late), written, now)
        }
        guard let anchor = trace.anchor else { return 0 }
        // Быстрее, чем шло в последнюю минуту, загрузка вряд ли пойдёт: плотно сжатые файлы не должны унести проценты вперёд.
        let limit = load.rate > 0 ? load.rate * now.timeIntervalSince(anchor.at) * 1.15 : .infinity
        let density = trace.density ?? Double(load.total) / Double(load.stageTotal)
        let grown = load.written == nil ? (limit.isFinite ? limit / 1.15 : 0) : min(Double(max(written - anchor.written, 0)) * density, limit)
        return Int64(min(Double(anchor.received) + grown, Double(load.total) * 0.99))
    }

    private func newTrace() -> Trace {
        births += 1
        return Trace(born: births)
    }

    #if DEBUG
    func preview(_ items: [Item], asked: Bool? = nil) { (self.items, traces, self.asked) = (items, [:], asked) }
    #endif
}

/// Скорость загрузки игры. Steam сообщает о ней порциями, поэтому окно длинное, а новое значение подмешивается понемногу.
struct LoadMeter {
    private var samples: [(time: Date, bytes: Int64)] = []
    private var smooth: Double?
    static let window: TimeInterval = 20

    /// `nil`, пока судить рано: первые секунды показали бы случайное число.
    mutating func add(_ bytes: Int64, at now: Date) -> Double? {
        // Mac спал: время сна в скорость не входит.
        if let last = samples.last, now.timeIntervalSince(last.time) > 30 { self = LoadMeter() }
        samples.append((now, bytes))
        while samples.count > 2, now.timeIntervalSince(samples[1].time) >= Self.window { samples.removeFirst() }
        guard let first = samples.first, now.timeIntervalSince(first.time) >= 5 else { return smooth }
        let fresh = Double(bytes - first.bytes) / now.timeIntervalSince(first.time)
        let passed = samples.count > 1 ? now.timeIntervalSince(samples[samples.count - 2].time) : 1
        smooth = smooth.map { $0 + (fresh - $0) * min(passed / 6, 1) } ?? fresh
        return smooth
    }
}

extension Loads.Item {
    /// Пока ничего не пришло, «0%» ни о чём не говорит.
    var percentText: String? { received > 0 ? part.map { "\(Int($0 * 100))%" } : nil }

    /// Для обложки и кнопки: число, а там, где оно выглядело бы странно, слово.
    var badgeText: String {
        switch stage {
        case .downloading, .paused: percentText ?? stageText
        case .queued, .preparing, .installing, .done: stageText
        }
    }

    /// «около 8 мин». Точные секунды только прыгали бы.
    var timeText: String? {
        guard stage == .downloading, !isStarving, let speed, speed > 20_000 else { return nil }
        let minutes = Double(max(total - received, 0)) / speed / 60
        if minutes < 1 { return tr("меньше минуты") }
        if minutes < 60 { return tr("около \(Int(minutes.rounded())) мин") }
        let tens = Int((minutes / 10).rounded()) * 10
        return tens % 60 == 0 ? tr("около \(tens / 60) ч") : tr("около \(tens / 60) ч \(tens % 60) мин")
    }

    var stageText: String {
        switch stage {
        case .preparing: tr("Готовится")
        case .downloading: tr("Скачивается")
        case .installing: tr("Устанавливается")
        case .queued: tr("В очереди")
        case .paused: tr("На паузе")
        case .done: tr("Готово")
        }
    }

    /// Короткая строка для меню.
    func shortText(others: Int) -> String {
        switch stage {
        case .downloading: [percentText ?? stageText, isStarving ? tr("ждёт сервер") : others > 0 ? tr("ещё \(others)") : timeText].compactMap(\.self).joined(separator: " · ")
        case .paused, .queued: [percentText, stageText.lowercased()].compactMap(\.self).joined(separator: " · ")
        case .preparing, .installing, .done: stageText
        }
    }

    /// «1,2 ГБ из 4,1 ГБ · 6,5 МБ/с · около 8 мин».
    var longText: String {
        // Ещё не начинала: «0 из 104 МБ» ничего не добавляет.
        let size = total == 0 ? nil : received == 0 ? total.shortSizeText : DownloadProgress(received: received, total: total).sizeText
        switch stage {
        case .downloading where isStarving: return [size, tr("Steam ждёт ответа сервера")].compactMap(\.self).joined(separator: " · ")
        case .downloading: return [size, DownloadProgress(received: received, total: total, speed: speed.flatMap { $0 > 20_000 ? $0 : nil }).speedText, timeText].compactMap(\.self).joined(separator: " · ")
        case .paused, .queued: return [stageText, size].compactMap(\.self).joined(separator: " · ")
        case .preparing: return tr("Steam готовит место и считает размер")
        case .installing: return tr("Скачана, Steam раскладывает файлы")
        case .done: return tr("Игра скачалась, можно играть")
        }
    }
}

// MARK: - Меню

/// Живая строка над «Магазинами»: что качается и сколько осталось. Нажатие открывает «Скачанные».
struct LoadCard: View {
    @Environment(LibraryStore.self) private var store
    @Environment(EngineStore.self) private var engine
    @Environment(Preferences.self) private var preferences
    @Environment(Navigator.self) private var navigator
    @State private var isHovered = false

    /// Остановленная загрузка при закрытом Steam сама не продолжится: в меню ей делать нечего, она видна в «Скачанных».
    private var shown: [Loads.Item] {
        Loads.shared.items.filter { item in
            (item.stage != .paused || item.place == .mac || engine.steam.isRunning) && !preferences.hiddenGames.contains(item.id) && store.games.contains { $0.id == item.id }
        }
    }

    var body: some View {
        let items = shown
        ZStack {
            if let item = items.first, let game = store.games.first(where: { $0.id == item.id }) {
                let others = items.count { $0.stage != .done && $0.id != item.id }
                Button { navigator.show(.library(.downloaded)) } label: { content(item, game, others) }
                    .buttonStyle(.plain)
                    .help("\(game.name): \(item.longText)")
                    .accessibilityLabel("\(game.name), \(item.shortText(others: others))")
                    // Отдельно от карточки: кнопка внутри кнопки не нажимается.
                    .overlay(alignment: .trailing) {
                        if !preferences.isSidebarCompact, isHovered || Loads.shared.asked != nil { LoadSwitch(item: item, isRound: true).padding(.trailing, 9) }
                    }
                    .onHover { isHovered = $0 }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.smooth(duration: 0.35), value: items.first?.id)
    }

    @ViewBuilder private func content(_ item: Loads.Item, _ game: Game, _ others: Int) -> some View {
        let color = item.isMoving || item.stage == .done ? preferences.accentColor : Color(white: 0.55)
        if preferences.isSidebarCompact {
            cover(game, 26).padding(6)
                .overlay {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(.white.opacity(0.16), lineWidth: 2.5)
                    RoundedRectangle(cornerRadius: 9, style: .continuous).trim(from: 0, to: item.part ?? 0).stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                }
                .frame(maxWidth: .infinity).padding(.vertical, 4).contentShape(.rect)
        } else {
            HStack(spacing: 11) {
                cover(game, 32)
                VStack(alignment: .leading, spacing: 5) {
                    Text(game.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    ProgressTrack(part: item.stage == .preparing && item.part == nil ? nil : item.part ?? 0, color: color, height: 5).animation(.linear(duration: 1.8), value: item.part)
                    Text(item.shortText(others: others)).font(.system(size: 11)).monospacedDigit().foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, isHovered && LoadSwitch.isUseful(item) ? 36 : 0)
            }
            .padding(9)
            .background(.white.opacity(isHovered ? 0.14 : 0.09), in: .rect(cornerRadius: 11, style: .continuous))
            .contentShape(.rect)
        }
    }

    private func cover(_ game: Game, _ width: CGFloat) -> some View {
        Artwork(url: game.cover, pixels: 120) { Color(white: 0.22) }.frame(width: width, height: width * 1.5).clipShape(.rect(cornerRadius: 5, style: .continuous))
    }
}

/// «Пауза» или «Продолжить». Steam для Mac таких просьб не принимает, там остаётся его окно.
struct LoadSwitch: View {
    let item: Loads.Item
    /// Только значок: для карточки в меню и страницы игры.
    var isRound = false
    var size: CGFloat = 28
    @Environment(EngineStore.self) private var engine

    static func isUseful(_ item: Loads.Item) -> Bool { item.place == .windows && [.preparing, .downloading, .paused].contains(item.stage) }

    var body: some View {
        if Self.isUseful(item) {
            let isOn = item.stage == .paused, isWaiting = Loads.shared.asked != nil, title = isOn ? tr("Продолжить") : tr("Пауза")
            Button { engine.enableDownloads(isOn) } label: {
                if isRound {
                    ZStack {
                        if isWaiting { ProgressView().controlSize(.small) } else { Image(systemName: isOn ? "play.fill" : "pause.fill").font(.system(size: size * 0.42, weight: .bold)) }
                    }
                    .frame(width: size, height: size).background(.white.opacity(0.16), in: .circle).contentShape(.circle)
                } else {
                    Label(title, systemImage: isOn ? "play.fill" : "pause.fill")
                }
            }
            .modifier(SwitchLook(isRound: isRound))
            .disabled(isWaiting || engine.isPlaying).help(engine.isPlaying ? tr("После игры загрузку можно продолжить") : title).accessibilityLabel(title)
        }
    }

    private struct SwitchLook: ViewModifier {
        let isRound: Bool
        func body(content: Content) -> some View {
            if isRound { content.buttonStyle(.plain) } else { content.buttonStyle(QuietButton(height: 32)) }
        }
    }
}

// MARK: - Страница

/// Загрузка на странице «Скачанные».
struct LoadRow: View {
    let item: Loads.Item
    let game: Game
    /// Первая в списке большая, остальные строками.
    let isMain: Bool
    @Environment(EngineStore.self) private var engine
    @Environment(LibraryStore.self) private var store
    @Environment(Preferences.self) private var preferences
    @Environment(Navigator.self) private var navigator

    private var note: String {
        if item.place == .windows, item.stage == .paused {
            if engine.isPlaying { return tr("После игры загрузку можно продолжить") }
            if Loads.shared.asked == true { return tr("Продолжаю загрузку") }
        }
        if Loads.shared.asked == false, item.isMoving, item.place == .windows { return tr("Ставлю на паузу") }
        return item.longText
    }

    var body: some View {
        HStack(spacing: isMain ? 18 : 14) {
            Button { navigator.open(game) } label: {
                Artwork(url: game.cover, pixels: isMain ? 320 : 120) { Color(white: 0.22) }.frame(width: isMain ? 80 : 32, height: isMain ? 120 : 48)
                    .clipShape(.rect(cornerRadius: isMain ? 10 : 5, style: .continuous)).contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityLabel(tr("Открыть \(game.name)"))
            VStack(alignment: .leading, spacing: isMain ? 9 : 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(game.name).font(.system(size: isMain ? 18 : 14, weight: .semibold)).lineLimit(1)
                    Spacer()
                    if ![.installing, .done].contains(item.stage), let percent = item.percentText { Text(percent).font(.system(size: isMain ? 22 : 14, weight: .bold)).monospacedDigit() }
                }
                if isMain {
                    ProgressTrack(part: item.stage == .preparing && item.part == nil ? nil : item.part ?? 0, color: item.isMoving || item.stage == .done ? preferences.accentColor : Color(white: 0.55))
                        .animation(.linear(duration: 1.8), value: item.part)
                }
                Text(note)
                    .font(.system(size: 13)).monospacedDigit().foregroundStyle(.white.opacity(0.72)).lineLimit(1)
                if isMain, item.stage != .done {
                    HStack(spacing: 10) {
                        LoadSwitch(item: item)
                        Button(tr("Показать в Steam")) { store.showLoads(item.place, engine) }.buttonStyle(QuietButton(height: 32))
                    }
                    .padding(.top, 2)
                }
            }
        }
        .padding(isMain ? 18 : 12)
        .frame(maxWidth: 860, alignment: .leading)
        .background(.black.opacity(0.32), in: .rect(cornerRadius: 16, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.08)).allowsHitTesting(false) }
        .accessibilityElement(children: .contain)
    }
}
