import Foundation
import Observation
import WindowsEngine

/// Советы после игры. Помнит, что человек поменял по совету, и в следующий раз честно говорит, помогло ли.
@MainActor @Observable
final class Advisor {
    /// Совет, который приняли, и то, что было до него.
    struct Taken: Codable, Equatable {
        let advice: Advice
        let before: PlayFacts
        /// Чтобы вернуть как было.
        var size: PictureSize?
        var limit: Int?
    }

    /// Что показать в карточке после игры: совет или ответ, помог ли прошлый.
    enum Note: Codable, Equatable {
        case advice(Advice, PlayFacts)
        case helped(Taken, now: PlayFacts)
        case useless(Taken, now: PlayFacts)
    }

    private struct Saved: Codable {
        var taken: [Int: Taken] = [:]
        /// Сколько раз совет показали, а его не приняли.
        var ignored: [Int: [String: Int]] = [:]
    }

    /// Дважды не приняли: больше не предлагаем.
    static let patience = 2
    private var saved = Saved()
    @ObservationIgnored private let file: URL

    init(file: URL) {
        self.file = file
        if let data = try? Data(contentsOf: file), let old = try? JSONDecoder().decode(Saved.self, from: data) { saved = old }
    }

    func note(after trace: FrameTrace, of game: Int, settings: Settings, canShrink: Bool, canLimit: Bool) -> Note? {
        guard let facts = PlayFacts(trace) else { return nil }
        let profile = settings.speed(of: game)
        if let taken = saved.taken[game] {
            saved.taken[game] = nil
            defer { save() }
            // Настройку с тех пор поменяли руками: сравнивать уже не с чем.
            let isKept = taken.advice == .memory || (taken.advice == .smaller ? profile.size != taken.size : profile.frameLimit == 30)
            if isKept {
                if facts.proves(taken.advice, before: taken.before) { return .helped(taken, now: facts) }
                if taken.advice != .memory { return .useless(taken, now: facts) }
            }
        }
        guard let advice = facts.advice(canShrink: canShrink && profile.size != .fast, canLimit: canLimit),
              saved.ignored[game]?[advice.rawValue] ?? 0 < Self.patience else { return nil }
        // Считаем непринятым сразу, а если примут, сотрём.
        saved.ignored[game, default: [:]][advice.rawValue, default: 0] += 1
        save()
        return .advice(advice, facts)
    }

    func accept(_ advice: Advice, _ facts: PlayFacts, for game: Int, _ preferences: Preferences) {
        let size = preferences.values.speed(of: game).size, limit = preferences.frameLimits[game]
        switch advice {
        case .smaller: preferences.gameSpeed[game] = SpeedProfile(size: size == .full ? .balanced : .fast)
        case .steady, .cooler: preferences.frameLimits[game] = 30
        case .memory: break
        }
        saved.taken[game] = Taken(advice: advice, before: facts, size: size, limit: limit)
        // «Понятно» не значит, что совет надо повторять каждый раз.
        if advice != .memory { saved.ignored[game]?[advice.rawValue] = nil }
        save()
        Journal.shared.note("совет", "\(game): принят \(advice.rawValue)")
    }

    /// Не помогло: возвращаем как было и больше этого не советуем.
    func undo(_ taken: Taken, for game: Int, _ preferences: Preferences) {
        if taken.advice == .smaller { preferences.gameSpeed[game] = taken.size.map { SpeedProfile(size: $0) } } else if taken.advice.limitsFrames { preferences.frameLimits[game] = taken.limit }
        saved.ignored[game, default: [:]][taken.advice.rawValue] = Self.patience
        save()
    }

    func forget(_ game: Int) {
        (saved.taken[game], saved.ignored[game]) = (nil, nil)
        save()
    }

    private func save() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        do { try JSONEncoder().encode(saved).write(to: file, options: .atomic) } catch { Journal.shared.fail("совет", "не сохранился", error) }
    }
}
