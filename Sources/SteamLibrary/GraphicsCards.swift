/// Примерная мощность видеокарт: GeForce GTX 1060 = 100. Нужна, чтобы сравнить требования игры с Mac.
public enum GraphicsCards {
    private enum Family { case geforce, radeonHD, radeonRX, radeonX, vega, intel, arc }

    /// Находит в тексте все названные карты и берёт среднюю. `nil`, если ни одной не нашлось.
    public static func index(in text: String) -> Double? {
        let tokens = split(text.lowercased())
        var found: [Double] = [], family: Family?, maker = ""
        for (position, token) in tokens.enumerated() {
            let next = position + 1 < tokens.count ? tokens[position + 1] : ""
            switch token {
            case "nvidia", "geforce", "gforce", "gtx", "rtx", "gts", "gt": (family, maker) = (.geforce, "nvidia")
            case "amd", "ati", "radeon": if maker != "amd" { (family, maker) = (.radeonHD, "amd") }
            case "rx": (family, maker) = (.radeonRX, "amd")
            case "hd": family = maker == "intel" ? .intel : .radeonHD
            case "r" where ["5", "7", "9"].contains(next): (family, maker) = (.radeonRX, "amd")
            case "x" where maker == "amd" && Int(next) != nil: family = .radeonX
            case "vega": (family, maker) = (.vega, "amd")
            case "intel", "uhd": (family, maker) = (.intel, "intel")
            case "arc": (family, maker) = (.arc, "intel")
            case "iris": (family, maker) = (.intel, "intel"); found.append(next == "xe" ? 30 : 12)
            case "fx" where maker == "nvidia": found.append(0.3); family = nil
            default:
                guard let family, let number = Int(token), !["gb", "mb", "mhz", "ghz", "bit", "p", "fps", "."].contains(next) else { continue }
                if family == .geforce, (2...9).contains(number) { found.append(number < 6 ? 0.2 : number == 6 ? 1 : number == 7 ? 2.5 : 6); continue }
                guard number >= 100 || family == .vega, var value = lookup(number, family) else { continue }
                let suffix = next == "-" && position + 2 < tokens.count ? tokens[position + 2] : next
                switch suffix {
                case "ti": value = titanium[number] ?? value * 1.2
                case "super": value *= 1.13
                case "xt" where family == .radeonRX && number >= 5000: value *= 1.15
                case "x" where family == .radeonRX && number < 400: value *= 1.09
                case "m": value *= 0.6
                default: break
                }
                found.append(value)
            }
        }
        guard !found.isEmpty else { return nil }
        let sorted = found.sorted(), middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] * sorted[middle]).squareRoot()
    }

    /// Когда карта не названа, остаётся судить по её памяти.
    public static func index(memoryIn text: String) -> Double? {
        let tokens = split(text.lowercased())
        for (position, token) in tokens.enumerated() where position > 0 {
            var size = Double(tokens[position - 1]) ?? 0
            if token == "gb" { size *= 1024 } else if token != "mb" { continue }
            switch size {
            case 1..<100: return 0.4
            case 100..<200: return 1
            case 200..<400: return 3
            case 400..<900: return 7
            case 900..<1500: return 18
            case 1500..<3000: return 38
            case 3000..<5000: return 65
            case 5000..<7000: return 105
            case 7000..<40000: return 150
            default: continue
            }
        }
        return text.range(of: "integrated|intel hd|intel graphics", options: [.regularExpression, .caseInsensitive]) == nil ? nil : 8
    }

    /// «HD6570» → «hd», «6570»; «480/580» → «480», «/», «580».
    private static func split(_ text: String) -> [String] {
        var tokens: [String] = [], current = "", kind = 0
        for character in text {
            let new = character.isASCII && character.isNumber ? 1 : character.isLetter ? 2 : 0
            if new != kind || new == 0, !current.isEmpty { tokens.append(current); current = "" }
            kind = new
            if new != 0 || "-./".contains(character) { current.append(character) }
        }
        return current.isEmpty ? tokens : tokens + [current]
    }

    private static func lookup(_ number: Int, _ family: Family) -> Double? {
        let table = switch family {
        case .geforce: geforce
        case .radeonHD: radeonHD
        case .radeonRX: radeonRX
        case .radeonX: radeonX
        case .vega: vega
        case .intel: intel
        case .arc: arc
        }
        if let value = table[number] { return value }
        // «GTX 600 series» и редкие модели: ближайшая карта той же серии.
        let step = number >= 1000 ? 1000 : 100
        guard number >= 100 else { return nil }
        return table.filter { $0.key / step == number / step }.min { abs($0.key - number) < abs($1.key - number) }?.value
    }

    private static let geforce: [Int: Double] = [
        5090: 800, 5080: 560, 5000: 280, 4000: 270, 3000: 200, 2000: 175, 1600: 95, 1000: 95, 900: 65, 800: 25, 5070: 390, 5060: 240, 5050: 180,
        4090: 640, 4080: 500, 4070: 320, 4060: 205, 4050: 150,
        3090: 380, 3080: 330, 3070: 255, 3060: 170, 3050: 115,
        2080: 220, 2070: 182, 2060: 155, 1660: 117, 1650: 74, 1630: 45,
        1080: 163, 1070: 133, 1060: 100, 1050: 52, 1030: 30, 1010: 12,
        980: 110, 970: 95, 960: 60, 950: 50, 940: 20, 930: 17, 920: 13,
        780: 82, 770: 65, 760: 52, 750: 32, 740: 12, 730: 8, 720: 5, 710: 5, 700: 45,
        690: 90, 680: 62, 670: 57, 660: 44, 650: 20, 645: 14, 640: 9, 630: 6, 620: 3, 610: 2.5, 600: 25,
        590: 60, 580: 43, 570: 37, 560: 27, 555: 12, 550: 17, 540: 6, 530: 4, 520: 2.5, 500: 20,
        480: 36, 470: 30, 465: 26, 460: 23, 450: 14, 440: 6, 430: 5, 420: 3.5, 400: 14,
        295: 35, 285: 23, 280: 21, 275: 20, 260: 17, 250: 12, 240: 5, 220: 2.7, 210: 1, 200: 10,
        9800: 10, 9600: 7, 9500: 3, 9400: 1.5, 8800: 8.5, 8600: 3, 8500: 1.6, 8400: 1,
        7950: 5, 7900: 4, 7800: 3, 7600: 1.8, 7300: 0.7, 6800: 1.6, 6600: 0.8, 6200: 0.3, 5900: 0.6, 5700: 0.4, 5200: 0.2,
    ]
    private static let titanium: [Int: Double] = [
        5070: 490, 5060: 280, 4070: 395, 4060: 240, 3090: 410, 3080: 370, 3070: 270, 3060: 222, 2080: 270, 1660: 135,
        1080: 210, 1070: 150, 1050: 62, 980: 138, 780: 100, 750: 38, 660: 49, 650: 28, 560: 31, 550: 17,
    ]
    private static let radeonRX: [Int: Double] = [
        9000: 330, 7000: 260, 6000: 190, 5000: 130, 500: 85, 400: 75,
        9070: 430, 9060: 270, 7900: 440, 7800: 330, 7700: 280, 7600: 220, 6950: 380, 6900: 345, 6800: 305, 6750: 230, 6700: 215, 6650: 190, 6600: 175,
        6500: 80, 6400: 75, 5700: 180, 5600: 140, 5500: 90,
        590: 115, 580: 103, 570: 93, 560: 48, 550: 30, 480: 98, 470: 88, 460: 45,
        390: 103, 380: 72, 370: 43, 360: 32, 350: 14, 340: 12, 290: 93, 285: 70, 280: 60, 270: 48, 265: 38, 260: 27, 250: 14, 240: 10, 230: 3,
    ]
    private static let radeonHD: [Int: Double] = [
        8970: 67, 8870: 47, 8770: 30, 8670: 12, 7990: 110, 7970: 67, 7950: 58, 7900: 60, 7870: 47, 7850: 39, 7800: 43, 7790: 30, 7770: 22, 7750: 17, 7700: 20, 7000: 30,
        6990: 60, 6970: 38, 6950: 35, 6900: 36, 6870: 28, 6850: 24, 6800: 26, 6790: 17, 6770: 15, 6750: 12, 6670: 8, 6570: 6, 6450: 2.5, 6000: 17,
        5970: 45, 5870: 30, 5850: 25, 5830: 18, 5770: 15, 5750: 12, 5670: 8, 5570: 5.5, 5550: 4.5, 5450: 1.5, 5000: 12,
        4890: 19, 4870: 17, 4850: 13, 4830: 11, 4770: 11, 4670: 5, 4650: 4, 4550: 1.5, 4350: 1.2, 4000: 8,
        3870: 8, 3850: 7, 3650: 3, 3600: 2.8, 3450: 0.8, 3000: 5, 2900: 8, 2600: 2.5, 2400: 0.8,
        9800: 0.7, 9700: 0.6, 9600: 0.4, 9500: 0.4, 8500: 0.2,
    ]
    private static let radeonX: [Int: Double] = [1950: 3.8, 1900: 3.5, 1800: 2.5, 1650: 1.2, 1600: 1, 1300: 0.5, 850: 1.4, 800: 1.2, 700: 0.8, 600: 0.4, 300: 0.2]
    private static let vega: [Int: Double] = [64: 160, 56: 140, 11: 25, 10: 22, 8: 18, 7: 18, 6: 14, 3: 9]
    private static let intel: [Int: Double] = [
        770: 13, 750: 12, 730: 9, 640: 16, 630: 10.5, 620: 9.5, 610: 5, 600: 4, 530: 9, 520: 8, 510: 5,
        6000: 10, 5500: 7, 5300: 5, 5200: 13, 5100: 9, 5000: 7, 4600: 7, 4400: 5.5, 4000: 5, 3000: 3, 2500: 2.5, 2000: 1.5,
    ]
    private static let arc: [Int: Double] = [380: 75, 580: 175, 750: 185, 770: 200, 570: 210, 310: 50]
}
