import SwiftUI

extension EnvironmentValues {
    /// Страница на виду. Спрятанная соседняя живёт, но ничего не проверяет и не анимирует.
    var isPageShown: Bool {
        get { self[ShownKey.self] }
        set { self[ShownKey.self] = newValue }
    }
}

private struct ShownKey: EnvironmentKey { static let defaultValue = true }

extension Navigator.Role {
    /// Кто над кем: спрятанные внизу, уезжающая сверху.
    var level: Double {
        switch self {
        case .hidden: 0
        case .below: 1
        case .still: 2
        case .above: 4
        }
    }
}

/// Двигает страницу, как в Safari: верхняя едет за пальцами с тенью по краю, нижняя чуть отстаёт и проступает из темноты.
struct PageMotion: ViewModifier {
    let role: Navigator.Role
    let width: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Насколько верхняя страница отъехала: 0 закрывает всё, 1 ушла совсем.
    private var away: Double {
        switch role {
        case .above(let part), .below(let part): part
        case .still, .hidden: 0
        }
    }

    private var isAbove: Bool { if case .above = role { true } else { false } }
    private var isBelow: Bool { if case .below = role { true } else { false } }

    func body(content: Content) -> some View {
        content
            .environment(\.isPageShown, role != .hidden)
            .overlay { Color.black.opacity(isBelow ? 0.35 * (1 - away) : 0).allowsHitTesting(false) }
            .overlay(alignment: .leading) {
                LinearGradient(colors: [.clear, .black.opacity(0.45)], startPoint: .leading, endPoint: .trailing)
                    .frame(width: 26).offset(x: -26).opacity(isAbove && !reduceMotion ? 1 : 0).allowsHitTesting(false)
            }
            .offset(x: reduceMotion ? 0 : isAbove ? width * away : isBelow ? -width * 0.25 * (1 - away) : 0)
            .opacity(role == .hidden ? 0 : reduceMotion && isAbove ? 1 - away : 1)
    }
}

/// Пока страницы едут, меню слева они закрывать не должны. В покое фон заходит под край окна, и обрезать его нельзя.
struct PageClip: Shape {
    let isOn: Bool
    func path(in rect: CGRect) -> Path { Path(isOn ? rect : rect.insetBy(dx: -400, dy: -400)) }
}

/// Фон уезжающего экрана. Совпадает с общим фоном окна, иначе в начале движения он бы дёрнулся.
struct PageBackdrop: View {
    @Environment(LibraryStore.self) private var store
    @Environment(EngineStore.self) private var engine
    @Environment(Preferences.self) private var preferences
    @Environment(Navigator.self) private var navigator

    var body: some View {
        let page = navigator.page.frame
        Backdrop(game: navigator.highlighted ?? store.banner(preferences.values, engine) ?? store.featured)
            .frame(width: page.maxX, height: page.maxY)
            .offset(x: -page.minX, y: -page.minY)
            .frame(width: page.width, height: page.height, alignment: .topLeading)
            .clipped()
    }
}
