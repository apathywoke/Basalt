import SwiftUI

struct PrimaryButton: ButtonStyle {
    @Environment(Preferences.self) private var preferences
    @Environment(\.gameTint) private var gameTint
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        let rgb = gameTint ?? preferences.accentRGB, accent = rgb.color
        return configuration.label
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(isEnabled ? (rgb.prefersBlackText ? .black : .white) : .white.opacity(0.55))
            .padding(.horizontal, 24)
            .frame(height: 44)
            .background(isEnabled ? AnyShapeStyle(accent) : AnyShapeStyle(.white.opacity(0.12)), in: .capsule)
            .brightness(isHovered && isEnabled ? 0.08 : 0)
            .shadow(color: isEnabled ? accent.opacity(isHovered ? 0.6 : 0.3) : .clear, radius: isHovered ? 18 : 10)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .contentShape(.capsule)
            .onHover { isHovered = $0 }
            .animation(.easeOut(duration: 0.15), value: isHovered)
    }
}

struct QuietButton: ButtonStyle {
    var height: CGFloat = 36
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(.white)
            .padding(.horizontal, height / 2 - 2)
            .frame(height: height)
            .background(.white.opacity(configuration.isPressed ? 0.22 : isHovered ? 0.17 : 0.10), in: .capsule)
            .contentShape(.capsule)
            .onHover { isHovered = $0 }
    }
}

/// Необратимое действие.
struct DangerButton: ButtonStyle {
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .frame(height: 36)
            .background(Color(red: 0.86, green: 0.22, blue: 0.2).opacity(configuration.isPressed ? 0.8 : 1), in: .capsule)
            .brightness(isHovered ? 0.06 : 0)
            .contentShape(.capsule)
            .onHover { isHovered = $0 }
    }
}

/// Круглая кнопка со значком.
struct RoundButton: ButtonStyle {
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .frame(width: 44, height: 44)
            .background(.white.opacity(configuration.isPressed ? 0.24 : isHovered ? 0.19 : 0.12), in: .circle)
            .contentShape(.circle)
            .onHover { isHovered = $0 }
    }
}

/// Окно с вопросом или настройками поверх всего. Клик мимо закрывает его.
struct Dialog<Content: View>: View {
    var width: CGFloat = 440
    let close: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        ZStack {
            Color.black.opacity(0.6).contentShape(.rect).onTapGesture(perform: close)
            VStack(alignment: .leading, spacing: 14) { content }
                .padding(26)
                .frame(width: width)
                .background(Color(white: 0.13), in: .rect(cornerRadius: 20, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.12)).allowsHitTesting(false) } // Рамка поверх кнопок иначе крадёт щелчок ровно по своей средней линии.
                .shadow(color: .black.opacity(0.5), radius: 40, y: 12)
                .accessibilityAddTraits(.isModal)
                .padding(.vertical, 16)
        }
    }
}

struct Panel<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.system(size: 17, weight: .semibold)).accessibilityAddTraits(.isHeader)
            content
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.black.opacity(0.32), in: .rect(cornerRadius: 18, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.08)).allowsHitTesting(false) }
    }
}

/// Ряд, который переносит элементы на следующую строку, если они не помещаются.
struct Flow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, origin) in zip(subviews, arrange(subviews, width: bounds.width).origins) {
            subview.place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: .unspecified)
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (origins: [CGPoint], size: CGSize) {
        var origins: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                (x, y, line) = (0, y + line + spacing, 0)
            }
            origins.append(CGPoint(x: x, y: y))
            (x, line) = (x + size.width + spacing, max(line, size.height))
            widest = max(widest, x - spacing)
        }
        return (origins, CGSize(width: widest, height: y + line))
    }
}
