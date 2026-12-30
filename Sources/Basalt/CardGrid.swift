import SteamLibrary
import SwiftUI

/// Сетка карточек, в которой настоящие только ряды у экрана, а остальные занимают место.
/// LazyVGrid не отпускает картинки прокрученных карточек: вся библиотека съедала больше 500 МБ.
struct CardGrid<Card: View>: View {
    let games: [Game]
    /// Какой ширины хочется карточка. Растянуться она может на треть.
    let width: Double
    let spacing: Double
    /// Высота обложки относительно ширины: пока ряд не показали, место под него считается по ней.
    let ratio: Double
    @ViewBuilder let card: (Game) -> Card
    @State private var available = 0.0

    static func columns(_ available: Double, _ width: Double, _ spacing: Double) -> (count: Int, width: Double) {
        let count = max(1, Int((available + spacing) / (width + spacing)))
        return (count, max(1, min((available - spacing * Double(count - 1)) / Double(count), width * 1.35)))
    }

    var body: some View {
        let columns = Self.columns(available, width, spacing)
        VStack(alignment: .leading, spacing: spacing + 6) {
            if available > 0 {
                ForEach(Array(stride(from: 0, to: games.count, by: columns.count)), id: \.self) { start in
                    CardRow(games: Array(games[start..<min(start + columns.count, games.count)]), width: columns.width, spacing: spacing,
                            estimate: columns.width * ratio + 44, card: card)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: Double.self) { $0.size.width } action: { available = $0 }
    }
}

private struct CardRow<Card: View>: View {
    let games: [Game]
    let width: Double
    let spacing: Double
    let estimate: Double
    let card: (Game) -> Card
    @State private var isNear = false
    @State private var height: Double?

    var body: some View {
        Group {
            if isNear {
                HStack(alignment: .top, spacing: spacing) {
                    ForEach(games) { card($0).frame(width: width) }
                }
                .onGeometryChange(for: Double.self) { $0.size.height } action: { height = $0 }
            } else {
                Color.clear.frame(height: height ?? estimate)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Запас в пол-экрана: при обычной прокрутке обложка успевает загрузиться заранее.
        .onGeometryChange(for: Bool.self) { proxy in
            guard let screen = proxy.bounds(of: .scrollView) else { return true }
            return screen.insetBy(dx: 0, dy: -screen.height / 2).intersects(CGRect(origin: .zero, size: proxy.size))
        } action: { isNear = $0 }
        .onChange(of: width) { height = nil }
    }
}
