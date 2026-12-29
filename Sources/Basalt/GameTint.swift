import SteamLibrary
import SwiftUI

extension EnvironmentValues {
    /// Цвет открытой игры. `nil`: берём цвет из настроек.
    var gameTint: RGB? {
        get { self[TintKey.self] }
        set { self[TintKey.self] = newValue }
    }
}

private struct TintKey: EnvironmentKey { static let defaultValue: RGB? = nil }

/// Главный цвет арта игры. У чёрно-белых игр его нет, там остаётся цвет из настроек.
enum GameTint {
    nonisolated(unsafe) private static let cache: NSCache<NSURL, Box> = NSCache()

    private final class Box { let value: RGB?; init(_ value: RGB?) { self.value = value } }

    static func ready(_ url: URL?) -> RGB? { url.flatMap { cache.object(forKey: $0 as NSURL)?.value } }

    @concurrent static func load(_ url: URL) async -> RGB? {
        if let known = cache.object(forKey: url as NSURL) { return known.value }
        guard let image = await ArtworkLoader.load(url, pixels: 56, isBlurred: false) else { return nil }
        let color = main(of: image)
        cache.setObject(Box(color), forKey: url as NSURL)
        return color
    }

    /// Делит яркие точки на 24 оттенка и берёт самый заметный.
    static func main(of image: CGImage) -> RGB? {
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var weights = [Double](repeating: 0, count: 24), hues = weights, saturations = weights
        for start in stride(from: 0, to: pixels.count, by: 4) {
            let (h, s, v) = hsv(Double(pixels[start]) / 255, Double(pixels[start + 1]) / 255, Double(pixels[start + 2]) / 255)
            guard s > 0.35, v > 0.25 else { continue }
            let weight = s * v, bin = min(Int(h * 24), 23)
            weights[bin] += weight
            hues[bin] += h * weight
            saturations[bin] += s * weight
        }
        guard let best = weights.indices.max(by: { weights[$0] < weights[$1] }), weights[best] > Double(width * height) * 0.012 else { return nil }
        // На тёмном фоне цвет должен светиться, а текст на кнопке читаться.
        let hue = hues[best] / weights[best], saturation = min(max(saturations[best] / weights[best], 0.5), 0.78)
        return rgb(hue, saturation, 0.96)
    }

    static func hsv(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        let top = max(r, g, b), range = top - min(r, g, b)
        guard range > 0 else { return (0, 0, top) }
        let hue = top == r ? (g - b) / range : top == g ? (b - r) / range + 2 : (r - g) / range + 4
        return ((hue / 6 + 1).truncatingRemainder(dividingBy: 1), range / top, top)
    }

    static func rgb(_ h: Double, _ s: Double, _ v: Double) -> RGB {
        func part(_ n: Double) -> Double {
            let k = (n + h * 6).truncatingRemainder(dividingBy: 6)
            return v - v * s * max(0, min(k, 4 - k, 1))
        }
        return RGB(part(5), part(3), part(1))
    }
}

private struct Tinted: ViewModifier {
    let game: Game
    @Environment(Preferences.self) private var preferences
    @State private var tint: RGB?

    func body(content: Content) -> some View {
        let url = game.cover ?? game.hero
        let color = preferences.usesGameColors ? tint ?? GameTint.ready(url) : nil
        content
            .environment(\.gameTint, color)
            .tint(color?.color ?? preferences.accentColor)
            .task(id: url) { if let url { tint = await GameTint.load(url) } }
    }
}

extension View {
    /// Кнопки, переключатели и подсветка внутри берут цвет игры.
    func tinted(by game: Game) -> some View { modifier(Tinted(game: game)) }
}
