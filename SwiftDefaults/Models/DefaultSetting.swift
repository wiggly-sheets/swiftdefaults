import Foundation

/// Value types supported by the `defaults` system.
enum SettingType: String, Codable, Sendable {
    case boolean
    case integer
    case string
    case float
}

/// Untagged value matching the JSON number, string, or bool at the key.
/// Not `Codable` on its own: an untagged decode has no declared type to read, so a
/// whole float would round-trip through JSON as an integer. Registry values decode
/// through `DefaultSetting.init(from:)`, which is type-driven.
enum SettingValue: Equatable, Sendable {
    case boolean(Bool)
    case integer(Int)
    case string(String)
    case float(Double)
}

/// One toggleable macOS default from the registry. Decode-only: the app never writes a
/// `DefaultSetting` back out; profiles carry values as canonical text instead.
struct DefaultSetting: Decodable, Identifiable, Sendable {
    let id: String
    let category: String
    let subcategory: String?
    let title: String
    let description: String
    let domain: String
    let key: String
    let type: SettingType
    let onValue: SettingValue
    let offValue: SettingValue
    let defaultValue: SettingValue?
    let requiresRelaunch: Bool?
    let appToRestart: String?
    let options: [SettingValue]?
    let allowsCustomValue: Bool?
    /// Inclusive macOS range as `"major"` or `"major.minor"` strings. Absent
    /// metadata keeps the row available and marks it unverified.
    let minMacOS: String?
    let maxMacOS: String?

    private enum CodingKeys: String, CodingKey {
        case id, category, subcategory, title, description, domain, key, type
        case onValue, offValue, defaultValue, requiresRelaunch, appToRestart, options, allowsCustomValue
        case minMacOS, maxMacOS
    }

    /// Decodes values by the declared type, so float 0.0 stays a float.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        category = try container.decode(String.self, forKey: .category)
        subcategory = try container.decodeIfPresent(String.self, forKey: .subcategory)
        title = try container.decode(String.self, forKey: .title)
        description = try container.decode(String.self, forKey: .description)
        domain = try container.decode(String.self, forKey: .domain)
        key = try container.decode(String.self, forKey: .key)
        let decodedType = try container.decode(SettingType.self, forKey: .type)
        type = decodedType
        onValue = try container.decode(JSONScalar.self, forKey: .onValue).settingValue(as: decodedType)
        offValue = try container.decode(JSONScalar.self, forKey: .offValue).settingValue(as: decodedType)
        defaultValue = try container.decodeIfPresent(JSONScalar.self, forKey: .defaultValue)
            .map { try $0.settingValue(as: decodedType) }
        requiresRelaunch = try container.decodeIfPresent(Bool.self, forKey: .requiresRelaunch)
        appToRestart = try container.decodeIfPresent(String.self, forKey: .appToRestart)
        allowsCustomValue = try container.decodeIfPresent(Bool.self, forKey: .allowsCustomValue)
        minMacOS = try container.decodeIfPresent(String.self, forKey: .minMacOS)
        maxMacOS = try container.decodeIfPresent(String.self, forKey: .maxMacOS)
        if container.contains(.options) {
            var nested = try container.nestedUnkeyedContainer(forKey: .options)
            var values: [SettingValue] = []
            while !nested.isAtEnd {
                values.append(try nested.decode(JSONScalar.self).settingValue(as: decodedType))
            }
            options = values
        } else {
            options = nil
        }
    }

    /// Shown for a key with nothing on disk: the entry's `defaultValue`, else `offValue`.
    var fallbackValue: SettingValue { defaultValue ?? offValue }

    /// Shell-ready `defaults write` command for `value`, or nil when the value does
    /// not match the declared type. String values are single-quoted so spaces and
    /// `~/` reach `defaults` literally. Matches `DefaultsEngine.write` flags.
    func cliWriteCommand(for value: SettingValue) -> String? {
        let flag: String
        let argument: String
        switch (type, value) {
        case (.boolean, .boolean(let enabled)):
            flag = "-bool"
            argument = enabled ? "true" : "false"
        case (.integer, .integer(let number)):
            flag = "-int"
            argument = String(number)
        case (.string, .string(let text)):
            flag = "-string"
            argument = "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
        case (.float, .float(let number)):
            flag = "-float"
            argument = String(number)
        default:
            return nil
        }
        return "defaults write \(domain) \(key) \(flag) \(argument)"
    }
}

/// A registry OS boundary: `major` or `major.minor`, digits only. A boundary
/// without `minor` covers every minor of that major as an upper bound.
struct MacOSVersion: Equatable, Sendable {
    let major: Int
    let minor: Int?

    init?(_ text: String) {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count),
              parts.allSatisfy({ part in
                  !part.isEmpty && part.allSatisfy { $0.isASCII && $0.isNumber }
              }),
              let major = Int(parts[0]), major > 0
        else { return nil }
        self.major = major
        if parts.count == 2 {
            guard let minor = Int(parts[1]) else { return nil }
            self.minor = minor
        } else {
            self.minor = nil
        }
    }

    var text: String {
        minor.map { "\(major).\($0)" } ?? "\(major)"
    }

    /// True when `version` is at or above this boundary (`minMacOS`).
    func allowsAtOrAbove(_ version: OperatingSystemVersion) -> Bool {
        if version.majorVersion != major { return version.majorVersion > major }
        guard let minor else { return true }
        return version.minorVersion >= minor
    }

    /// True when `version` is at or below this boundary as an inclusive upper
    /// bound (`maxMacOS`); an omitted minor accepts the whole major.
    func allowsAtOrBelow(_ version: OperatingSystemVersion) -> Bool {
        if version.majorVersion != major { return version.majorVersion < major }
        guard let minor else { return true }
        return version.minorVersion <= minor
    }

    static func rangeIsOrdered(min: MacOSVersion, max: MacOSVersion) -> Bool {
        if min.major != max.major { return min.major < max.major }
        return (min.minor ?? 0) <= (max.minor ?? Int.max)
    }
}

extension OperatingSystemVersion {
    /// Short version text for messages: drops a zero patch component.
    var shortText: String {
        patchVersion == 0
            ? "\(majorVersion).\(minorVersion)"
            : "\(majorVersion).\(minorVersion).\(patchVersion)"
    }
}

extension DefaultSetting {
    enum Availability: Equatable, Sendable {
        case supported
        case unverified
        case unsupported
    }

    var parsedMinMacOS: MacOSVersion? { minMacOS.flatMap(MacOSVersion.init) }
    var parsedMaxMacOS: MacOSVersion? { maxMacOS.flatMap(MacOSVersion.init) }

    /// Pure version gate against a running macOS version. Entries without
    /// `minMacOS`/`maxMacOS` stay available but report unverified.
    func availability(on version: OperatingSystemVersion) -> Availability {
        let hasMin = minMacOS != nil
        let hasMax = maxMacOS != nil
        guard hasMin || hasMax else { return .unverified }
        let min = parsedMinMacOS
        let max = parsedMaxMacOS
        if (hasMin && min == nil) || (hasMax && max == nil) { return .unverified }
        if let min, !min.allowsAtOrAbove(version) { return .unsupported }
        if let max, !max.allowsAtOrBelow(version) { return .unsupported }
        return .supported
    }

    /// Compact badge for unverified or unsupported rows; nil when supported.
    func availabilityBadge(on version: OperatingSystemVersion) -> String? {
        switch availability(on: version) {
        case .supported:
            return nil
        case .unverified:
            return "Unverified"
        case .unsupported:
            switch (parsedMinMacOS, parsedMaxMacOS) {
            case let (min?, max?):
                return "Available on macOS \(min.text)–\(max.text)"
            case let (min?, nil):
                return "Requires macOS \(min.text)+"
            case let (nil, max?):
                return "Available up to macOS \(max.text)"
            case (nil, nil):
                return "Unavailable"
            }
        }
    }

    /// Why a row is unverified or disabled, for tooltips and import skips.
    func availabilityMessage(on version: OperatingSystemVersion) -> String? {
        switch availability(on: version) {
        case .supported:
            return nil
        case .unverified:
            return "Not yet verified on macOS \(version.shortText); available, but check it works on this release."
        case .unsupported:
            return "Not available on macOS \(version.shortText); \(requirementSentence)."
        }
    }

    private var requirementSentence: String {
        switch (parsedMinMacOS, parsedMaxMacOS) {
        case let (min?, max?):
            return "supported on macOS \(min.text)–\(max.text)"
        case let (min?, nil):
            return "requires macOS \(min.text) or later"
        case let (nil, max?):
            return "supported up to macOS \(max.text)"
        case (nil, nil):
            return "no supported macOS version"
        }
    }
}

/// One JSON scalar read without a declared type, so the same code serves keyed values
/// and unkeyed `options` and resolves each against the entry's `type`.
private enum JSONScalar: Decodable {
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int.self) {
            self = .int(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else {
            self = .string(try container.decode(String.self))
        }
    }

    /// The value under the entry's type. A JSON kind that does not fit the type is an
    /// error, so a registry typo cannot arrive as a different case.
    func settingValue(as type: SettingType) throws -> SettingValue {
        switch (type, self) {
        case (.boolean, .bool(let value)):
            return .boolean(value)
        case (.integer, .int(let value)):
            return .integer(value)
        case (.float, .double(let value)):
            return .float(value)
        case (.float, .int(let value)):
            // A whole JSON number on a float entry is still a float. Matches decode.
            return .float(Double(value))
        case (.string, .string(let value)):
            return .string(value)
        default:
            throw DecodingError.dataCorrupted(.init(
                codingPath: [],
                debugDescription: "Value \(self) does not match type \(type.rawValue)"
            ))
        }
    }
}

extension SettingValue {
    /// Parses the text form under the declared type. Booleans accept both spellings
    /// `defaults read` prints: 1/0 in most domains, true/false in others.
    static func parse(_ text: String, as type: SettingType) -> SettingValue? {
        switch type {
        case .boolean:
            return boolean(text).map(SettingValue.boolean)
        case .integer:
            guard let number = Int(text) else { return nil }
            return .integer(number)
        case .string:
            return .string(text)
        case .float:
            guard let number = Double(text), number.isFinite else { return nil }
            return .float(number)
        }
    }

    static func boolean(_ text: String) -> Bool? {
        switch text {
        case "1", "true": true
        case "0", "false": false
        default: nil
        }
    }

    /// Text the app shows and stages: booleans as 1/0, whole floats without the fraction.
    var canonicalText: String {
        switch self {
        case .boolean(let enabled):
            return enabled ? "1" : "0"
        case .integer(let number):
            return String(number)
        case .string(let text):
            return text
        case .float(let number):
            if number.isFinite, number == number.rounded(), let whole = Int(exactly: number) {
                return String(whole)
            }
            return String(number)
        }
    }

    /// Canonical staged form of typed text: strings keep edge spaces, other types trim
    /// and fold a whole float to an integer.
    static func canonicalText(_ text: String, as type: SettingType) -> String {
        if type == .string {
            return text
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if type == .integer,
           let number = Double(trimmed),
           number == number.rounded(),
           number.isFinite,
           let whole = Int(exactly: number) {
            return String(whole)
        }
        return trimmed
    }
}
