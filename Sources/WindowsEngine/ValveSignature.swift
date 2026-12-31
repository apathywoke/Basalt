import CryptoKit
import Foundation
import Security

/// Проверяет, что программу Windows подписала Valve (подпись Authenticode) и что после этого её не меняли.
///
/// `CMSDecoder` для этого не годится: внутри Authenticode лежит не OCTET STRING, как требует CMS, а SEQUENCE, и он
/// отвечает errSecUnknownFormat. Поэтому структуру разбираем сами, а подписи и сертификаты проверяют SecKey и SecTrust.
///
/// Доверие. Корень Valve (DigiCert Trusted Root G4) macOS знает и допускает для подписи программ, закреплять его ключ
/// не нужно. Годятся только корни самой macOS: добавленный на Mac прокси или антивирусом мог бы выпустить «Valve Corp.».
///
/// Сроки. Сертификат живёт года три, а файл Valve раздаёт дольше: нынешний подписан в мае 2024, а сертификат истёк в
/// октябре. Как и Windows, проверяем сертификат на день подписи, но только если этот день заверила служба времени со
/// своей подписью и доверенным сертификатом. Без отметки сертификат должен действовать сегодня, с неверной отметкой файл
/// не принимаем совсем.
///
/// Сети не нужно, поэтому отзыв сертификата виден лишь тогда, когда о нём уже знает macOS.
///
/// В таблице бывают лишние сертификаты, не нужные для цепочки. Как и Windows, мы на них не смотрим: ни на что не влияют.
enum ValveSignature {
    /// На каком шаге проверка не прошла.
    enum Flaw: String, Error {
        case program = "это не целая программа Windows"
        case table = "подписи нет или она не в конце файла"
        case format = "подпись не разобрать"
        case digest = "файл изменён после подписи"
        case signature = "подпись не сходится"
        case time = "отметка времени не сходится"
        case chain = "сертификату нет доверия"
        case signer = "подписала не Valve"
    }

    /// Точное поле O в сертификате Valve.
    static let organisation = "Valve Corp."

    static func isValid(_ data: Data) -> Bool {
        do {
            try verify(data)
            return true
        } catch {
            Journal.shared.fail("загрузка", "подпись Valve: \(error.rawValue)")
            return false
        }
    }

    static func verify(_ data: Data) throws(Flaw) {
        let program = try Program(data), signed = try SignedData(program.signature)
        // Content: { { тип, сведения }, { алгоритм, хеш файла } }.
        let content = signed.content, parts = try content.children()
        guard signed.type == OID.indirectData, content.tag == 0x30, parts.count == 2 else { throw .format }
        let subject = try parts[0].children(), digest = try Digest(imprint: parts[1])
        guard subject.first?.oid == OID.peImage else { throw .format }
        guard digest.value == digest.hash.sum(program.covered) else { throw .digest }

        let signer = try signed.signer.verified(content: content.body, type: signed.type, by: signed.certificates, or: .signature)
        let day = try timestamp(of: signed.signer, certificates: signed.certificates)
        // Метка lifetimeSigning: подпись живёт не дольше сертификата, даже если есть отметка времени.
        let date = signer.usages.contains(OID.lifetimeSigning) ? Date() : day ?? Date()
        try signer.trust(for: OID.codeSigning, kSecPolicyAppleCodeSigning, with: signed.certificates, at: date, or: .chain)
        guard signer.organisations == [organisation] else { throw .signer }
    }

    /// День подписи, заверенный службой времени: по-старому (подпись внутри подписи) или по RFC 3161.
    private static func timestamp(of signer: Signer, certificates: [Certificate]) throws(Flaw) -> Date? {
        let old = try signer.outer(OID.countersignature), new = try signer.outer(OID.timestampToken)
        guard old.count + new.count <= 1 else { throw .time }
        let date: Date, authority: Certificate, helpers: [Certificate]
        if let old = old.first {
            let stamp = try Signer(old)
            (authority, helpers) = (try stamp.verified(content: signer.signature, type: OID.data, by: certificates, or: .time), certificates)
            guard let time = try stamp.inner(OID.signingTime)?.date else { throw .time }
            date = time
        } else if let new = new.first {
            let stamp = try SignedData(new)
            guard stamp.type == OID.timestampInfo, stamp.content.tag == 0x04 else { throw .time }
            (authority, helpers) = (try stamp.signer.verified(content: stamp.content.body, type: stamp.type, by: stamp.certificates, or: .time), stamp.certificates)
            // TSTInfo: версия, правила, что заверено, номер, время.
            let info = try DER(only: stamp.content.body).children()
            guard info.count >= 5, let time = info[4].date else { throw .time }
            let digest = try Digest(imprint: info[2])
            guard digest.value == digest.hash.sum([Data(signer.signature)]) else { throw .time }
            date = time
        } else { return nil }
        // День запаса: часы на Mac могут отставать.
        guard date.timeIntervalSinceNow < 86_400 else { throw .time }
        try authority.trust(for: OID.timeStamping, kSecPolicyAppleTimeStamping, with: helpers, at: date, or: .time)
        return date
    }
}

private enum OID {
    static let data: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x07, 0x01]
    static let signedData: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x07, 0x02]
    static let contentType: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x09, 0x03]
    static let messageDigest: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x09, 0x04]
    static let signingTime: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x09, 0x05]
    static let countersignature: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x09, 0x06]
    static let timestampInfo: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x09, 0x10, 0x01, 0x04]
    // Свои номера Microsoft: 1.3.6.1.4.1.311.…
    static let indirectData: [UInt8] = [0x2B, 0x06, 0x01, 0x04, 0x01, 0x82, 0x37, 0x02, 0x01, 0x04]
    static let peImage: [UInt8] = [0x2B, 0x06, 0x01, 0x04, 0x01, 0x82, 0x37, 0x02, 0x01, 0x0F]
    static let timestampToken: [UInt8] = [0x2B, 0x06, 0x01, 0x04, 0x01, 0x82, 0x37, 0x03, 0x03, 0x01]
    static let lifetimeSigning: [UInt8] = [0x2B, 0x06, 0x01, 0x04, 0x01, 0x82, 0x37, 0x0A, 0x03, 0x0D]
    static let organisation: [UInt8] = [0x55, 0x04, 0x0A]
    static let extendedUsage: [UInt8] = [0x55, 0x1D, 0x25]
    static let codeSigning: [UInt8] = [0x2B, 0x06, 0x01, 0x05, 0x05, 0x07, 0x03, 0x03]
    static let timeStamping: [UInt8] = [0x2B, 0x06, 0x01, 0x05, 0x05, 0x07, 0x03, 0x08]
}

/// Файл PE: что в нём покрыто подписью и где сама подпись.
private struct Program {
    let covered: [Data], signature: ArraySlice<UInt8>

    init(_ data: Data) throws(ValveSignature.Flaw) {
        func number(_ at: Int, _ size: Int) throws(ValveSignature.Flaw) -> Int {
            guard at >= 0, at + size <= data.count else { throw .program }
            return (0..<size).reduce(0) { $0 | Int(data[data.startIndex + at + $1]) << (8 * $1) }
        }
        func piece(_ range: Range<Int>) -> Data { data[data.startIndex + range.lowerBound..<data.startIndex + range.upperBound] }

        let header = try number(0x3C, 4), optional = header + 24
        guard try number(0, 2) == 0x5A4D, header >= 0x40, try number(header, 4) == 0x4550 else { throw .program }
        let directories: Int
        switch try number(optional, 2) {
        case 0x10B: directories = optional + 96
        case 0x20B: directories = optional + 112
        default: throw .program
        }
        // Пятая запись каталога: таблица сертификатов. Для неё одной адрес считается от начала файла.
        let checksum = optional + 64, entry = directories + 32
        guard try number(directories - 4, 4) > 4, try number(header + 20, 2) >= entry + 8 - optional else { throw .table }
        let start = try number(entry, 4), size = try number(entry + 4, 4)
        // Таблица должна доходить ровно до конца файла: всё после неё подпись не покрывает.
        guard start % 8 == 0, start >= max(entry + 8, try number(optional + 60, 4)), size > 8, start + size == data.count else { throw .table }
        // Одна запись WIN_CERTIFICATE с PKCS#7. Добивка до 8 байт обязана быть нулевой, иначе в ней можно что-то спрятать.
        let length = try number(start, 4)
        guard length > 8, (length + 7) / 8 * 8 == size, try number(start + 4, 2) == 0x200, try number(start + 6, 2) == 2 else { throw .table }
        var rest = [UInt8](piece(start + 8..<data.count))[...]
        signature = try DER(&rest).whole
        guard rest.count < 16, rest.allSatisfy({ $0 == 0 }) else { throw .table }
        // Берём файл подряд, а не по секциям: так под хеш попадает и всё, что лежит между ними.
        covered = [piece(0..<checksum), piece(checksum + 4..<entry), piece(entry + 8..<start)]
    }
}

/// Одно значение DER. Длины сверяются с тем, что есть на самом деле, поэтому испорченные данные дают ошибку, а не сбой.
private struct DER {
    let tag: UInt8, body: ArraySlice<UInt8>, whole: ArraySlice<UInt8>

    init(_ bytes: inout ArraySlice<UInt8>) throws(ValveSignature.Flaw) {
        let start = bytes.startIndex
        guard bytes.count >= 2, bytes[start] & 0x1F != 0x1F else { throw .format }
        var length = Int(bytes[start + 1]), at = start + 2
        if length >= 0x80 {
            let size = length - 0x80
            guard 1...4 ~= size, bytes.endIndex - at >= size else { throw .format }
            length = bytes[at..<at + size].reduce(0) { $0 << 8 | Int($1) }
            at += size
            guard length >= 0x80, size == 1 || length >> (8 * (size - 1)) > 0 else { throw .format }
        }
        guard bytes.endIndex - at >= length else { throw .format }
        (tag, body, whole) = (bytes[start], bytes[at..<at + length], bytes[start..<at + length])
        bytes = bytes[(at + length)...]
    }

    init(only bytes: ArraySlice<UInt8>) throws(ValveSignature.Flaw) {
        var rest = bytes
        try self.init(&rest)
        guard rest.isEmpty else { throw .format }
    }

    func children() throws(ValveSignature.Flaw) -> [DER] {
        guard tag & 0x20 != 0 else { throw .format }
        var rest = body, found: [DER] = []
        while !rest.isEmpty { found.append(try DER(&rest)) }
        return found
    }

    var oid: [UInt8]? { tag == 0x06 ? Array(body) : nil }

    /// UTCTime или GeneralizedTime, только по Гринвичу.
    var date: Date? {
        let text = String(decoding: body, as: UTF8.self)
        guard tag == 0x17 || tag == 0x18, text.last == "Z" else { return nil }
        let digits = text.dropLast().prefix { $0 != "." }.utf8.map { Int($0) - 48 }, century = tag == 0x18 ? 2 : 0
        guard digits.count == 12 + century, digits.allSatisfy({ 0...9 ~= $0 }) else { return nil }
        let pairs = stride(from: 0, to: digits.count, by: 2).map { digits[$0] * 10 + digits[$0 + 1] }
        let year = century > 0 ? pairs[0] * 100 + pairs[1] : pairs[0] + (pairs[0] < 50 ? 2000 : 1900), rest = pairs.suffix(5).map { $0 }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar.date(from: DateComponents(year: year, month: rest[0], day: rest[1], hour: rest[2], minute: rest[3], second: rest[4]))
    }
}

/// SHA-1 и MD5 сюда не входят намеренно: под них можно подобрать другой файл.
private enum Hash {
    case sha256, sha384, sha512

    init(_ algorithm: DER) throws(ValveSignature.Flaw) {
        switch try algorithm.children().first?.oid {
        case [0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x01]: self = .sha256
        case [0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x02]: self = .sha384
        case [0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x03]: self = .sha512
        default: throw .format
        }
    }

    func sum(_ pieces: [Data]) -> [UInt8] {
        func run<Function: HashFunction>(_ start: Function) -> [UInt8] {
            var function = start
            for piece in pieces { function.update(data: piece) }
            return Array(function.finalize())
        }
        return switch self {
        case .sha256: run(SHA256())
        case .sha384: run(SHA384())
        case .sha512: run(SHA512())
        }
    }

    /// Способ подписи. Названный в ней хеш обязан быть тем же, иначе его можно было бы подменить.
    func algorithm(_ identifier: DER) throws(ValveSignature.Flaw) -> SecKeyAlgorithm {
        let rsa: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01], ecdsa: [UInt8] = [0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x04, 0x03]
        let oid = try identifier.children().first?.oid
        return switch (self, oid) {
        case (.sha256, rsa + [1]), (.sha256, rsa + [11]): .rsaSignatureMessagePKCS1v15SHA256
        case (.sha384, rsa + [1]), (.sha384, rsa + [12]): .rsaSignatureMessagePKCS1v15SHA384
        case (.sha512, rsa + [1]), (.sha512, rsa + [13]): .rsaSignatureMessagePKCS1v15SHA512
        case (.sha256, ecdsa + [2]): .ecdsaSignatureMessageX962SHA256
        case (.sha384, ecdsa + [3]): .ecdsaSignatureMessageX962SHA384
        case (.sha512, ecdsa + [4]): .ecdsaSignatureMessageX962SHA512
        default: throw .format
        }
    }
}

private struct Digest {
    let hash: Hash, value: [UInt8]

    init(imprint: DER) throws(ValveSignature.Flaw) {
        let parts = try imprint.children()
        guard parts.count == 2, parts[1].tag == 0x04 else { throw .format }
        (hash, value) = (try Hash(parts[0]), Array(parts[1].body))
    }
}

/// PKCS#7 SignedData с одной подписью.
private struct SignedData {
    let type: [UInt8], content: DER, certificates: [Certificate], signer: Signer

    init(_ bytes: ArraySlice<UInt8>) throws(ValveSignature.Flaw) { try self.init(DER(only: bytes)) }

    init(_ message: DER) throws(ValveSignature.Flaw) {
        let outer = try message.children()
        guard outer.count == 2, outer[0].oid == OID.signedData, outer[1].tag == 0xA0 else { throw .format }
        // Версия, хеши, содержимое, сертификаты [0], иногда списки отзыва [1], подписи.
        let parts = try DER(only: outer[1].body).children()
        guard parts.count >= 5, parts[3].tag == 0xA0, let last = parts.last, last.tag == 0x31 else { throw .format }
        let inside = try parts[2].children(), signers = try last.children()
        guard inside.count == 2, let type = inside[0].oid, inside[1].tag == 0xA0, signers.count == 1 else { throw .format }
        (self.type, content, signer) = (type, try DER(only: inside[1].body), try Signer(signers[0]))
        var certificates: [Certificate] = []
        for item in try parts[3].children() { certificates.append(try Certificate(item)) }
        self.certificates = certificates
    }
}

private struct Signer {
    let signature: ArraySlice<UInt8>
    private let issuer: DER, serial: DER, hash: Hash, algorithm: SecKeyAlgorithm, attributes: DER, unsigned: [DER]

    init(_ info: DER) throws(ValveSignature.Flaw) {
        let parts = try info.children()
        guard 6...7 ~= parts.count, parts[3].tag == 0xA0, parts[5].tag == 0x04 else { throw .format }
        let identity = try parts[1].children()
        guard identity.count == 2 else { throw .format }
        (issuer, serial, attributes, signature) = (identity[0], identity[1], parts[3], parts[5].body)
        hash = try Hash(parts[2])
        algorithm = try hash.algorithm(parts[4])
        if parts.count == 7 {
            guard parts[6].tag == 0xA1 else { throw .format }
            unsigned = try parts[6].children()
        } else { unsigned = [] }
    }

    private static func values(_ oid: [UInt8], in attributes: [DER]) throws(ValveSignature.Flaw) -> [DER] {
        var found: [DER] = []
        for attribute in attributes {
            let parts = try attribute.children()
            guard parts.count == 2, parts[1].tag == 0x31 else { throw .format }
            if parts[0].oid == oid { found += try parts[1].children() }
        }
        return found
    }

    /// Свойство под подписью. Второе такое же недопустимо: неясно, какому верить.
    func inner(_ oid: [UInt8]) throws(ValveSignature.Flaw) -> DER? {
        let found = try Self.values(oid, in: attributes.children())
        guard found.count <= 1 else { throw .format }
        return found.first
    }

    /// Свойства вне подписи: сами по себе ничего не доказывают.
    func outer(_ oid: [UInt8]) throws(ValveSignature.Flaw) -> [DER] { try Self.values(oid, in: unsigned) }

    /// Сертификат, чьим ключом это подписано. Доверие к нему проверяется отдельно.
    func verified(content: ArraySlice<UInt8>, type: [UInt8], by certificates: [Certificate], or flaw: ValveSignature.Flaw) throws(ValveSignature.Flaw) -> Certificate {
        guard try inner(OID.contentType)?.oid == type, let digest = try inner(OID.messageDigest), digest.tag == 0x04,
              Array(digest.body) == hash.sum([Data(content)]),
              let owner = certificates.first(where: { $0.issuer == issuer.whole && $0.serial == serial.whole }),
              let key = SecCertificateCopyKey(owner.certificate) else { throw flaw }
        // Подписан набор свойств с обычной меткой SET, а в файле у него метка [0].
        let message = Data([0x31] + attributes.whole.dropFirst())
        guard SecKeyVerifySignature(key, algorithm, message as CFData, Data(signature) as CFData, nil) else { throw flaw }
        return owner
    }
}

private struct Certificate {
    let certificate: SecCertificate, issuer: ArraySlice<UInt8>, serial: ArraySlice<UInt8>
    let organisations: [String], usages: [[UInt8]]

    init(_ value: DER) throws(ValveSignature.Flaw) {
        guard value.tag == 0x30, let certificate = SecCertificateCreateWithData(nil, Data(value.whole) as CFData),
              let fields = try value.children().first?.children(), fields.count >= 7, fields[0].tag == 0xA0 else { throw .format }
        // Версия, номер, алгоритм, кто выдал, срок, кому выдан, ключ, дальше необязательное; расширения под меткой [3].
        (self.certificate, serial, issuer) = (certificate, fields[1].whole, fields[3].whole)
        var organisations: [String] = [], usages: [[UInt8]] = []
        for group in try fields[5].children() {
            for pair in try group.children() {
                let parts = try pair.children()
                guard parts.count == 2 else { throw .format }
                if parts[0].oid == OID.organisation { organisations.append(String(decoding: parts[1].body, as: UTF8.self)) }
            }
        }
        if let extensions = fields.last, extensions.tag == 0xA3 {
            for item in try DER(only: extensions.body).children() {
                let parts = try item.children()
                guard parts.first?.oid == OID.extendedUsage, let list = parts.last else { continue }
                usages += try DER(only: list.body).children().compactMap(\.oid)
            }
        }
        (self.organisations, self.usages) = (organisations, usages)
    }

    /// Ведёт ли цепочка к корню macOS и можно ли этим сертификатом подписывать такое.
    func trust(for usage: [UInt8], _ policy: CFString, with others: [Certificate], at date: Date, or flaw: ValveSignature.Flaw) throws(ValveSignature.Flaw) {
        var trust: SecTrust?, anchors: CFArray?
        guard usages.contains(usage), let policy = SecPolicyCreateWithProperties(policy, nil),
              SecTrustCreateWithCertificates([certificate] + others.map(\.certificate) as CFArray, policy, &trust) == errSecSuccess, let trust,
              SecTrustSetNetworkFetchAllowed(trust, false) == errSecSuccess,
              SecTrustSetVerifyDate(trust, date as CFDate) == errSecSuccess, SecTrustEvaluateWithError(trust, nil),
              let root = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.last,
              SecTrustCopyAnchorCertificates(&anchors) == errSecSuccess, let anchors = anchors as? [SecCertificate],
              anchors.contains(where: { SecCertificateCopyData($0) == SecCertificateCopyData(root) }) else { throw flaw }
    }
}
