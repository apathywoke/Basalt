import AppKit
import Observation
import SteamLibrary
import WindowsEngine

/// Ожидаемый FPS. Требования игр берёт со страниц магазина Steam и хранит у себя, чтобы не спрашивать дважды.
@MainActor @Observable
final class SpeedStore {
    /// Что известно о требованиях: `nil` внутри значит, что разработчик их толком не указал.
    struct Entry: Equatable {
        let need: GraphicsNeed?
        let directX: Int?
    }

    private(set) var entries: [Int: Entry] = [:]
    /// Игра на открытой странице: её требования нужны первыми.
    private(set) var urgent: Int?

    /// Подменяется в проверках, чтобы не ходить в сеть.
    @ObservationIgnored var fetch: (Int) async throws -> Requirements = Requirements.fetch

    private let file: URL
    private let pause: Duration
    @ObservationIgnored private var saved: [Int: Requirements] = [:]
    /// Описания меняются редко.
    private static let lifetime: TimeInterval = 120 * 86_400

    init(file: URL = EngineHome.standard.appending(path: "requirements.json"), pause: Duration = .seconds(1.6)) {
        (self.file, self.pause) = (file, pause)
        if let data = try? Data(contentsOf: file), let stored = try? JSONDecoder().decode([Int: Requirements].self, from: data) {
            saved = stored
            entries = stored.mapValues(Self.entry)
        }
    }

    func estimate(for game: Game, isNative: Bool) -> Int? {
        guard let need = entries[game.id]?.need else { return nil }
        let screen = NSScreen.main?.frame.size ?? CGSize(width: 1710, height: 1112)
        return SpeedEstimate.fps(need, mac: MacInfo.current.graphics, isNative: isNative, screen: (screen.width, screen.height))
    }

    func open(_ game: Game?) { urgent = game?.id }

    /// Спрашивает магазин по одной игре. Он разрешает около 200 запросов за 5 минут, поэтому с паузами.
    func load(_ order: [Int]) async {
        var queue = order.filter { saved[$0].map { Date().timeIntervalSince($0.fetched) > Self.lifetime } ?? true }
        var fresh: [Int: Requirements] = [:], failures = 0
        defer { publish(&fresh) }
        while !Task.isCancelled, let id = urgent.flatMap({ queue.contains($0) ? $0 : nil }) ?? queue.first {
            do {
                fresh[id] = try await fetch(id)
                queue.removeAll { $0 == id }
                failures = 0
                // Карточки обновляем пачками, а открытую страницу сразу.
                if id == urgent || fresh.count >= 8 { publish(&fresh) }
                try await Task.sleep(for: pause)
            } catch {
                publish(&fresh)
                failures += 1
                // Нет сети или магазин просит подождать.
                if failures > 4 { return }
                try? await Task.sleep(for: pause * 20 * failures)
            }
        }
    }

    private func publish(_ fresh: inout [Int: Requirements]) {
        guard !fresh.isEmpty else { return }
        saved.merge(fresh) { $1 }
        entries.merge(fresh.mapValues(Self.entry)) { $1 }
        fresh = [:]
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(saved).write(to: file, options: .atomic)
    }

    private static func entry(_ requirements: Requirements) -> Entry {
        Entry(need: GraphicsNeed(requirements), directX: requirements.directX)
    }
}
