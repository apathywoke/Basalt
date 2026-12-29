import Foundation
import SteamLibrary

// Проверка чтения библиотеки из терминала. Имя аккаунта не печатается.
//   steamcheck               игры, размеры, время чтения
//   steamcheck unit          разбор требований и оценка FPS
//   steamcheck store <номер> живой запрос требований в магазин
//   steamcheck fps <папка>   оценка по сохранённым ответам магазина <номер>.json
if CommandLine.arguments.dropFirst().first == "unit" { runUnitChecks() }
if CommandLine.arguments.count > 2, CommandLine.arguments[1] == "store", let id = Int(CommandLine.arguments[2]) {
    print(try await Requirements.fetch(id))
    exit(0)
}
if CommandLine.arguments.count > 2, CommandLine.arguments[1] == "fps" { printEstimates(URL(filePath: CommandLine.arguments[2])) }

let steam = Steam()
guard steam.isPresent else { print("Steam не найден"); exit(1) }
let accounts = try steam.accounts()
print("аккаунтов: \(accounts.count)")
for account in accounts {
    let start = Date()
    let games = try steam.games(for: account)
    print("игр: \(games.count), запускались: \(games.filter(\.wasPlayed).count), есть для Mac: \(games.filter { $0.platform == .mac }.count)")
    print("старых 32-битных для Mac: \(games.filter { $0.platform == .oldMac }.count), установлено на Mac: \(steam.installs().count), без обложки: \(games.filter { $0.cover == nil }.count), без фона: \(games.filter { $0.hero == nil }.count)")
    let sized = games.compactMap(\.size)
    print("размер известен у \(sized.count), вся библиотека \(sized.reduce(0, +) / 1_000_000_000) ГБ")
    print(String(format: "время чтения: %.2f с", Date().timeIntervalSince(start)))
    for game in games.sorted(by: { $0.minutesPlayed > $1.minutesPlayed }).prefix(5) {
        print("  \(game.name): \(game.minutesPlayed / 60) ч, \((game.size ?? 0) / 1_000_000) МБ")
    }
}
