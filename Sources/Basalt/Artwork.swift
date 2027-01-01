import CoreImage
import ImageIO
import SwiftUI

/// Уменьшает картинки до нужного размера в фоне: полноразмерные обложки 480 игр заняли бы слишком много памяти.
enum ArtworkLoader {
    nonisolated(unsafe) static let cache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        // Пара экранов обложек. Остальное быстро читается с диска.
        cache.totalCostLimit = 56 * 1024 * 1024
        return cache
    }()

    private static let context = CIContext()

    static func key(_ url: URL, _ pixels: Int, _ isBlurred: Bool, _ isTrimmed: Bool = false) -> NSString {
        "\(pixels)|\(isBlurred)|\(isTrimmed)|\(url.absoluteString)" as NSString
    }

    private static func blur(_ image: CGImage) -> CGImage? {
        let source = CIImage(cgImage: image)
        let result = source.clampedToExtent().applyingGaussianBlur(sigma: Double(image.width) / 14)
        return context.createCGImage(result, from: source.extent)
    }

    /// Отрезает прозрачные поля. У логотипов они разные, и без этого одни стоят правее других.
    static func trim(_ image: CGImage) -> CGImage {
        let (width, height) = (image.width, image.height)
        guard width > 0, height > 0, let canvas = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return image }
        canvas.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = canvas.data?.assumingMemoryBound(to: UInt8.self) else { return image }
        var (left, right, top, bottom) = (width, -1, height, -1)
        // Едва заметная тень по краям не в счёт.
        for y in 0..<height { for x in 0..<width where data[y * canvas.bytesPerRow + x] > 40 { (left, right, top, bottom) = (min(left, x), max(right, x), min(top, y), max(bottom, y)) } }
        guard right >= left else { return image }
        return image.cropping(to: CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)) ?? image
    }

    @concurrent static func load(_ url: URL, pixels: Int, isBlurred: Bool, isTrimmed: Bool = false) async -> CGImage? {
        if let ready = cache.object(forKey: key(url, pixels, isBlurred, isTrimmed)) { return ready }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
        ]
        guard !Task.isCancelled,
              let file = url.isFileURL ? url : await RemoteArt.shared.file(for: url),
              let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let image = isBlurred ? blur(thumbnail) : isTrimmed ? trim(thumbnail) : thumbnail else { return nil }
        cache.setObject(image, forKey: key(url, pixels, isBlurred, isTrimmed), cost: image.bytesPerRow * image.height)
        return image
    }
}

/// Картинки, которых ещё нет в кеше Steam. Качаются один раз и только для игр, которые показаны на экране.
actor RemoteArt {
    static let shared = RemoteArt()

    private let folder = URL.cachesDirectory.appending(path: "app.basalt.launcher/art")
    private var loading: [URL: Task<URL?, Never>] = [:]
    /// Чего на сервере нет, второй раз за запуск не спрашиваем.
    private var missing: Set<URL> = []
    private let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 20
        settings.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: settings)
    }()

    func file(for url: URL) async -> URL? {
        // «…/apps/48000/hash/library_hero.jpg» → «48000-hash-library_hero.jpg»
        let name = url.pathComponents.drop { $0 != "apps" }.dropFirst().joined(separator: "-")
        let target = folder.appending(path: name)
        if name.isEmpty || missing.contains(url) { return nil }
        if FileManager.default.fileExists(atPath: target.path) { return target }
        if let task = loading[url] { return await task.value }
        let session = session, folder = folder
        let task = Task<URL?, Never> {
            guard let (data, response) = try? await session.data(from: url) else { return nil }
            guard (response as? HTTPURLResponse)?.statusCode == 200, CGImageSourceCreateWithData(data as CFData, nil).map(CGImageSourceGetCount) ?? 0 > 0 else {
                self.missing.insert(url)
                return nil
            }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return (try? data.write(to: target, options: .atomic)) == nil ? nil : target
        }
        loading[url] = task
        defer { loading[url] = nil }
        return await task.value
    }
}

struct Artwork<Placeholder: View>: View {
    let url: URL?
    let pixels: Int
    var contentMode: ContentMode = .fill
    var isBlurred = false
    var isTrimmed = false
    @ViewBuilder var placeholder: Placeholder
    @State private var image: CGImage?
    @Environment(\.holdsArt) private var holdsArt

    private struct Key: Equatable { let url: URL?, isHeld: Bool }

    var body: some View {
        ZStack {
            if let image {
                Image(decorative: image, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: contentMode)
            } else {
                placeholder
            }
        }
        // Картинка в режиме fill выходит за рамку. `clipped` прячет лишнее, но нажатия оно всё равно ловит.
        .allowsHitTesting(false)
        .task(id: Key(url: url, isHeld: holdsArt)) {
            image = nil
            guard let url, holdsArt else { return }
            let ready = await ArtworkLoader.load(url, pixels: pixels, isBlurred: isBlurred, isTrimmed: isTrimmed)
            if !Task.isCancelled { image = ready }
        }
    }
}

struct Avatar: View {
    let url: URL?
    let size: CGFloat

    var body: some View {
        Artwork(url: url, pixels: Int(size * 2)) {
            Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(.secondary)
        }
        .frame(width: size, height: size)
        .clipShape(.circle)
        .accessibilityHidden(true)
    }
}
