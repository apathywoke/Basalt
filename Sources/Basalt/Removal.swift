import SwiftUI
import SteamLibrary
import WindowsEngine

/// Удаление, которое Steam ещё не закончил. Хранится на диске: Basalt могут закрыть, пока человек отвечает на вопрос Steam.
struct PendingRemoval: Codable, Equatable {
    /// Дольше не ждём: в Steam могли нажать «Отмена», а через месяц удалить игру уже без нас и без просьбы стереть сохранения.
    static let patience: TimeInterval = 15 * 60

    let leftovers: GameLeftovers
    let isClean: Bool
    let asked: Date
    /// Сколько занимали остатки в прошлый раз. Убираем, когда размер перестал меняться: Steam мог ещё удалять файлы.
    var lastSize: Int64?

    func isExpired(_ now: Date = Date()) -> Bool { now.timeIntervalSince(asked) > Self.patience }
}

struct RemovalDialog: View {
    let game: Game
    @Environment(LibraryStore.self) private var store
    @Environment(EngineStore.self) private var engine
    @Environment(Navigator.self) private var navigator
    @State private var isClean = false
    @State private var leftovers: GameLeftovers?

    private var isWindows: Bool { store.copy(of: game, engine)?.place == .windows }

    var body: some View {
        Dialog(width: 480, close: { navigator.removing = nil }) {
            VStack(alignment: .leading, spacing: 4) {
                Text(tr("Удалить «\(game.name)»?")).font(.system(size: 20, weight: .bold)).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                if let size = store.copy(of: game, engine)?.size { Text(tr("Освободится \(size.shortSizeText).")).font(.system(size: 14)).foregroundStyle(.white.opacity(0.7)) }
            }
            if isWindows {
                VStack(spacing: 10) {
                    option(tr("Только игру"), tr("Сохранения и настройки останутся"), isOn: !isClean) { isClean = false }
                    option(tr("Начисто"), cleanText, isOn: isClean) { isClean = true }
                }
            }
            Text(tr("Дальше Steam попросит подтвердить удаление. Игра останется в библиотеке, её можно поставить снова."))
                .font(.system(size: 13)).foregroundStyle(.white.opacity(0.65)).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                Spacer()
                Button(tr("Отмена")) { navigator.removing = nil }.buttonStyle(QuietButton()).keyboardShortcut(.cancelAction)
                Button(tr("Удалить")) {
                    store.uninstall(game, engine, leftovers: leftovers, isClean: isClean)
                    navigator.removing = nil
                }
                .buttonStyle(DangerButton())
                // Пока не знаем, что игре принадлежит, «Начисто» обещать нечего.
                .disabled(isClean && leftovers == nil)
            }
            .padding(.top, 8)
        }
        .task { if isWindows { leftovers = await engine.findLeftovers(game) } }
    }

    private var cleanText: String {
        guard let leftovers else { return tr("Ищу сохранения и настройки…") }
        var text = leftovers.saves.isEmpty ? tr("Отдельных сохранений не нашёл. Остатки папки игры уйдут в Корзину") : tr("Сохранения и настройки (\(leftovers.savesSize.shortSizeText)) уйдут в Корзину")
        if leftovers.isInCloud { text += ". " + tr("Копия в облаке Steam останется") }
        return text
    }

    private func option(_ title: String, _ detail: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: isOn ? "largecircle.fill.circle" : "circle").font(.system(size: 17)).foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.white.opacity(0.5))).padding(.top, 1)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 14, weight: .semibold))
                    Text(detail).font(.system(size: 13)).foregroundStyle(.white.opacity(0.7)).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .background(.white.opacity(isOn ? 0.11 : 0.05), in: .rect(cornerRadius: 12, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
