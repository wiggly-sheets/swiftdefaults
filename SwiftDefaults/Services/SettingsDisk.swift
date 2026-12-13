import Foundation

/// The disk boundary the view model works against. Production wraps `DefaultsEngine`;
/// tests inject an in-memory fake at this seam, so VM lifecycle tests never spawn
/// `defaults` or touch a real domain.
protocol SettingsDisk: Sendable {
    func read(domain: String, key: String) async throws -> String?
    func readDomain(_ domain: String) async throws -> [String: String]
    func write(_ value: SettingValue, for setting: DefaultSetting) async throws
    func delete(domain: String, key: String) async throws
}

/// Production disk access: every call goes straight to the static `DefaultsEngine`.
struct LiveSettingsDisk: SettingsDisk {
    func read(domain: String, key: String) async throws -> String? {
        try await DefaultsEngine.read(domain: domain, key: key)
    }

    func readDomain(_ domain: String) async throws -> [String: String] {
        try await DefaultsEngine.readDomain(domain)
    }

    func write(_ value: SettingValue, for setting: DefaultSetting) async throws {
        try await DefaultsEngine.write(value, for: setting)
    }

    func delete(domain: String, key: String) async throws {
        try await DefaultsEngine.delete(domain: domain, key: key)
    }
}
