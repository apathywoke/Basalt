import AppKit
import SteamLibrary
import SwiftUI
import WindowsEngine

extension Int64 {
    /// Память считают по 1024, как «Мониторинг системы»: на Mac с 8 ГБ её ровно 8, а не 8,6.
    var memoryText: String {
        let gigabytes = Double(self) / 1_073_741_824
        return gigabytes < 0.95 ? tr("\(Int(self >> 20)) МБ") : tr("\(gigabytes.formatted(.number.precision(.fractionLength(0...1)).locale(Translator.shared.locale))) ГБ")
    }
}

/// Открытая программа и вся её память, вместе с вкладками и помощниками.
struct OpenProgram: Identifiable, Equatable {
    let id: pid_t
    let name: String
    let path: String
    var memory: Int64
}

struct MemoryNow: Equatable {
    var free: Int64
    var programs: [OpenProgram]

    /// Мелкие программы не показываем: от них игре не легче.
    static let noticeable: Int64 = 200 << 20

    /// Только обычные программы с окнами. Basalt, Finder и то, что работает в движке, закрывать нельзя.
    @MainActor static func measure(engine: String) -> MemoryNow? {
        guard let free = MemoryUse.free() else { return nil }
        let sizes = MemoryUse.byProgram(), own = Bundle.main.bundleIdentifier
        let programs = NSWorkspace.shared.runningApplications.compactMap { app -> OpenProgram? in
            guard app.activationPolicy == .regular, app.processIdentifier != getpid(), !app.isTerminated, let bundle = app.bundleIdentifier, bundle != own, bundle != "com.apple.finder",
                  let path = app.bundleURL?.path, !path.hasPrefix(engine + "/"), let name = app.localizedName, let size = sizes[app.processIdentifier], size >= noticeable else { return nil }
            return OpenProgram(id: app.processIdentifier, name: name, path: path, memory: size)
        }
        return MemoryNow(free: free, programs: Array(programs.sorted { $0.memory > $1.memory }.prefix(5)))
    }
}

/// Игре может не хватить памяти: перед запуском показываем, что её занимает.
struct MemoryCheck: Equatable {
    let game: Game
    let need: Int64
    var now: MemoryNow
}

struct MemoryDialog: View {
    let check: MemoryCheck
    @Environment(LibraryStore.self) private var store
    @Environment(EngineStore.self) private var engine
    @Environment(Preferences.self) private var preferences
    @State private var closing: [pid_t: Date] = [:]
    @State private var now = Date()

    private var isEnough: Bool { check.now.free >= check.need }

    var body: some View {
        Dialog(width: 500, close: { engine.cancelMemoryCheck() }) {
            VStack(alignment: .leading, spacing: 4) {
                Text(isEnough ? tr("Памяти теперь хватает") : tr("Игре может не хватить памяти")).font(.system(size: 20, weight: .bold)).accessibilityAddTraits(.isHeader)
                Text(tr("В прошлый раз «\(check.game.name)» занимала до \(check.need.memoryText), а сейчас свободно \(check.now.free.memoryText)."))
                    .font(.system(size: 14)).foregroundStyle(.white.opacity(0.7)).fixedSize(horizontal: false, vertical: true)
            }
            ProgressView(value: min(Double(check.now.free) / Double(max(check.need, 1)), 1)).tint(isEnough ? .green : .orange)
                .accessibilityLabel(tr("Свободная память"))
            if !check.now.programs.isEmpty {
                VStack(spacing: 2) { ForEach(check.now.programs) { row($0) } }
                    .padding(.vertical, 6).background(.white.opacity(0.05), in: .rect(cornerRadius: 12, style: .continuous))
                Text(tr("Закрой, что сейчас не нужно: замираний может стать меньше. Если в программе что-то не сохранено, она сначала спросит."))
                    .font(.system(size: 13)).foregroundStyle(.white.opacity(0.65)).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 12) {
                Button(tr("Больше не показывать")) {
                    preferences.values.checksMemory = false
                    play()
                }
                .buttonStyle(.plain).font(.system(size: 13)).foregroundStyle(.white.opacity(0.6))
                .help(tr("Включить снова можно в настройках, в разделе «Для знатоков»"))
                Spacer()
                Button(tr("Отмена")) { engine.cancelMemoryCheck() }.buttonStyle(QuietButton()).keyboardShortcut(.cancelAction)
                Button(tr("Играть")) { play() }.buttonStyle(PrimaryButton()).keyboardShortcut(.defaultAction)
            }
            .padding(.top, 8)
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                now = Date()
                engine.refreshMemoryCheck()
            }
        }
    }

    private func play() { engine.play(check.game, games: store.games, settings: preferences.values, isMemoryChecked: true) }

    private func row(_ program: OpenProgram) -> some View {
        HStack(spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: program.path)).resizable().frame(width: 28, height: 28).accessibilityHidden(true)
            Text(program.name).font(.system(size: 14, weight: .medium)).lineLimit(1)
            Spacer(minLength: 8)
            Text(program.memory.memoryText).font(.system(size: 13)).monospacedDigit().foregroundStyle(.white.opacity(0.7))
            if let asked = closing[program.id], now.timeIntervalSince(asked) < 20 {
                // Дольше пяти секунд: скорее всего, программа спрашивает, сохранить ли работу.
                Text(now.timeIntervalSince(asked) < 5 ? tr("Закрывается…") : tr("Ждёт ответа")).font(.system(size: 13)).foregroundStyle(.white.opacity(0.6)).frame(width: 96, height: 32)
            } else {
                Button(tr("Закрыть")) {
                    (closing[program.id], now) = (Date(), Date())
                    engine.closeProgram(program.id)
                }
                .buttonStyle(.plain).font(.system(size: 13, weight: .semibold)).frame(width: 96, height: 32)
                .background(.white.opacity(0.12), in: .capsule).contentShape(.capsule)
                .accessibilityLabel(tr("Закрыть \(program.name)"))
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 5)
    }
}
