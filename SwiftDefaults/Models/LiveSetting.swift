import Foundation

/// One setting's live state: the value on disk, the edit the user staged, and what a
/// revert would restore. The single place the window reads a setting's value from.
struct LiveSetting: Sendable {
    /// Value read before this session's first write. `.absent` means the key did not
    /// exist then; `nil` means it was never captured, so the row offers no revert.
    enum Original: Equatable, Sendable {
        case value(SettingValue)
        case absent

        var restoreValue: SettingValue? {
            if case .value(let value) = self {
                return value
            }
            return nil
        }
    }

    let setting: DefaultSetting
    var current: SettingValue
    var staged: SettingValue?
    var original: Original?
    /// True once this session wrote `current`; the only state a revert can undo.
    var applied = false

    init(setting: DefaultSetting) {
        self.setting = setting
        self.current = setting.fallbackValue
    }

    /// Value the window shows: a staged edit wins over what is on disk.
    var displayed: SettingValue { staged ?? current }

    /// Typed comparison, so both boolean spellings and `0.0` vs `0` agree.
    var isOn: Bool { displayed == setting.onValue }

    /// What disk holds after a revert.
    var revertTarget: SettingValue { original?.restoreValue ?? setting.fallbackValue }

    /// Bookkeeping for a revert or reset that already reached disk. The captured original
    /// stays: disk holds it again, so the next Apply can still revert the same tweak.
    mutating func markReverted() {
        current = revertTarget
        staged = nil
        applied = false
    }
}
