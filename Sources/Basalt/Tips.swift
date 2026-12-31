import Foundation
import Observation
import SwiftUI
import WindowsEngine

/// Готовые параметры запуска. Общие для движка игры лежат в Basalt, а для отдельных игр есть проверенный список на нашей странице
/// GitHub. Оттуда приходят только данные: каждый параметр проходит `LaunchArguments.isSafe`, и включает его человек.
@MainActor @Observable
final class Tips {
    struct Tip: Identifiable, Equatable {
        let arguments: String, title: String
        var id: String { arguments }
    }

    private struct List: Decodable {
        struct Entry: Decodable { let arguments: String, en: String, ru: String?, de: String? }
        let version: Int, games: [String: [Entry]]
    }

    static let shared = Tips()
    static let source = URL(string: "https://raw.githubusercontent.com/apathywoke/Basalt/main/tips.json")!
    private var games: [String: [List.Entry]] = [:]
    @ObservationIgnored private var version = 0
    @ObservationIgnored private let file: URL
    @ObservationIgnored var fetch: (URL) async throws -> Data = { url in
        let (data, answer) = try await URLSession(configuration: .ephemeral).data(from: url)
        guard (answer as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }

    init(file: URL = EngineHome.standard.appending(path: "tips.json"), bundled: URL? = Bundle.main.url(forResource: "tips", withExtension: "json")) {
        self.file = file
        // При равных номерах важнее скачанный.
        let lists = [file, bundled].compactMap(\.self).compactMap { try? Self.read(Data(contentsOf: $0)) }
        if let newest = lists.max(by: { $0.version < $1.version }) {
            version = newest.version
            games = (lists.first { $0.version == newest.version } ?? newest).games
        }
    }

    private static func read(_ data: Data) throws -> List {
        guard data.count < 300_000 else { throw CocoaError(.fileReadTooLarge) }
        return try JSONDecoder().decode(List.self, from: data)
    }

    /// Раз в сутки вместе с проверкой обновлений. Какая игра открыта, никуда не сообщаем: скачивается весь список.
    func refresh(now: Date = Date()) async {
        let changed = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        if let changed, now.timeIntervalSince(changed) < 86_400 { return }
        do {
            let data = try await fetch(Self.source), list = try Self.read(data)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
            guard list.version >= version else { return }
            (games, version) = (list.games, list.version)
        } catch { Journal.shared.note("подсказки", "список не обновился: \(Journal.describe(error))") }
    }

    func tips(for id: Int, kind: GameKind?) -> [Tip] {
        let language = Translator.shared.language
        let own = (games["\(id)"] ?? []).filter { LaunchArguments.isSafe($0.arguments) }.map { entry in
            Tip(arguments: entry.arguments, title: String((language == .russian ? entry.ru : language == .german ? entry.de : nil) ?? entry.en).prefix(60).description)
        }
        return own + Self.common(kind).filter { tip in !own.contains { $0.arguments == tip.arguments } }
    }

    private static func common(_ kind: GameKind?) -> [Tip] {
        let (width, height) = GameOptions.smallerSize
        return switch kind {
        case .unity: [Tip(arguments: "-screen-fullscreen 0", title: tr("В окне")), Tip(arguments: "-screen-width \(width) -screen-height \(height)", title: tr("Картинка поменьше, кадров больше"))]
        case .source: [Tip(arguments: "-novid", title: tr("Без заставки")), Tip(arguments: "-windowed", title: tr("В окне")), Tip(arguments: "-w \(width) -h \(height)", title: tr("Картинка поменьше, кадров больше"))]
        case .goldSource: [Tip(arguments: "-novid", title: tr("Без заставки")), Tip(arguments: "-windowed", title: tr("В окне")), Tip(arguments: "-w \(width) -h \(height)", title: tr("Картинка поменьше, кадров больше"))]
        case .unreal: [Tip(arguments: "-dx11", title: tr("Через DirectX 11")), Tip(arguments: "-windowed", title: tr("В окне")), Tip(arguments: "-ResX=\(width) -ResY=\(height)", title: tr("Картинка поменьше, кадров больше"))]
        case nil: []
        }
    }
}

/// Параметры запуска в настройках игры. Свёрнуты: большинству они не нужны.
struct LaunchField: View {
    let id: Int
    @Environment(EngineStore.self) private var engine
    @Environment(Preferences.self) private var preferences
    @State private var isOpen = false

    var body: some View {
        let text = Binding(get: { preferences.launchArguments[id] ?? "" }, set: { preferences.launchArguments[id] = $0.isEmpty ? nil : String($0.prefix(300)) })
        VStack(alignment: .leading, spacing: 10) {
            Button { withAnimation(.easeOut(duration: 0.2)) { isOpen.toggle() } } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).rotationEffect(.degrees(isOpen ? 90 : 0))
                    Text(tr("Параметры запуска")).font(.system(size: 14, weight: .medium))
                    if !isOpen, !text.wrappedValue.isEmpty { Text(text.wrappedValue).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).lineLimit(1) }
                }
                .frame(height: 26).contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityValue(isOpen ? tr("Открыто") : tr("Закрыто"))
            if isOpen {
                TextField(tr("Например, -windowed"), text: text)
                    .textFieldStyle(.plain).font(.system(size: 13, design: .monospaced)).autocorrectionDisabled()
                    .padding(.horizontal, 12).frame(height: 36).background(.white.opacity(0.08), in: .rect(cornerRadius: 10, style: .continuous))
                let tips = Tips.shared.tips(for: id, kind: engine.kind(of: id))
                if tips.isEmpty {
                    Text(tr("Для этой игры проверенных подсказок пока нет.")).font(.system(size: 12)).foregroundStyle(.white.opacity(0.62))
                } else {
                    Flow(spacing: 8) {
                        ForEach(tips) { tip in
                            CheckChip(tip.title, Binding(get: { LaunchArguments.contains(tip.arguments, in: text.wrappedValue) }, set: { _ in text.wrappedValue = LaunchArguments.toggle(tip.arguments, in: text.wrappedValue) }))
                                .help(tip.arguments)
                        }
                    }
                }
            }
        }
        // Уже что-то вписано: показываем сразу.
        .onAppear { isOpen = !text.wrappedValue.isEmpty }
    }
}
