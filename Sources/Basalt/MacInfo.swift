import Foundation
import IOKit
import Metal
import SteamLibrary

struct MacInfo {
    let chip: String
    let performanceCores: Int
    let efficiencyCores: Int
    let memory: String
    let supportsMetal4: Bool
    let system: String
    let graphicsCores: Int

    static let current: MacInfo = {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return MacInfo(
            chip: text("machdep.cpu.brand_string") ?? "Apple silicon",
            performanceCores: number("hw.perflevel0.physicalcpu"),
            efficiencyCores: number("hw.perflevel1.physicalcpu"),
            memory: Int64(ProcessInfo.processInfo.physicalMemory).formatted(.byteCount(style: .memory)),
            supportsMetal4: MTLCreateSystemDefaultDevice()?.supportsFamily(.metal4) ?? false,
            system: "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)",
            graphicsCores: countGraphicsCores()
        )
    }()

    var graphics: MacGraphics { MacGraphics(chip: chip, cores: graphicsCores) }

    private static func countGraphicsCores() -> Int {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AGXAccelerator"))
        guard service != 0 else { return 8 }
        defer { IOObjectRelease(service) }
        return IORegistryEntryCreateCFProperty(service, "gpu-core-count" as CFString, nil, 0)?.takeRetainedValue() as? Int ?? 8
    }

    private static func text(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 1 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
    }

    private static func number(_ name: String) -> Int {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname(name, &value, &size, nil, 0) == 0 ? Int(value) : 0
    }
}
