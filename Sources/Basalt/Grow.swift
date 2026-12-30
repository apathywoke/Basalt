import SwiftUI

/// Место на экране без перерисовок: карточка обновляет его при прокрутке.
final class Place { var frame = CGRect.zero }

/// Страница игры вырастает из карточки, на которую нажали, и возвращается в неё.
struct Grow: Transition {
    let navigator: Navigator
    let cover: URL?
    /// Меняется только в проверках, чтобы рассмотреть движение.
    static var duration = 0.38

    func body(content: Content, phase: TransitionPhase) -> some View {
        content.modifier(GrowEffect(progress: phase.isIdentity ? 1 - navigator.shrink : 0, origin: navigator.localOrigin, cover: cover))
    }
}

private struct GrowEffect: ViewModifier, Animatable {
    nonisolated var progress: Double
    /// Рамка карточки внутри окна страницы. `nil`: страница просто проявляется.
    let origin: CGRect?
    let cover: URL?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let start = reduceMotion ? nil : origin
        content
            .scaleEffect(start == nil ? 1 : 0.94 + 0.06 * progress)
            .overlay {
                if let start, progress < 1 {
                    GeometryReader { proxy in
                        let frame = GrowShape.between(start, CGRect(origin: .zero, size: proxy.size), progress)
                        Artwork(url: cover, pixels: 640) { Color.clear }
                            .frame(width: frame.width, height: frame.height).clipped()
                            .position(x: frame.midX, y: frame.midY)
                            .opacity(1 - progress * 1.8)
                    }
                    .allowsHitTesting(false)
                }
            }
            .clipShape(GrowShape(progress: start == nil ? 1 : progress, start: start ?? .zero))
            .opacity(start == nil ? progress : 1)
            .offset(y: start == nil && !reduceMotion ? 14 * (1 - progress) : 0)
    }
}

private struct GrowShape: Shape {
    var progress: Double
    let start: CGRect

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    static func between(_ a: CGRect, _ b: CGRect, _ part: Double) -> CGRect {
        func mix(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x + (y - x) * part }
        return CGRect(x: mix(a.minX, b.minX), y: mix(a.minY, b.minY), width: max(mix(a.width, b.width), 0), height: max(mix(a.height, b.height), 0))
    }

    func path(in rect: CGRect) -> Path {
        // Открытую страницу не обрезаем: её фон заходит под край окна.
        if progress >= 1 { return Path(rect.insetBy(dx: -400, dy: -400)) }
        return Path(roundedRect: Self.between(start, rect, progress), cornerRadius: 14 + 10 * (1 - progress), style: .continuous)
    }
}
