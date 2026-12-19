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

    private enum CodingKeys: String, CodingKey {
        case id, category, subcategory, title, description, domain, key, type
        case onValue, offValue, defaultValue, requiresRelaunch, appToRestart, options, allowsCustomValue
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
