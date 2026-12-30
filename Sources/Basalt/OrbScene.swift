import SwiftUI

/// Знак Basalt в движении: каждый готовый шаг становится шариком, который прицепился ниточкой к большому.
/// `level` считает шаги вместе с долей текущего: 2,4 значит «два готовы, третий сделан на 40 %».
struct OrbScene: View {
    let level: Double
    let count: Int
    let color: Color
    /// На паузе всё замирает на месте.
    var isMoving = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isPageShown) private var isPageShown

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || !isPageShown || !isMoving)) { context in
            Orbs(level: level, count: count, color: color, time: reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600))
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.9), value: level)
        .accessibilityHidden(true)
    }
}

private struct Orbs: View, Animatable {
    var level: Double
    let count: Int
    let color: Color
    let time: Double

    nonisolated var animatableData: Double {
        get { level }
        set { level = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height), middle = CGPoint(x: size.width / 2, y: size.height / 2)
            let big = side * 0.17, isDone = level > Double(count) - 0.01
            // Свечение за большим шаром растёт вместе с готовностью.
            let glow = side * (0.30 + 0.18 * level / Double(count))
            context.fill(Path(ellipseIn: circle(middle, glow)), with: .radialGradient(Gradient(colors: [color.opacity(0.34), .clear]), center: middle, startRadius: 0, endRadius: glow))
            if isDone {
                // Всё готово: от центра расходятся тихие круги.
                for wave in 0..<2 {
                    let part = (time / 2.6 + Double(wave) / 2).truncatingRemainder(dividingBy: 1)
                    context.stroke(Path(ellipseIn: circle(middle, big + (side * 0.5 - big) * part)), with: .color(color.opacity(0.4 * (1 - part))), lineWidth: 1.5)
                }
            }
            for index in 0..<count {
                let pull = min(max(level - Double(index), 0), 1), isCurrent = pull > 0 && pull < 1
                // Шарики медленно плывут по кругу, а те, до которых не дошла очередь, ещё и покачиваются в стороне.
                let angle = -Double.pi / 2 + 2 * .pi * Double(index) / Double(count) + time * 0.05
                let sway = (1 - pull) * sin(time * 0.9 + Double(index) * 1.7) * side * 0.012
                let distance = side * (0.44 - 0.07 * pull) + sway, radius = side * (0.032 + 0.02 * pull)
                let place = CGPoint(x: middle.x + cos(angle) * distance, y: middle.y + sin(angle) * distance)
                if pull > 0 {
                    // Нить тянется от большого шара к маленькому. Готовая держит крепко, поэтому толще.
                    let from = point(middle, angle, big * 0.9), reach = big * 0.9 + (distance - big * 0.9) * pull
                    var thread = Path()
                    thread.move(to: from)
                    thread.addLine(to: point(middle, angle, reach))
                    context.stroke(thread, with: .color(color.opacity(0.35 + 0.5 * pull)), style: StrokeStyle(lineWidth: side * (0.008 + 0.010 * pull), lineCap: .round))
                    if isCurrent {
                        let run = (time * 0.7).truncatingRemainder(dividingBy: 1)
                        context.fill(Path(ellipseIn: circle(point(middle, angle, big + (reach - big) * run), side * 0.012)), with: .color(.white.opacity(0.9 * (1 - run * 0.6))))
                    }
                }
                let ball = Path(ellipseIn: circle(place, radius))
                context.fill(ball, with: .color(Color(white: 0.2)))
                context.fill(ball, with: .color(color.opacity(pull)))
                if isCurrent {
                    let beat = 0.5 + 0.5 * sin(time * 3)
                    context.stroke(Path(ellipseIn: circle(place, radius + side * (0.012 + 0.012 * beat))), with: .color(color.opacity(0.7 - 0.4 * beat)), lineWidth: 1.5)
                }
                context.fill(Path(ellipseIn: circle(CGPoint(x: place.x - radius * 0.3, y: place.y - radius * 0.35), radius * 0.3)), with: .color(.white.opacity(0.12 + 0.3 * pull)))
            }
            let ball = Path(ellipseIn: circle(middle, big))
            context.fill(ball, with: .color(Color(white: 0.13)))
            context.fill(ball, with: .linearGradient(Gradient(colors: [color.opacity(0.95), color.opacity(0.6)]), startPoint: CGPoint(x: middle.x, y: middle.y - big), endPoint: CGPoint(x: middle.x, y: middle.y + big)))
        }
    }

    private func circle(_ center: CGPoint, _ radius: Double) -> CGRect { CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2) }
    private func point(_ center: CGPoint, _ angle: Double, _ distance: Double) -> CGPoint { CGPoint(x: center.x + cos(angle) * distance, y: center.y + sin(angle) * distance) }
}
