import AppKit
import SwiftUI
import WindowsEngine

private struct HoldsArtKey: EnvironmentKey { static let defaultValue = true }

extension EnvironmentValues {
    /// Нужны ли сейчас картинки. Их нет у далёких страниц и у окна, которого не видно.
    var holdsArt: Bool {
        get { self[HoldsArtKey.self] }
        set { self[HoldsArtKey.self] = newValue }
    }
}

/// Отпускает картинки, пока окно никто не видит: оно свёрнуто, спрятано или закрыто игрой.
@Observable @MainActor
final class ArtKeeper {
    private(set) var isAwake = true
    /// Мимолётное переключение окон не повод грузить всё заново. Во время игры память нужнее ей.
    @ObservationIgnored var isPlaying: () -> Bool = { false }
    @ObservationIgnored private var sleeping: Task<Void, Never>?

    func watch() async {
        for await _ in NotificationCenter.default.notifications(named: NSWindow.didChangeOcclusionStateNotification).map({ _ in () }) {
            update(isVisible: NSApp.windows.contains { $0.isVisible && $0.canBecomeMain && $0.occlusionState.contains(.visible) })
        }
    }

    func update(isVisible: Bool, after delay: Duration? = nil) {
        sleeping?.cancel()
        sleeping = nil
        if isVisible { isAwake = true; return }
        guard isAwake else { return }
        sleeping = Task {
            try? await Task.sleep(for: delay ?? .seconds(isPlaying() ? 2 : 20))
            guard !Task.isCancelled else { return }
            let before = Self.footprint
            isAwake = false
            await Self.release()
            Journal.shared.note("память", "окна не видно, картинки отпущены: было \(before) МБ, стало \(Self.footprint) МБ")
        }
    }

    /// Сколько памяти программа занимает на самом деле: то же число, что в «Мониторинге системы».
    static var footprint: Int {
        var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint) / 1_048_576 : 0
    }

    /// Запас картинок выбрасываем и возвращаем системе опустевшую память.
    static func release() async {
        // Сначала страницы должны отпустить свои картинки.
        try? await Task.sleep(for: .milliseconds(500))
        ArtworkLoader.cache.removeAllObjects()
        malloc_zone_pressure_relief(nil, 0)
    }
}

struct KeepsArt: ViewModifier {
    let keeper: ArtKeeper
    func body(content: Content) -> some View { content.environment(\.holdsArt, keeper.isAwake) }
}
