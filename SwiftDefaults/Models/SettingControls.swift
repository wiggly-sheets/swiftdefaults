import Foundation

/// Row-control values for one setting: the folder options a string setting offers and
/// the range and step text its stepper needs. Pure, so the row view only binds them.
struct SettingControl {
    let setting: DefaultSetting

    // MARK: - Folder settings

    /// A string setting whose every option is a `~/` or `/` path. Those rows get a
    /// folder chooser next to the option picker; no registry field says so.
    var isFolderSetting: Bool {
        guard setting.type == .string, let options = setting.options, !options.isEmpty else {
            return false
        }
        return options.allSatisfy { value in
            guard case .string(let path) = value else { return false }
            return path.hasPrefix("~/") || path.hasPrefix("/")
        }
    }

    /// Options of a folder setting as text, the form the chooser compares against.
    var folderOptions: [String] {
        (setting.options ?? []).compactMap { value in
            guard case .string(let path) = value else { return nil }
            return path
        }
    }

    /// Text to stage for a folder the user picked. A pick that lands on one of the
    /// options stages that option's literal form, so re-picking the current value is
    /// not a change; any other folder stages the absolute path as given. Values are
    /// only compared after tilde expansion — the app writes `~/` literally, because
    /// that is the form macOS stores and expands.
    func stagedFolderValue(chosenPath: String) -> String {
        folderOptions.first { ($0 as NSString).expandingTildeInPath == chosenPath } ?? chosenPath
    }

    // MARK: - Option labels

    /// Human label for a canonical option value. Tags stay canonical; only the
    /// picker text changes. Known codes map to the names macOS shows; plain
    /// lowercase words capitalize; paths, numbers, codes, and date formats
    /// keep their text.
    func displayLabel(forCanonical text: String) -> String {
        switch setting.id {
        case "finder-default-view-style":
            return ["icnv": "Icon", "Nlsv": "List", "clmv": "Column", "glyv": "Gallery"][text] ?? text
        case "finder-default-search-scope":
            return ["SCcf": "Current Folder", "SCsp": "Previous Search Scope", "SCev": "This Mac"][text] ?? text
        case "finder-new-window-target":
            return ["PfCm": "Computer", "PfHm": "Home", "PfDe": "Desktop", "PfDo": "Documents", "PfLo": "Other"][text] ?? text
        case "screenshot-format":
            return text.uppercased()
        case "finder-sidebar-icon-size":
            return ["1": "Small", "2": "Medium", "3": "Large"][text] ?? text
        case "trackpad-click-threshold", "trackpad-force-click-pressure":
            return ["0": "Light", "1": "Medium", "2": "Firm"][text] ?? text
        case "activity-monitor-default-filter":
            return ["100": "All Processes", "101": "Hierarchical", "102": "My Processes"][text] ?? text
        case "appearance-accent-color":
            return ["-2": "Multicolor", "-1": "Graphite", "0": "Red", "1": "Orange", "2": "Yellow", "3": "Green", "4": "Blue", "5": "Purple", "6": "Pink"][text] ?? text
        case "appearance-hardware-accent-color":
            return [
                "0": "Not set",
                "3": "Yellow — iMac 2021", "4": "Green — iMac 2021",
                "5": "Blue — iMac 2021", "6": "Pink — iMac 2021",
                "7": "Purple — iMac 2021", "8": "Orange — iMac 2021",
                "9": "Yellow — iMac 2024", "10": "Green — iMac 2024",
                "11": "Blue — iMac 2024", "12": "Pink — iMac 2024",
                "13": "Purple — iMac 2024", "14": "Orange — iMac 2024",
                "15": "Indigo — MacBook Neo", "16": "Citrus — MacBook Neo",
                "17": "Blush — MacBook Neo",
            ][text] ?? text
        case "appearance-scroll-bars":
            return text == "WhenScrolling" ? "When Scrolling" : text
        case "activity-monitor-update-period":
            return "\(text) sec"
        case "dock-icon-size", "dock-large-size":
            return "\(text) px"
        default:
            break
        }
        if !text.isEmpty, text.allSatisfy({ $0.isLetter }), text == text.lowercased() {
            return text.prefix(1).uppercased() + text.dropFirst()
        }
        return text
    }

    // MARK: - Numeric settings

    /// Clamp from the declared options when present, else a wide safe range.
    var numericRange: ClosedRange<Double> {
        if let options = setting.options {
            let numbers = options.compactMap(Self.number)
            if let low = numbers.min(), let high = numbers.max(), low < high {
                return low...high
            }
        }
        return setting.type == .integer ? 0...512 : 0...100
    }

    /// `Int(_:)` traps on NaN, infinity, and values beyond Int range, and this runs while
    /// drawing the row. Returns any exactly-convertible integer verbatim — including
    /// values outside the control's range, because the stepper label must show what is
    /// on disk rather than a clamped lie — and only clamps when `Int(exactly:)` fails.
    func integer(_ number: Double) -> Int {
        if let exact = Int(exactly: number) { return exact }
        let clamped = number.isNaN
            ? numericRange.lowerBound
            : min(max(number, numericRange.lowerBound), numericRange.upperBound)
        return Int(exactly: clamped) ?? 0
    }

    /// Typed stepper position for the text on screen, for the label.
    func stepValue(for text: String) -> SettingValue {
        let number = Double(text) ?? numericRange.lowerBound
        return setting.type == .integer ? .integer(integer(number)) : .float(number)
    }

    /// Text to stage for a stepper position.
    func stepText(_ staged: Double) -> String {
        if setting.type == .integer {
            return String(integer(staged))
        }
        return staged == staged.rounded() ? String(integer(staged)) : String(staged)
    }

    private static func number(_ value: SettingValue) -> Double? {
        switch value {
        case .integer(let number):
            Double(number)
        case .float(let number):
            number
        case .boolean, .string:
            nil
        }
    }
}
