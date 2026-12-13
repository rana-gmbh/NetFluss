import CommonCrypto
import CryptoKit
import Foundation

// Settings profile: one `.netfluss` file that carries a NetFluss setup to another
// computer, Mac or Windows. The format is specified in docs/SETTINGS-PROFILE.md;
// the Windows port reads and writes the same file. Everything here is pure logic
// over a `SettingsProfileContext`, so tests run it against fakes.

// MARK: - Sections

enum SettingsProfileSection: String, Codable, CaseIterable, Sendable {
    case settings
    case dns
    case vpn
    case history

    var title: String {
        switch self {
        case .settings: return L10n.text("Settings and appearance")
        case .dns: return L10n.text("DNS presets and rules")
        case .vpn: return L10n.text("VPN profiles and passwords")
        case .history: return L10n.text("Usage history and speed tests")
        }
    }
}

// MARK: - Errors

enum SettingsProfileError: Error, Equatable, LocalizedError {
    case notAProfile
    case newerVersion
    case wrongPassword
    case passwordRequired
    case unsupportedEncryption

    var errorDescription: String? {
        switch self {
        case .notAProfile: return L10n.text("This file isn't a NetFluss settings file.")
        case .newerVersion: return L10n.text("This file was made by a newer version of NetFluss.")
        case .wrongPassword, .unsupportedEncryption: return L10n.text("Wrong password or damaged file.")
        case .passwordRequired: return L10n.text("Enter the password for this file.")
        }
    }
}

// MARK: - JSON values for the settings block

/// A JSON scalar or array, as the settings block holds them.
enum ProfileValue: Codable, Equatable, Sendable {
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([ProfileValue])
    case null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null; return }
        if let value = try? container.decode(Bool.self) { self = .bool(value); return }
        if let value = try? container.decode(Double.self) { self = .number(value); return }
        if let value = try? container.decode(String.self) { self = .string(value); return }
        if let value = try? container.decode([ProfileValue].self) { self = .array(value); return }
        // Objects and anything else: unknown to version 1, kept out of the way.
        self = .null
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .bool(let value): try container.encode(value)
        case .number(let value):
            // Whole numbers go out as integers, so `3` doesn't read as `3.0`.
            if value.rounded() == value, abs(value) < 1e15 {
                try container.encode(Int64(value))
            } else {
                try container.encode(value)
            }
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }

    var stringArray: [String]? {
        guard case .array(let items) = self else { return nil }
        var result: [String] = []
        for item in items {
            guard case .string(let string) = item else { return nil }
            result.append(string)
        }
        return result
    }
}

// MARK: - File model

struct SettingsProfileEnvelope: Codable, Sendable {
    static let formatName = "netfluss-profile"
    static let currentVersion = 1

    var format: String
    var version: Int
    var createdAt: Date
    var platform: String
    var appVersion: String?
    var sections: [String]
    var payload: SettingsProfilePayload?
    var encryption: SettingsProfileEncryption?
    var ciphertext: String?

    /// Sections this build knows, in file order.
    var knownSections: [SettingsProfileSection] {
        sections.compactMap(SettingsProfileSection.init(rawValue:))
    }

    var isEncrypted: Bool { encryption != nil }
}

struct SettingsProfileEncryption: Codable, Equatable, Sendable {
    var kdf: String
    var iterations: Int
    var salt: String
    var cipher: String
    var nonce: String
}

struct SettingsProfilePayload: Codable, Equatable, Sendable {
    var settings: [String: ProfileValue]?
    var macos: [String: ProfileValue]?
    var windows: [String: ProfileValue]?
    var adapters: ProfileAdapters?
    var dns: ProfileDNS?
    var vpn: ProfileVPN?
    var credentials: ProfileCredentials?
    var history: ProfileHistory?
}

struct ProfileAdapters: Codable, Equatable, Sendable {
    struct Item: Codable, Equatable, Sendable {
        var id: String
        var displayName: String
        var customName: String?
        var hidden: Bool
    }

    var platform: String
    var items: [Item]
    var order: [String]
}

struct ProfileDNS: Codable, Equatable, Sendable {
    struct Preset: Codable, Equatable, Sendable {
        var id: String
        var name: String
        var servers: [String]
        var transport: String?
        var endpoint: String?
    }

    struct Rule: Codable, Equatable, Sendable {
        var id: String
        var ssid: String
        var bssid: String?
        var presetId: String
        var enabled: Bool
    }

    var customPresets: [Preset]
    var presetNames: [String: String]
    var hiddenPresets: [String]
    var presetOrder: [String]
    var autoSwitchEnabled: Bool
    var rules: [Rule]
    var fallbackPresetId: String
}

struct ProfileVPN: Codable, Equatable, Sendable {
    struct Server: Codable, Equatable, Sendable {
        var id: String
        var label: String
        var host: String
        var port: Int?
        var transport: String?
        var configFileName: String?
    }

    struct IKEv2: Codable, Equatable, Sendable {
        var server: String
        var remoteId: String
        var username: String
    }

    struct Options: Codable, Equatable, Sendable {
        var autoReconnect: Bool
        var killSwitch: Bool?
        var connectOnLaunch: Bool
        var useProfileDNS: Bool
        var dnsPresetId: String?
    }

    struct Credentials: Codable, Equatable, Sendable {
        var username: String?
        var password: String?
    }

    struct Profile: Codable, Equatable, Sendable {
        var id: String
        var name: String
        var kind: String
        var configFileName: String
        var servers: [Server]
        var selectedServerIndex: Int
        var requiresCredentials: Bool
        var ikev2: IKEv2?
        var options: Options
        var createdAt: Date?
        var files: [String: String]
        var credentials: Credentials?
    }

    var profiles: [Profile]
}

struct ProfileCredentials: Codable, Equatable, Sendable {
    struct Router: Codable, Equatable, Sendable {
        var kind: String
        var account: String
        var username: String?
        var password: String?
    }

    var routers: [Router]
    var clashApiSecret: String?
}

struct ProfileHistory: Codable, Equatable, Sendable {
    struct Statistics: Codable, Equatable, Sendable {
        typealias Buckets = [String: [String: StatisticsTrafficAmounts]]
        var adapterDisplayNames: [String: String]
        var adapterHourly: Buckets
        var adapterDaily: Buckets
        var appHourly: Buckets
        var appDaily: Buckets
        var nodeHourly: Buckets
        var nodeDaily: Buckets

        init(adapterDisplayNames: [String: String] = [:], adapterHourly: Buckets = [:], adapterDaily: Buckets = [:],
             appHourly: Buckets = [:], appDaily: Buckets = [:], nodeHourly: Buckets = [:], nodeDaily: Buckets = [:]) {
            self.adapterDisplayNames = adapterDisplayNames
            self.adapterHourly = adapterHourly
            self.adapterDaily = adapterDaily
            self.appHourly = appHourly
            self.appDaily = appDaily
            self.nodeHourly = nodeHourly
            self.nodeDaily = nodeDaily
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            adapterDisplayNames = try c.decodeIfPresent([String: String].self, forKey: .adapterDisplayNames) ?? [:]
            adapterHourly = try c.decodeIfPresent(Buckets.self, forKey: .adapterHourly) ?? [:]
            adapterDaily = try c.decodeIfPresent(Buckets.self, forKey: .adapterDaily) ?? [:]
            appHourly = try c.decodeIfPresent(Buckets.self, forKey: .appHourly) ?? [:]
            appDaily = try c.decodeIfPresent(Buckets.self, forKey: .appDaily) ?? [:]
            nodeHourly = try c.decodeIfPresent(Buckets.self, forKey: .nodeHourly) ?? [:]
            nodeDaily = try c.decodeIfPresent(Buckets.self, forKey: .nodeDaily) ?? [:]
        }
    }

    var timeZone: String?
    var statistics: Statistics?
    var speedTests: [SpeedTestResult]?
}

// MARK: - Coding

enum SettingsProfileCoding {
    /// Whole-second UTC, as the format requires; readers also take fractional
    /// seconds and offsets, in case another writer gets it wrong.
    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(formatDate(date))
        }
        return encoder
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)
            guard let date = parseDate(string) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not an ISO 8601 date: \(string)")
            }
            return date
        }
        return decoder
    }

    static func formatDate(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter.string(from: Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down)))
    }

    static func parseDate(_ string: String) -> Date? {
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let date = plain.date(from: string) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: string) { return date }
        // .NET writes seven fractional digits, which ISO8601DateFormatter rejects:
        // trim them to milliseconds and try again.
        if let dot = string.firstIndex(of: ".") {
            var end = string.index(after: dot)
            while end < string.endIndex, string[end].isNumber { end = string.index(after: end) }
            let digits = string[string.index(after: dot)..<end]
            let trimmed = string[..<dot] + "." + digits.prefix(3).padding(toLength: 3, withPad: "0", startingAt: 0) + string[end...]
            return fractional.date(from: String(trimmed))
        }
        return nil
    }
}

// MARK: - Encryption

enum SettingsProfileCrypto {
    static let kdf = "pbkdf2-sha256"
    static let cipher = "aes-256-gcm"
    static let defaultIterations = 600_000
    static let iterationRange = 100_000...10_000_000
    static let associatedData = Data("netfluss-profile/1".utf8)
    static let minimumPasswordLength = 8

    static func deriveKey(password: String, salt: Data, iterations: Int) throws -> SymmetricKey {
        let passwordData = Data(password.utf8)
        var key = Data(count: 32)
        let status = key.withUnsafeMutableBytes { keyBytes in
            salt.withUnsafeBytes { saltBytes in
                passwordData.withUnsafeBytes { passwordBytes in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        passwordBytes.baseAddress?.assumingMemoryBound(to: CChar.self), passwordData.count,
                        saltBytes.baseAddress?.assumingMemoryBound(to: UInt8.self), salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(iterations),
                        keyBytes.baseAddress?.assumingMemoryBound(to: UInt8.self), 32
                    )
                }
            }
        }
        guard status == kCCSuccess else { throw SettingsProfileError.unsupportedEncryption }
        return SymmetricKey(data: key)
    }

    static func seal(_ plaintext: Data, password: String, iterations: Int = defaultIterations) throws -> (SettingsProfileEncryption, String) {
        let salt = randomBytes(16)
        let nonceData = randomBytes(12)
        let key = try deriveKey(password: password, salt: salt, iterations: iterations)
        let sealed = try AES.GCM.seal(plaintext, using: key, nonce: AES.GCM.Nonce(data: nonceData), authenticating: associatedData)
        let encryption = SettingsProfileEncryption(
            kdf: kdf, iterations: iterations, salt: salt.base64EncodedString(),
            cipher: cipher, nonce: nonceData.base64EncodedString()
        )
        return (encryption, (sealed.ciphertext + sealed.tag).base64EncodedString())
    }

    static func open(_ ciphertext: String, encryption: SettingsProfileEncryption, password: String) throws -> Data {
        guard encryption.kdf == kdf, encryption.cipher == cipher,
              iterationRange.contains(encryption.iterations),
              let salt = Data(base64Encoded: encryption.salt), salt.count >= 8,
              let nonce = Data(base64Encoded: encryption.nonce), nonce.count == 12,
              let combined = Data(base64Encoded: ciphertext), combined.count >= 16 else {
            throw SettingsProfileError.unsupportedEncryption
        }
        let key = try deriveKey(password: password, salt: salt, iterations: encryption.iterations)
        do {
            let box = try AES.GCM.SealedBox(
                nonce: AES.GCM.Nonce(data: nonce),
                ciphertext: combined.prefix(combined.count - 16),
                tag: combined.suffix(16)
            )
            return try AES.GCM.open(box, using: key, authenticating: associatedData)
        } catch {
            throw SettingsProfileError.wrongPassword
        }
    }

    private static func randomBytes(_ count: Int) -> Data {
        var data = Data(count: count)
        _ = data.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, count, $0.baseAddress!) }
        return data
    }
}

// MARK: - Reading and writing files

enum SettingsProfileFile {
    static let fileExtension = "netfluss"

    /// Reads the envelope without decrypting, so the import dialog can show what
    /// the file holds before asking for a password.
    static func readEnvelope(_ data: Data) throws -> SettingsProfileEnvelope {
        let envelope: SettingsProfileEnvelope
        do {
            envelope = try SettingsProfileCoding.decoder().decode(SettingsProfileEnvelope.self, from: data)
        } catch {
            throw SettingsProfileError.notAProfile
        }
        guard envelope.format == SettingsProfileEnvelope.formatName else { throw SettingsProfileError.notAProfile }
        guard envelope.version <= SettingsProfileEnvelope.currentVersion else { throw SettingsProfileError.newerVersion }
        guard envelope.payload != nil || (envelope.encryption != nil && envelope.ciphertext != nil) else {
            throw SettingsProfileError.notAProfile
        }
        return envelope
    }

    static func payload(of envelope: SettingsProfileEnvelope, password: String?) throws -> SettingsProfilePayload {
        if let payload = envelope.payload, envelope.encryption == nil { return payload }
        guard let encryption = envelope.encryption, let ciphertext = envelope.ciphertext else {
            throw SettingsProfileError.notAProfile
        }
        guard let password, !password.isEmpty else { throw SettingsProfileError.passwordRequired }
        let plaintext = try SettingsProfileCrypto.open(ciphertext, encryption: encryption, password: password)
        do {
            return try SettingsProfileCoding.decoder().decode(SettingsProfilePayload.self, from: plaintext)
        } catch {
            throw SettingsProfileError.notAProfile
        }
    }

    /// The `vpn` section only ever travels encrypted; without a password it is
    /// dropped, along with the credentials it brings.
    static func write(_ payload: SettingsProfilePayload, sections: [SettingsProfileSection], password: String?,
                      appVersion: String?, now: Date = Date(),
                      iterations: Int = SettingsProfileCrypto.defaultIterations) throws -> Data {
        var payload = payload
        var sections = sections
        if password?.isEmpty ?? true {
            payload.vpn = nil
            payload.credentials = nil
            sections.removeAll { $0 == .vpn }
        }
        var envelope = SettingsProfileEnvelope(
            format: SettingsProfileEnvelope.formatName,
            version: SettingsProfileEnvelope.currentVersion,
            createdAt: now,
            platform: "macos",
            appVersion: appVersion,
            sections: SettingsProfileSection.allCases.filter(sections.contains).map(\.rawValue),
            payload: payload
        )
        if let password, !password.isEmpty {
            let plaintext = try SettingsProfileCoding.encoder().encode(payload)
            let (encryption, ciphertext) = try SettingsProfileCrypto.seal(plaintext, password: password, iterations: iterations)
            envelope.payload = nil
            envelope.encryption = encryption
            envelope.ciphertext = ciphertext
        }
        return try SettingsProfileCoding.encoder().encode(envelope)
    }
}
