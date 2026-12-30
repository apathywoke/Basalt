import SteamLibrary
import SwiftUI

extension PlayHistory.Record {
    var timeText: String {
        let minutes = seconds / 60
        return minutes < 60 ? tr("\(minutes) мин") : minutes % 60 == 0 ? tr("\(minutes / 60) ч") : tr("\(minutes / 60) ч \(minutes % 60) мин")
    }

    enum Mood { case smooth, hitches, playable, slow }

    var mood: Mood? {
        guard let fps else { return nil }
        if fps < 28 { return .slow }
        // Рывки заметны, даже если в среднем кадров много.
        if slowShare > 0.05 { return .hitches }
        return fps >= 45 ? .smooth : .playable
    }

    var moodText: String? {
        switch mood {
        case .smooth: tr("Шла плавно")
        case .hitches: tr("Местами были рывки")
        case .playable: tr("Шла нормально")
        case .slow: tr("Игре тяжело на этом Mac")
        case nil: nil
        }
    }
}

/// Итог после игры в углу окна.
struct SummaryCard: View {
    let game: Game
    let record: PlayHistory.Record
    @Environment(EngineStore.self) private var engine
    @Environment(LibraryStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Artwork(url: game.cover, pixels: 320) { Color(white: 0.2) }
                .frame(width: 74, height: 111).clipShape(.rect(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(game.name).font(.system(size: 13)).foregroundStyle(.white.opacity(0.7)).lineLimit(1).padding(.trailing, 26)
                Text(tr("Ты играл \(record.timeText)")).font(.system(size: 18, weight: .bold)).lineLimit(1)
                if let fps = record.fps, let mood = record.moodText {
                    HStack(spacing: 7) {
                        Circle().fill(SpeedVerdict.measured(fps).color).frame(width: 8, height: 8)
                        Text(tr("\(mood), в среднем \(fps) FPS")).font(.system(size: 13)).foregroundStyle(.white.opacity(0.85))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if canHelp {
                    Button(tr("Сделать быстрее")) {
                        engine.history.latest = nil
                        navigator.options = game
                    }
                    .buttonStyle(QuietButton(height: 30)).padding(.top, 5)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .frame(width: 380)
        .background(Color(white: 0.12), in: .rect(cornerRadius: 20, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.14)).allowsHitTesting(false) }
        .overlay(alignment: .topTrailing) {
            Button { engine.history.latest = nil } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white.opacity(0.7))
                    .frame(width: 28, height: 28).contentShape(.circle)
            }
            .buttonStyle(.plain).padding(9).accessibilityLabel(tr("Закрыть"))
        }
        .shadow(color: .black.opacity(0.45), radius: 30, y: 10)
        // Отсчёт идёт, только пока окно Basalt перед глазами.
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            try? await Task.sleep(for: .seconds(25))
            if !Task.isCancelled { engine.history.latest = nil }
        }
    }

    private var canHelp: Bool {
        (record.mood == .slow || record.mood == .hitches) && !store.runsNatively(game, engine)
    }
}
