import SteamLibrary
import SwiftUI

/// Настройки одной игры. Показываем только то, что на неё действительно действует.
struct GameOptions: View {
    let game: Game
    @Environment(Preferences.self) private var preferences
    @Environment(EngineStore.self) private var engine
    @Environment(Navigator.self) private var navigator

    private var usesDirectX12: Bool { engine.usesDirectX12(game, preferences.values) }
    private var isUnity: Bool { engine.unityGames.contains(game.id) }

    var body: some View {
        Dialog(width: 520, close: { navigator.options = nil }) {
            VStack(alignment: .leading, spacing: 4) {
                Text(tr("Настройки игры")).font(.system(size: 20, weight: .bold)).accessibilityAddTraits(.isHeader)
                Text(game.name).font(.system(size: 13)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
            }
            speed.padding(.top, 6)
            Divider().padding(.vertical, 6)
            trouble
            Line(tr("Не помогло?"), tr("Собери отчёт об этой игре")) {
                Button(tr("Сообщить о проблеме")) {
                    navigator.options = nil
                    navigator.report = ReportDraft(game: game)
                }
                .buttonStyle(QuietButton())
            }
            HStack {
                Text(tr("Подействует при следующем запуске.")).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                Spacer()
                Button(tr("Готово")) { navigator.options = nil }.buttonStyle(PrimaryButton()).keyboardShortcut(.defaultAction)
            }
            .padding(.top, 8)
        }
    }

    /// Обычное для игр разрешение поменьше экрана: такое точно найдётся в списке.
    private static var smallerSize: (Int, Int) {
        let width = NSScreen.main?.frame.width ?? 1710
        return [(2560, 1600), (1920, 1200), (1680, 1050), (1440, 900)].first { Double($0.0) <= width * 0.85 } ?? (1280, 800)
    }

    private var profile: Binding<SpeedProfile> {
        Binding(get: { preferences.values.speed(of: game.id) }, set: { preferences.gameSpeed[game.id] = $0 })
    }

    @ViewBuilder private var speed: some View {
        if isUnity {
            SpeedChoice(speed: profile, isShared: preferences.gameSpeed[game.id] == nil) { preferences.gameSpeed[game.id] = nil }
        } else {
            let size = Self.smallerSize
            Hint(symbol: "bolt.fill", title: tr("Хочешь быстрее?"),
                 text: tr("В настройках самой игры поставь разрешение поменьше, например \(size.0)×\(size.1), и убавь тени и текстуры."))
        }
        if !usesDirectX12 { QuietModeSwitch(speed: profile) }
    }

    /// Способ запуска: сам, DirectX 12 или обычный.
    private var way: Bool? { preferences.directX12Games[game.id] }

    @ViewBuilder private var trouble: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(tr("Игра не запускается или глючит?")).font(.system(size: 15, weight: .semibold))
            Text(tr("Поменяй что-то одно и попробуй снова.")).font(.system(size: 13)).foregroundStyle(.white.opacity(0.65))
        }
        if engine.hasDirectX12 {
            Field(tr("Способ запуска")) {
                Flow(spacing: 8) {
                    Chip(title: tr("Сам выберет"), isSelected: way == nil) { preferences.directX12Games[game.id] = nil }
                    Chip(title: "DirectX 12", isSelected: way == true) { preferences.directX12Games[game.id] = true }
                    Chip(title: tr("Обычный"), isSelected: way == false) { preferences.directX12Games[game.id] = false }
                }
            }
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

struct QuietModeSwitch: View {
    @Binding var speed: SpeedProfile

    var body: some View {
        Switch(tr("Тихий режим"), tr("Не больше 30 кадров: Mac меньше греется и дольше держит заряд"), Binding(
            get: { speed.frameLimit == 30 }, set: { speed.frameLimit = $0 ? 30 : 0 }
        ))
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
