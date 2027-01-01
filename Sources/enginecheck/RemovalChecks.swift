import Foundation
@testable import WindowsEngine

/// Удаление на выдуманной библиотеке: убираем своё и не трогаем чужое.
@MainActor func checkRemoval(_ check: @MainActor (String, Bool) -> Void) async throws {
    let files = FileManager.default, root = URL.temporaryDirectory.appending(path: "basalt-removal-\(UUID().uuidString)"), home = EngineHome(root: root), bin = root.appending(path: "bin")
    defer { try? files.removeItem(at: root) }
    func put(_ base: URL, _ path: String, _ text: String = "данные") throws {
        let file = base.appending(path: path)
        try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
    }
    func has(_ base: URL, _ path: String) -> Bool { files.fileExists(atPath: base.appending(path: path).path) }
    let common = home.steam.appending(path: "steamapps/common"), person = home.drive.appending(path: "users/me"), library = home.steam.appending(path: "steamapps")
    func install(_ id: Int, _ folder: String) throws { try put(library, "appmanifest_\(id).acf"); try put(common, "\(folder)/game.exe") }
    /// Так делает Steam: стирает своё, а созданное игрой оставляет.
    func steamRemoves(_ id: Int, _ folder: String) throws { try files.removeItem(at: library.appending(path: "appmanifest_\(id).acf")); try files.removeItem(at: common.appending(path: "\(folder)/game.exe")) }
    let trash: @Sendable (URL) throws -> URL? = { url in
        let target = bin.appending(path: url.lastPathComponent)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: url, to: target)
        return target
    }
    for (id, folder) in [(1, "Case"), (2, "Cryo"), (3, "Other")] { try install(id, folder) }
    try put(common, "Case/Case_Data/app.info", "Walnut LLC\nCASE: Two")
    try put(common, "Case/installscript.vdf")
    try put(common, "Cryo/save/slot1.sav")
    try put(person, "AppData/LocalLow/Walnut LLC/CASE_ Two/save.dat")
    try put(person, "AppData/LocalLow/Walnut LLC/Third Game/save.dat")
    try put(person, "Documents/My Games/Cryo/options.ini")
    try put(person, "Documents/Cryogen/letter.txt")
    try put(person, "Saved Games/Other/save.dat")
    try put(home.steam, "userdata/77/1/remote/cloud.sav")
    try put(library, "shadercache/1/cache.bin")
    try put(library, "shadercache/3/cache.bin")

    let game = GameLeftovers(id: 1, name: "CASE: Two", folder: "Case", home: home), cry = GameLeftovers(id: 2, name: "Cryo", folder: "Cryo", home: home)
    check("сохранения Unity найдены, соседняя игра того же издателя нет", game.saves == ["users/me/AppData/LocalLow/Walnut LLC/CASE_ Two"] && game.savesSize > 0)
    check("облако замечено", game.isInCloud && !cry.isInCloud)
    check("похожее название не берём", cry.saves == ["users/me/Documents/My Games/Cryo"])
    try put(person, "Documents/ABC/work.txt")
    check("слишком короткое название не ищем", GameLeftovers(id: 8, name: "ABC", folder: "ABC", home: home).saves.isEmpty)
    check("общие папки игрой не считаем", GameLeftovers(id: 9, name: "Steam", folder: "Steam", home: home).saves.isEmpty && GameLeftovers(id: 9, name: "..", folder: "../..", home: home).saves.isEmpty)

    var refused = false
    do { _ = try await game.sweep(home, isClean: true, others: [], trash: trash) } catch { refused = true }
    check("пока игра стоит, ничего не убираем", refused && has(person, "AppData/LocalLow/Walnut LLC/CASE_ Two/save.dat"))

    try steamRemoves(2, "Cryo")
    _ = try await cry.sweep(home, isClean: false, others: ["Case", "Other"], trash: trash)
    check("«Только игру»: сохранения на месте, даже в папке игры", has(common, "Cryo/save/slot1.sav") && has(person, "Documents/My Games/Cryo/options.ini") && !files.fileExists(atPath: bin.path))
    let box = try await cry.sweep(home, isClean: true, others: ["Case", "Other"], trash: trash)
    check("«Начисто»: всё в Корзине и ничего не потеряно", box.map { has($0, "Game folder/save/slot1.sav") && has($0, "users/me/Documents/My Games/Cryo/options.ini") } == true && !has(common, "Cryo") && !has(person, "Documents/My Games/Cryo"))
    check("чужие документы целы", has(person, "Documents/Cryogen/letter.txt"))

    try steamRemoves(1, "Case")
    try files.removeItem(at: common.appending(path: "Case/Case_Data"))
    _ = try await game.sweep(home, isClean: false, others: ["Other"], trash: trash)
    check("пустая папка и временные файлы убраны", !has(common, "Case") && !has(library, "shadercache/1") && has(library, "shadercache/3"))
    _ = try await game.sweep(home, isClean: true, others: ["Other"], trash: trash)
    check("облако и соседняя игра целы", has(home.steam, "userdata/77/1/remote/cloud.sav") && has(person, "AppData/LocalLow/Walnut LLC/Third Game/save.dat") && !has(person, "AppData/LocalLow/Walnut LLC/CASE_ Two"))
    check("другие игры целы", has(common, "Other/game.exe") && has(person, "Saved Games/Other/save.dat"))

    // Папка документов ведёт наружу, в документы самого Mac.
    let outside = root.appending(path: "Mac")
    try put(outside, "Linked/precious.txt")
    try files.createSymbolicLink(at: person.appending(path: "AppData/Local"), withDestinationURL: outside)
    check("за ссылкой наружу не ходим", GameLeftovers(id: 5, name: "Linked", folder: "Linked", home: home).saves.isEmpty && has(outside, "Linked/precious.txt"))
    try files.removeItem(at: library)
    check("список игр не читается: удалённой игру не считаем", !game.isGone(home))
}
