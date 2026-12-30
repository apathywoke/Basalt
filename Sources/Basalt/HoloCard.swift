import SteamLibrary
import SwiftUI

struct HoloStyle: Equatable {
    var strength: Double
    var tilt: Double
    var glows: Bool
    var hasRim: Bool
    /// Радужный перелив по обложке и бегущая цветная рамка. Без них рамка одного цвета.
    var hasRainbow: Bool
    var accent: Color
    var cornerRadius: Double

    /// `isPaused` гасит анимацию в режиме энергосбережения, рамка под курсором остаётся.
    init(settings: Settings, isPaused: Bool = false) {
        strength = isPaused ? 0 : settings.effects.strength
        tilt = isPaused ? 0 : settings.tilt
        glows = settings.glows && !isPaused
        hasRim = settings.hasRim
        hasRainbow = settings.hasRainbow
        accent = (settings.customAccent ?? settings.accent.rgb).color
        cornerRadius = settings.cornerRadius
    }
}

/// Карточка наклоняется за курсором, по ней идут блик и перелив, а по краю бежит цветной контур.
/// Анимируется только карточка под курсором, остальные стоят и не нагружают Mac.
struct HoloEffect: ViewModifier {
    /// Положение курсора в долях карточки (0...1). `nil` означает, что курсора нет.
    let pointer: CGPoint?
    let style: HoloStyle
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isPageShown) private var isPageShown

    private var isActive: Bool { pointer != nil }
    private var x: Double { Double(pointer?.x ?? 0.5) }
    private var y: Double { Double(pointer?.y ?? 0.5) }
    private var tilt: Double { reduceMotion ? 0 : style.tilt }
    private var strength: Double { style.strength }
    private var accent: Color { style.accent }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous) }

    func body(content: Content) -> some View {
        content
            .overlay { if strength > 0, style.hasRainbow { iridescence } }
            .overlay { if strength > 0 { glare } }
            .compositingGroup()
            .clipShape(shape)
            .overlay { rim }
            .background { if style.glows, isActive { glow } }
            .shadow(color: .black.opacity(isActive ? 0.55 : 0.35), radius: isActive ? 22 : 8, y: isActive ? 14 : 5)
            .rotation3DEffect(.degrees((0.5 - y) * tilt), axis: (1, 0, 0), perspective: 0.6)
            .rotation3DEffect(.degrees((x - 0.5) * tilt), axis: (0, 1, 0), perspective: 0.6)
            .scaleEffect(isActive && !reduceMotion ? 1.045 : 1)
    }

    private static let spectrum: [Color] = [
        Color(red: 1.00, green: 0.35, blue: 0.45), Color(red: 1.00, green: 0.80, blue: 0.30),
        Color(red: 0.35, green: 1.00, blue: 0.60), Color(red: 0.30, green: 0.75, blue: 1.00),
        Color(red: 0.75, green: 0.45, blue: 1.00), Color(red: 1.00, green: 0.35, blue: 0.45),
    ]

    /// Два слоя: `overlay` подкрашивает сам арт, слабый `screen` даёт перелив и на тёмных обложках.
    private var iridescence: some View {
        ZStack {
            spectrumBand.opacity(isActive ? 0.75 * strength : 0).blendMode(.overlay)
            spectrumBand.opacity(isActive ? 0.20 * strength : 0).blendMode(.screen)
        }
        .allowsHitTesting(false)
    }

    private var spectrumBand: some View {
        LinearGradient(colors: Self.spectrum,
                       startPoint: UnitPoint(x: x - 0.9, y: y - 0.7),
                       endPoint: UnitPoint(x: x + 0.7, y: y + 0.9))
            .mask {
                LinearGradient(stops: [
                    .init(color: .clear, location: 0), .init(color: .white.opacity(0.35), location: 0.25),
                    .init(color: .white, location: 0.5), .init(color: .white.opacity(0.35), location: 0.75),
                    .init(color: .clear, location: 1),
                ], startPoint: UnitPoint(x: x - 0.8, y: y - 0.6), endPoint: UnitPoint(x: x + 0.8, y: y + 0.6))
            }
    }

    private var glare: some View {
        GeometryReader { proxy in
            RadialGradient(colors: [.white.opacity(0.55), .white.opacity(0.12), .clear],
                           center: UnitPoint(x: x, y: y), startRadius: 0, endRadius: proxy.size.height * 0.6)
        }
        .blendMode(.softLight)
        .opacity(isActive ? strength : 0)
        .allowsHitTesting(false)
    }

    @ViewBuilder private var rim: some View {
        if isActive, style.hasRim, style.hasRainbow, strength > 0 {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || !isPageShown)) { context in
                shape.strokeBorder(ring(at: context.date), lineWidth: 2)
            }
            .allowsHitTesting(false)
        } else {
            shape.strokeBorder(isActive && style.hasRim ? AnyShapeStyle(accent) : AnyShapeStyle(.white.opacity(0.10)),
                               lineWidth: isActive && style.hasRim ? 2 : 1)
                .allowsHitTesting(false)
        }
    }

    private var glow: some View {
        shape.fill(accent).blur(radius: 26).opacity(0.45).padding(6)
    }

    private func ring(at date: Date) -> AngularGradient {
        let turn = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 5) / 5 * 360
        return AngularGradient(colors: [accent, .white, accent.opacity(0.35), Self.spectrum[3], Self.spectrum[4], accent],
                               center: .center, angle: .degrees(turn))
    }
}

struct HoloCard<Content: View>: View {
    let game: Game
    /// Сюда карточка пишет своё место в окне.
    let place: Place
    var onHover: (Bool) -> Void = { _ in }
    @ViewBuilder var content: Content
    @Environment(Preferences.self) private var preferences
    @State private var pointer: CGPoint?
    @State private var tint: RGB?

    var body: some View {
        var style = preferences.holo
        if preferences.usesGameColors, let tint { style.accent = tint.color }
        return content
            .modifier(HoloEffect(pointer: pointer, style: style))
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { [place] in place.frame = $0 }
            .contentShape(.rect)
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    let size = place.frame.size
                    guard size.width > 0, size.height > 0 else { return }
                    if pointer == nil {
                        onHover(true)
                        // Цвет нужен только карточке под курсором: у остальных свечения нет.
                        if tint == nil, preferences.usesGameColors, let url = game.cover ?? game.hero {
                            Task { tint = await GameTint.load(url) }
                        }
                    }
                    withAnimation(.interactiveSpring(response: 0.28, dampingFraction: 0.78)) {
                        pointer = CGPoint(x: min(max(point.x / size.width, 0), 1),
                                          y: min(max(point.y / size.height, 0), 1))
                    }
                case .ended:
                    onHover(false)
                    withAnimation(.spring(response: 0.5, dampingFraction: 0.7)) { pointer = nil }
                }
            }
            .zIndex(pointer == nil ? 0 : 1)
    }
}

struct Backdrop: View {
    let game: Game?
    @Environment(Preferences.self) private var preferences

    private var picture: (url: URL, blur: Bool)? {
        switch preferences.backdrop {
        case .art: (game?.hero ?? game?.cover).map { ($0, true) }
        case .wallpaper: preferences.wallpaperURL.map { ($0, preferences.blursWallpaper) }
        case .gradient, .plain: nil
        }
    }

    var body: some View {
        let brightness = preferences.backdropBrightness
        ZStack {
            preferences.theme.rgb.color
            if let picture {
                GeometryReader { proxy in
                    Artwork(url: picture.url, pixels: picture.blur ? 160 : 2400, isBlurred: picture.blur) { Color.clear }
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                        .saturation(picture.blur ? 1.35 : 1)
                        .opacity(brightness)
                }
                .id(picture.url)
                .transition(.opacity)
            }
            if preferences.backdrop == .gradient {
                MeshGradient(width: 3, height: 3, points: [
                    [0, 0], [0.5, 0], [1, 0], [0, 0.5], [0.62, 0.4], [1, 0.5], [0, 1], [0.5, 1], [1, 1],
                ], colors: [
                    .clear, preferences.accentColor.opacity(0.35), preferences.accentColor.opacity(0.75),
                    .clear, preferences.theme.rgb.color, preferences.accentColor.opacity(0.35),
                    preferences.accentColor.opacity(0.30), .clear, .clear,
                ])
                .opacity(brightness)
            }
            if preferences.backdrop != .plain {
                LinearGradient(colors: [.black.opacity(0.2), .black.opacity(0.6)], startPoint: .top, endPoint: .bottom)
            }
        }
        .animation(.easeInOut(duration: 0.7), value: picture?.url)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
