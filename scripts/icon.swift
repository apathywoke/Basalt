// Рисует иконку: маленькие шарики (магазины игр) держатся нитями за один большой (Basalt). Аргументы: папка .iconset и,
// если знак «Играть» не нужен, слово plain.
// Объём считается по расстояниям до поверхности, поэтому собирать с оптимизацией: swiftc -Ounchecked.
import AppKit
import simd

typealias V = SIMD3<Float>
typealias P = SIMD2<Float>

func hex(_ v: Int) -> V {
    let c = V(Float(v >> 16 & 255), Float(v >> 8 & 255), Float(v & 255)) / 255
    return V(powf(c.x, 2.2), powf(c.y, 2.2), powf(c.z, 2.2))
}
func mix(_ a: V, _ b: V, _ t: Float) -> V { a + (b - a) * t }
func clamp(_ x: Float, _ a: Float = 0, _ b: Float = 1) -> Float { min(max(x, a), b) }

let light = hex(0xD3C4FF), lavender = hex(0xAE95FF), violet = hex(0x8260F2), deep = hex(0x5C38D8), ink = hex(0x3B2399)
let pink = hex(0xD79BFF), blue = hex(0x7F86FF)

// MARK: Форма

let hasPlayMark = !CommandLine.arguments.contains("plain")
let bigRadius: Float = 0.405, threadRadius: Float = 0.019
let drops: [(center: V, radius: Float, color: V)] = [
    (V(-0.525, 0.455, 0), 0.135, light), (V(0.355, 0.585, 0), 0.100, pink), (V(0.655, -0.055, 0), 0.085, lavender),
    (V(0.410, -0.565, 0), 0.125, blue), (V(-0.590, -0.345, 0), 0.100, deep),
]

struct Hit { var distance: Float, color: V }

/// Соединяет две формы плавно, как капли.
func join(_ a: Hit, _ b: Hit, _ softness: Float) -> Hit {
    let h = clamp(0.5 + 0.5 * (b.distance - a.distance) / softness)
    return Hit(distance: b.distance + (a.distance - b.distance) * h - softness * h * (1 - h), color: mix(b.color, a.color, h))
}

func map(_ p: V) -> Hit {
    var hit = Hit(distance: length(p) - bigRadius, color: mix(violet, lavender, clamp(0.5 + p.y) * 0.8))
    for drop in drops {
        let t = clamp(1 - dot(p, drop.center) / dot(drop.center, drop.center))   // 0 у шарика, 1 в центре
        hit = join(hit, Hit(distance: length(p - drop.center * (1 - t)) - threadRadius, color: mix(drop.color, violet, clamp(t * 2.2))), 0.065)
    }
    for drop in drops { hit = join(hit, Hit(distance: length(p - drop.center) - drop.radius, color: drop.color), 0.055) }
    return hit
}

/// Расстояние до знака «Играть», внутри отрицательное.
func playMark(_ p: P) -> Float {
    let points = [P(-0.093, 0.148), P(-0.093, -0.148), P(0.172, 0)]
    var nearest = Float.greatestFiniteMagnitude, inside = true
    for i in 0..<3 {
        let a = points[i], edge = points[(i + 1) % 3] - a, v = p - a
        nearest = min(nearest, length(v - edge * clamp(dot(v, edge) / dot(edge, edge))))
        if edge.x * v.y - edge.y * v.x < 0 { inside = false }
    }
    return (inside ? -nearest : nearest) - 0.038
}

// MARK: Свет

let key = normalize(V(-0.45, 0.75, 0.65)), fill = normalize(V(0.8, -0.35, 0.45)), view = V(0, 0, 1)

func normal(_ p: V) -> V {
    let e: Float = 0.0012
    func slope(_ d: V) -> Float { map(p + d).distance - map(p - d).distance }
    return normalize(V(slope(V(e, 0, 0)), slope(V(0, e, 0)), slope(V(0, 0, e))))
}

func occlusion(_ p: V, _ n: V) -> Float {
    var total: Float = 0, weight: Float = 1
    for i in 1...5 { let h = 0.035 * Float(i); total += (h - map(p + n * h).distance) * weight; weight *= 0.75 }
    return clamp(1 - 1.9 * total)
}

func shadow(_ p: V) -> Float {
    var t: Float = 0.03, result: Float = 1
    for _ in 0..<40 {
        let d = map(p + key * t).distance
        result = min(result, 9 * d / t)
        t += clamp(d, 0.012, 0.08)
        if d < 0.0005 || t > 1.6 { break }
    }
    return clamp(result)
}

func background(_ u: P) -> V {
    let glow = expf(-dot(u, u) * 2.2)
    return mix(hex(0x0D0C12), hex(0x24212E), clamp(0.5 + u.y * 0.6)) + hex(0x5A3FB8) * glow * 0.13
}

func pixel(_ u: P) -> V {
    var depth: Float = 0, nearest = Float.greatestFiniteMagnitude
    for _ in 0..<130 {
        let p = V(u.x, u.y, 1.2 - depth), hit = map(p)
        nearest = min(nearest, hit.distance)
        if hit.distance < 0.0006 {
            let n = normal(p), open = occlusion(p, n), lit = 0.35 + 0.65 * shadow(p)
            let diffuse = clamp(dot(n, key) * 0.72 + 0.28), shine = clamp(dot(n, normalize(key + view)))
            var color = hit.color * (0.20 + 1.15 * diffuse * lit) * open
            color += mix(ink, deep, 0.5) * clamp(dot(n, fill)) * 0.35 * open
            color += lavender * powf(1 - clamp(n.z), 2.6) * 0.55 * (0.4 + 0.6 * open)
            color += V(repeating: powf(shine, 90) * 0.75 * lit) + V(0.9, 0.86, 1) * powf(shine, 12) * 0.16 * lit
            guard hasPlayMark else { return color }
            return mix(color, V(1.5, 1.45, 1.7), clamp(0.5 - playMark(P(p.x + 0.006, p.y)) / 0.006))
        }
        depth += hit.distance * 0.9
        if depth > 2.6 { break }
    }
    return background(u) + hex(0x6A4BE0) * expf(-nearest * 14) * 0.10
}

// MARK: Картинка

func render(_ size: Int) -> CGImage {
    // Сама плитка занимает 824 из 1024 точек, остальное macOS отводит под тень.
    let side = size * 824 / 1024, edge = (size - side) / 2, samples = 3
    var data = [UInt8](repeating: 0, count: size * size * 4)
    data.withUnsafeMutableBufferPointer { buffer in
        nonisolated(unsafe) let bytes = buffer
        DispatchQueue.concurrentPerform(iterations: side) { y in
            for x in 0..<side {
                var sum = V(repeating: 0)
                for i in 0..<samples * samples {
                    let fx = (Float(x) + (Float(i % samples) + 0.5) / Float(samples)) / Float(side)
                    let fy = (Float(y) + (Float(i / samples) + 0.5) / Float(samples)) / Float(side)
                    var c = pixel(P(fx * 2 - 1, 1 - fy * 2) * 0.86)
                    // Самые яркие места смягчаем, чтобы цвет не выгорал.
                    let top = max(c.x, c.y, c.z)
                    if top > 0.72 { c *= (0.72 + 0.28 * (1 - expf(-(top - 0.72) / 0.28))) / top }
                    sum += V(powf(clamp(c.x), 1 / 2.2), powf(clamp(c.y), 1 / 2.2), powf(clamp(c.z), 1 / 2.2))
                }
                sum *= 255 / Float(samples * samples)
                let at = ((y + edge) * size + x + edge) * 4
                for (i, value) in [sum.x, sum.y, sum.z, 255].enumerated() { bytes[at + i] = UInt8(value + 0.5) }
            }
        }
    }
    let space = CGColorSpace(name: CGColorSpace.sRGB)!, info = CGImageAlphaInfo.premultipliedLast.rawValue
    let raw = CGContext(data: &data, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4, space: space, bitmapInfo: info)!.makeImage()!
    let result = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info)!
    let radius = CGFloat(side) * 0.2257
    result.addPath(CGPath(roundedRect: CGRect(x: edge, y: edge, width: side, height: side), cornerWidth: radius, cornerHeight: radius, transform: nil))
    result.clip()
    result.draw(raw, in: CGRect(x: 0, y: 0, width: size, height: size))
    return result.makeImage()!
}

let folder = URL(filePath: CommandLine.arguments[1]), master = render(1024)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.interpolationQuality = .high
        context.draw(master, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
        try NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
            .write(to: folder.appending(path: "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"))
    }
}
