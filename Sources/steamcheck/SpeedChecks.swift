import Foundation
@testable import SteamLibrary

func printEstimates(_ folder: URL) -> Never {
    let mac = MacGraphics(chip: "Apple M2", cores: 8)
    let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "json" }
    var known = 0, total = 0
    for file in files.sorted(by: { $0.path < $1.path }) {
        guard let id = Int(file.deletingPathExtension().lastPathComponent), let data = try? Data(contentsOf: file) else { continue }
        guard let requirements = Requirements.parse(data, id: id) else { print(id, "ответ не разобран"); continue }
        total += 1
        let name = ((((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?[String(id)] as? [String: Any])?["data"] as? [String: Any])?["name"] as? String ?? "нет в магазине"
        guard let need = GraphicsNeed(requirements) else { print("\(name.prefix(26)) | нет оценки | \(requirements.minimum ?? "-")"); continue }
        known += 1
        let fps = SpeedEstimate.fps(need, mac: mac, isNative: false, screen: (1710, 1112))
        print("\(name.prefix(26)) | \(fps) к/с | \(String(format: "%.1f", need.index)) \(need.basis) dx\(requirements.directX ?? 0) | \(need.source.prefix(110))")
    }
    print("оценка есть у \(known) из \(total)")
    exit(0)
}

func runUnitChecks() -> Never {
    var failures = 0
    func check(_ name: String, _ passed: Bool) {
        print(passed ? "OK    " : "ОШИБКА", name)
        if !passed { failures += 1 }
    }
    func index(_ text: String) -> Double { GraphicsCards.index(in: text) ?? 0 }
    check("карта слитно с номером", index("Nvidia GT540") == 6 && index("AMD Radeon HD6570") == 6)
    check("Ti и Super", index("GTX 1080Ti") == 210 && index("RTX 2060 Super") > index("RTX 2060"))
    check("RX и HD не путаются", index("AMD Radeon RX 5700") > 100 && index("ATI Radeon HD 5700") < 20)
    check("Intel HD отличается от Radeon HD", index("Intel HD 4000") == 5 && index("AMD HD 4870") == 17)
    check("номер через дробь", index("nVidia GeForce 480/580 GTX") > 36 && index("nVidia GeForce 480/580 GTX") < 43)
    check("серия вместо модели", index("NVIDIA GeForce 900 series") == 65 && index("HD 6XXX") == 0)
    check("память не принимается за карту", index("Video card with 512 MB, 800 MHz") == 0 && index("NVIDIA & AMD (2GB VRAM)") == 0)
    check("оценка по памяти", GraphicsCards.index(memoryIn: "NVIDIA & AMD (2GB VRAM)") == 38 && GraphicsCards.index(memoryIn: "Any") == nil)
    let page = #"{"1":{"success":true,"data":{"pc_requirements":{"minimum":"<strong>Minimum:</strong><br><ul class=\"bb_ul\"><li><strong>Graphics:</strong> NVIDIA&reg; GTX 560<br></li><li><strong>DirectX:</strong> Version 9.0c<br></li></ul>","recommended":"<ul><li><strong>Video Card:</strong> GTX 660 Ti 2GB</li></ul>"}}}}"#
    let parsed = Requirements.parse(Data(page.utf8), id: 1)
    check("страница магазина", parsed?.minimum == "NVIDIA GTX 560" && parsed?.recommended == "GTX 660 Ti 2GB" && parsed?.directX == 9)
    check("пустые требования", Requirements.parse(Data(#"{"1":{"success":true,"data":{"pc_requirements":[]}}}"#.utf8), id: 1)?.minimum == nil)
    check("игры нет в магазине", Requirements.parse(Data(#"{"1":{"success":false}}"#.utf8), id: 1)?.recommended == nil)
    check("чужой ответ не принимается", Requirements.parse(Data("null".utf8), id: 1) == nil && Requirements.parse(Data("<html>".utf8), id: 1) == nil)
    let need = GraphicsNeed(Requirements(minimum: "GTX 560", recommended: "GTX 660 Ti", directX: 10))!
    let m2 = MacGraphics(chip: "Apple M2", cores: 8), m4max = MacGraphics(chip: "Apple M4 Max", cores: 40), screen = (width: 1710.0, height: 1112.0)
    let fps = SpeedEstimate.fps(need, mac: m2, isNative: false, screen: screen)
    // Замеры CASE на этом Mac: 34 к/с на тяжёлых настройках, 121–125 на лёгких.
    check("CASE на M2 между замерами: \(fps)", need.basis == .recommended && (34...121).contains(fps))
    check("родная версия и мощный Mac быстрее", SpeedEstimate.fps(need, mac: m2, isNative: true, screen: screen) > fps && SpeedEstimate.fps(need, mac: m4max, isNative: false, screen: screen) > fps * 3)
    check("на большем экране медленнее", SpeedEstimate.fps(need, mac: m2, isNative: false, screen: (2560, 1664)) < fps)
    check("без требований оценки нет", GraphicsNeed(Requirements(minimum: "OpenGL 3.0", directX: 9)) == nil)
    let node = { (text: String) in try? VDFText.parse(Data(text.utf8)) }
    let depots = node(#"""
    "1" { "config" { "oslist" "windows" "osarch" "64" } "manifests" { "public" { "size" "1000" } } }
    "2" { "config" { "oslist" "windows" "osarch" "32" } "manifests" { "public" { "size" "900" } } }
    "3" { "config" { "oslist" "macos" } "manifests" { "public" { "size" "700" } } }
    "4" { "manifests" { "public" { "size" "50" } } }
    "5" { "config" { "language" "german" } "manifests" { "public" { "size" "5000" } } }
    "6" { "dlcappid" "9" "manifests" { "public" { "size" "7000" } } }
    "7" { "depotfromapp" "228980" "manifests" { "public" { "size" "8000" } } }
    "branches" { "public" { "buildid" "5" } }
    """#)
    check("размер для Windows", Steam.installSize(depots, system: "windows") == 1050)
    check("размер для Mac", Steam.installSize(depots, system: "macos") == 750)
    check("размер неизвестен", Steam.installSize(nil, system: "windows") == nil)
    exit(failures == 0 ? 0 : 1)
}
