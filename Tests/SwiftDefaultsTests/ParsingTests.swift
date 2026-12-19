import Foundation
import XCTest
@testable import SwiftDefaults

/// Pure-function and state-model contracts. No test here spawns `defaults` or touches
/// a real domain.
final class ParsingTests: XCTestCase {

    // MARK: - Boolean spelling

    /// Both spellings are real `defaults read` output: `com.apple.dock autohide`
    /// prints `1`, `com.apple.finder CreateDesktop` prints `true`. The typed value
    /// parser keeps the meaning whichever spelling the domain printed.
    func testBooleanParsingAcceptsBothSpellings() throws {
        XCTAssertEqual(SettingValue.boolean("1"), true)
        XCTAssertEqual(SettingValue.boolean("true"), true)
        XCTAssertEqual(SettingValue.boolean("0"), false)
        XCTAssertEqual(SettingValue.boolean("false"), false)
        let setting = try makeSetting(entryJSON(id: "bool"))
        XCTAssertEqual(SettingValue.parse("true", as: setting.type), .boolean(true))
        XCTAssertEqual(SettingValue.parse("1", as: setting.type), .boolean(true))
        XCTAssertEqual(SettingValue.parse("false", as: setting.type), .boolean(false))
        XCTAssertEqual(SettingValue.parse("0", as: setting.type), .boolean(false))
    }

    func testBooleanParsingRejectsOtherText() {
        for text in ["", " ", "yes", "no", "2", "-1", "True", "TRUE", " true", "true ", "0.0", "null"] {
            XCTAssertNil(SettingValue.boolean(text), "\(text.debugDescription) must not parse as a boolean")
        }
    }

    /// The typed comparison behind the row's on/off state: a staged edit wins over disk.
    func testIsOnUsesTheTypedValueAndLetsAStagedEditWin() throws {
        let setting = try makeSetting(entryJSON(id: "bool"))
        var live = LiveSetting(setting: setting)
        XCTAssertFalse(live.isOn)
        live.current = .boolean(true)
        XCTAssertTrue(live.isOn)
        live.current = .boolean(false)
        XCTAssertFalse(live.isOn)
        live.staged = .boolean(true)
        XCTAssertTrue(live.isOn)
        live.staged = nil
        XCTAssertFalse(live.isOn)
    }

    // MARK: - Absence detection

    /// These three strings are the actual messages `defaults` writes for a missing key
    /// or domain. The matcher used to key off wording that matched none of them, which
    /// broke 23 reads at once.
    func testAbsentDetectionMatchesRealDefaultsMessages() {
        let real = [
            "Error: Could not find key 'autohide' in domain 'com.apple.dock'.",
            "Error: Domain 'com.apple.nope' not found.",
            "Key autohide does not exist in domain com.apple.dock; leaving defaults unchanged",
        ]
        for message in real {
            XCTAssertTrue(DefaultsEngine.indicatesAbsent(message), message)
        }
    }

    /// shortcut: absence is recognised by message text, not by a distinct exit code,
    /// so any other nonzero output must not be mistaken for "absent".
    func testAbsentDetectionRejectsOtherFailures() {
        for message in [
            "defaults: unknown option: -bool",
            "",
            "Error: Could not write to domain com.apple.dock.",
            "Error: Permission denied",
        ] {
            XCTAssertFalse(DefaultsEngine.indicatesAbsent(message), message)
        }
    }

    // MARK: - Value parser

    func testIntegerRejectsNonNumbers() throws {
        let setting = try makeSetting(entryJSON(id: "int", type: "integer", on: "20", off: "0"))
        XCTAssertEqual(SettingValue.parse("20", as: setting.type), .integer(20))
        XCTAssertNil(SettingValue.parse("not-a-number", as: setting.type))
        XCTAssertNil(SettingValue.parse("20.0", as: setting.type))
        XCTAssertNil(SettingValue.parse("", as: setting.type))
    }

    func testFloatRejectsNonNumbersAndNonFinite() throws {
        let setting = try makeSetting(entryJSON(id: "float", type: "float", on: "1.5", off: "0"))
        XCTAssertEqual(SettingValue.parse("1.5", as: setting.type), .float(1.5))
        XCTAssertNil(SettingValue.parse("not-a-number", as: setting.type))
        XCTAssertNil(SettingValue.parse("nan", as: setting.type))
        XCTAssertNil(SettingValue.parse("inf", as: setting.type))
    }

    /// A string read back keeps edge spaces verbatim; trimming would silently rewrite
    /// values like `" EEE d MMM HH:mm:ss "`.
    func testStringKeepsEdgeSpacesVerbatim() throws {
        let setting = try makeSetting(entryJSON(id: "str", type: "string", on: "\" EEE d MMM HH:mm:ss \"", off: "\"\""))
        let text = "  spaced out  "
        XCTAssertEqual(SettingValue.parse(text, as: setting.type), .string(text))
        XCTAssertEqual(SettingValue.string(text).canonicalText, text)
    }

    /// The app's own canonical display form drops the fraction from a whole float, so a
    /// value read as `10.0` displays and compares as `10`, matching what it stages.
    func testCanonicalTextPrintsWholeFloatWithoutFraction() {
        XCTAssertEqual(SettingValue.float(10.0).canonicalText, "10")
        XCTAssertEqual(SettingValue.float(1.5).canonicalText, "1.5")
    }

    /// `type: float` with a whole JSON number must stay a float. Decoding it as an
    /// integer would make `Int64`-only paths and the on/off comparison disagree with the file.
    func testWholeJSONNumberOnFloatEntryStaysFloat() throws {
        let floatSetting = try makeSetting(entryJSON(id: "whole-float", type: "float", on: "10", off: "0"))
        XCTAssertEqual(floatSetting.onValue, .float(10))
        XCTAssertEqual(floatSetting.offValue, .float(0))
        let intSetting = try makeSetting(entryJSON(id: "whole-int", type: "integer", on: "10", off: "0"))
        XCTAssertEqual(intSetting.onValue, .integer(10))
        XCTAssertNotEqual(intSetting.onValue, floatSetting.onValue)
    }

    /// Decoding is type-driven, so a value of the wrong JSON kind must fail rather than
    /// arrive as a different case. This guards the decoder's strictness, not the data.
    func testDecodeRejectsMismatchedValueTypes() {
        let entries = [
            entryJSON(id: "bool-string", type: "boolean", on: "\"true\""),
            entryJSON(id: "string-bool", type: "string", on: "true"),
            entryJSON(id: "float-string", type: "float", on: "\"1.5\""),
            entryJSON(id: "int-string", type: "integer", on: "\"10\""),
            entryJSON(id: "bool-number", type: "boolean", on: "1"),
        ]
        for entry in entries {
            XCTAssertThrowsError(try makeSetting(entry), entry)
        }
    }

    /// Options decode through the same type-driven path as the values themselves.
    func testOptionsDecodeByDeclaredType() throws {
        let setting = try makeSetting(entryJSON(
            id: "stepper",
            type: "integer",
            on: "5",
            off: "0",
            extra: ", \"options\": [0, 5, 10]"
        ))
        XCTAssertEqual(setting.options, [.integer(0), .integer(5), .integer(10)])
        XCTAssertThrowsError(try makeSetting(entryJSON(
            id: "bad-options",
            type: "integer",
            on: "5",
            off: "0",
            extra: ", \"options\": [\"five\"]"
        )))
    }

    // MARK: - Absent-key fallback

    /// Shown for a key with nothing on disk: `defaultValue` when present, else `offValue`.
    func testAbsentKeyPrefersDefaultValueThenOffValue() throws {
        let withDefault = try makeSetting(
            entryJSON(id: "with-default", type: "integer", on: "2", off: "1", extra: ", \"defaultValue\": 7")
        )
        XCTAssertEqual(LiveSetting(setting: withDefault).displayed.canonicalText, "7")
        let withoutDefault = try makeSetting(entryJSON(id: "no-default", type: "boolean", on: "true", off: "false"))
        XCTAssertEqual(LiveSetting(setting: withoutDefault).displayed.canonicalText, "0")
    }

    // MARK: - Revert lifecycle

    /// A revert leaves disk at the captured value, so the capture has to stay: dropping it
    /// made the next Apply of the same tweak fail with "No original captured" for the rest
    /// of the session, because nothing re-reads the registry once it is loaded.
    func testRevertKeepsCaptureSoTheSameTweakCanBeAppliedAgain() throws {
        let setting = try makeSetting(entryJSON(id: "bool"))
        var live = LiveSetting(setting: setting)
        live.original = .value(.boolean(false))
        live.staged = .boolean(true)
        live.current = .boolean(true)
        live.applied = true

        live.markReverted()
        XCTAssertEqual(live.current, .boolean(false))
        XCTAssertNil(live.staged)
        XCTAssertFalse(live.applied)
        XCTAssertNotNil(live.original, "the capture must survive a revert")

        live.staged = .boolean(true)
        XCTAssertNotNil(live.original, "the next Apply still needs an original to revert to")
    }

    /// A key that did not exist before the session is deleted on revert, and still
    /// reports the registry fallback afterwards.
    func testRevertOfAnAbsentKeyFallsBackToTheRegistryValue() throws {
        let setting = try makeSetting(entryJSON(id: "bool", extra: ", \"defaultValue\": false"))
        var live = LiveSetting(setting: setting)
        live.original = .absent
        live.current = .boolean(true)
        live.applied = true
        live.markReverted()
        XCTAssertEqual(live.current, .boolean(false))
        XCTAssertEqual(live.original, .absent)
    }

    // MARK: - Folder staging

    func testStagedFolderValuePrefersListedOptionLiteral() throws {
        let setting = try makeSetting(entryJSON(
            id: "folder",
            type: "string",
            on: "\"~/Desktop\"",
            off: "\"~/Desktop\"",
            extra: ", \"options\": [\"~/Desktop\", \"/Volumes/Work\"]"
        ))
        let control = SettingControl(setting: setting)
        XCTAssertTrue(control.isFolderSetting)
        XCTAssertEqual(control.folderOptions, ["~/Desktop", "/Volumes/Work"])
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        XCTAssertEqual(control.stagedFolderValue(chosenPath: "\(home)/Desktop"), "~/Desktop")
        XCTAssertEqual(control.stagedFolderValue(chosenPath: "/Volumes/Other"), "/Volumes/Other")
    }

    // MARK: - Staging (in memory only, nothing is written)

    /// Staging a string keeps the spaces the user typed. Trimming here would silently
    /// rewrite values like `" EEE d MMM HH:mm:ss "`.
    @MainActor
    func testStringStagingKeepsEdgeSpacesVerbatim() throws {
        let setting = try makeSetting(entryJSON(id: "str", type: "string", on: "\"\"", off: "\"\""))
        let viewModel = SettingsViewModel(settings: [setting])
        viewModel.stageOption(setting, stringValue: "  spaced out  ")
        XCTAssertEqual(viewModel.state(setting)?.staged, .string("  spaced out  "))
        XCTAssertEqual(viewModel.stagedString(setting), "  spaced out  ")
    }

    /// A staged integer folds to its canonical form; a staged float is trimmed only.
    @MainActor
    func testNumericStagingIsCanonical() throws {
        let int = try makeSetting(entryJSON(id: "int", type: "integer", on: "20", off: "0"))
        let float = try makeSetting(entryJSON(id: "float", type: "float", on: "1.5", off: "0"))
        let viewModel = SettingsViewModel(settings: [int, float])
        viewModel.stageOption(int, stringValue: " 20.0 ")
        XCTAssertEqual(viewModel.state(int)?.staged, .integer(20))
        viewModel.stageOption(float, stringValue: " 1.5 ")
        XCTAssertEqual(viewModel.state(float)?.staged, .float(1.5))
        XCTAssertNil(viewModel.errorMessage)
    }

    /// Free-form entries accept a typed value outside their preset options.
    @MainActor
    func testCustomValueOutsideOptionsStages() throws {
        let setting = try makeSetting(entryJSON(
            id: "size", type: "integer", on: "36", off: "64",
            extra: ", \"options\": [16, 24, 36, 64], \"allowsCustomValue\": true"
        ))
        let viewModel = SettingsViewModel(settings: [setting])
        viewModel.stageOption(setting, stringValue: "50")
        XCTAssertEqual(viewModel.state(setting)?.staged, .integer(50))
        XCTAssertNil(viewModel.errorMessage)
    }

    /// Unparseable input must not be staged at all.
    @MainActor
    func testUnparseableStagingIsRejected() throws {
        let int = try makeSetting(entryJSON(id: "int", type: "integer", on: "20", off: "0"))
        let viewModel = SettingsViewModel(settings: [int])
        viewModel.stageOption(int, stringValue: "not-a-number")
        XCTAssertNil(viewModel.state(int)?.staged)
        XCTAssertNotNil(viewModel.errorMessage)
    }

    @MainActor
    func testBooleanToggleStagesTypedValueAndDrivesIsOn() throws {
        let setting = try makeSetting(entryJSON(id: "bool"))
        let viewModel = SettingsViewModel(settings: [setting])
        viewModel.stage(setting, on: true)
        XCTAssertEqual(viewModel.state(setting)?.staged, .boolean(true))
        XCTAssertTrue(viewModel.stagedIsOn(setting))
        // The untouched value already is offValue, so staging it back is no change.
        viewModel.stage(setting, on: false)
        XCTAssertNil(viewModel.state(setting)?.staged)
        XCTAssertFalse(viewModel.stagedIsOn(setting))
    }

    // MARK: - Container rendering

    /// The refresh path refuses to capture text starting with `{` or `(`, so a rendered
    /// container that lost its marker would be captured as a String and written back
    /// wrong. A scalar must not gain a marker either.
    func testRenderedValuesMarkContainersOnly() {
        let containers: [Any] = [
            Data([0x00, 0x01, 0x02]),
            ["key": "value"] as [String: Any],
            ["key": Data([0x00])] as [String: Any],
            ["a", "b"] as [Any],
            [[1, 2]] as [Any],
            NSDate(),
            Date(),
        ]
        for value in containers {
            let rendered = DefaultsEngine.rendered(value)
            XCTAssertTrue(
                rendered.hasPrefix("{") || rendered.hasPrefix("("),
                "\(type(of: value)) rendered as \(rendered)"
            )
        }
        for value in ["plain", 42, 4.5] as [Any] {
            let rendered = DefaultsEngine.rendered(value)
            XCTAssertFalse(
                rendered.hasPrefix("{") || rendered.hasPrefix("("),
                "\(type(of: value)) rendered as \(rendered)"
            )
        }
    }

    /// Whole floats print without the fraction in `defaults read`, and that is the form
    /// the app stages, so a round trip must not turn `0.0` into `0.5`-style noise.
    func testRenderedWholeFloatPrintsWithoutFraction() {
        XCTAssertEqual(DefaultsEngine.rendered(10.0), "10")
        XCTAssertEqual(DefaultsEngine.rendered(1.5), "1.5")
        XCTAssertEqual(DefaultsEngine.rendered(10), "10")
    }

    // MARK: - CLI commands

    /// Tooltip command mirrors the engine's flags, keeps edge spaces in strings,
    /// shell-quotes apostrophes, and rejects a value of the wrong type.
    func testCLIWriteCommandMatchesEngineFormat() throws {
        let bool = try makeSetting(entryJSON(id: "bool", extra: ", \"allowsCustomValue\": true"))
        XCTAssertEqual(
            bool.cliWriteCommand(for: .boolean(true)),
            "defaults write com.apple.dock autohide -bool true"
        )
        XCTAssertNil(bool.cliWriteCommand(for: .integer(1)))

        let int = try makeSetting(entryJSON(id: "int", type: "integer", on: "36", off: "64"))
        XCTAssertEqual(
            int.cliWriteCommand(for: .integer(36)),
            "defaults write com.apple.dock autohide -int 36"
        )
        let float = try makeSetting(entryJSON(id: "float", type: "float", on: "0.5", off: "1.0"))
        XCTAssertEqual(
            float.cliWriteCommand(for: .float(0.5)),
            "defaults write com.apple.dock autohide -float 0.5"
        )
        let string = try makeSetting(entryJSON(id: "str", type: "string", on: "\" \"", off: "\"\""))
        XCTAssertEqual(
            string.cliWriteCommand(for: .string(" EEE d MMM HH:mm:ss ")),
            "defaults write com.apple.dock autohide -string ' EEE d MMM HH:mm:ss '"
        )
        XCTAssertEqual(
            string.cliWriteCommand(for: .string("it's ~/x")),
            "defaults write com.apple.dock autohide -string 'it'\\''s ~/x'"
        )
    }

    // MARK: - Numeric clamp

    /// `Int(_:)` traps on NaN, infinity and out-of-range doubles, and this runs while
    /// drawing the row. Nothing here may trap.
    func testIntegerClampDoesNotTrap() throws {
        let control = SettingControl(setting: try makeSetting(
            entryJSON(id: "stepper", type: "integer", on: "5", off: "0", extra: ", \"options\": [0, 5, 10]")
        ))
        // Integers that convert exactly are returned as they are, out of range included:
        // the display path must show what is on disk, not a clamped lie.
        XCTAssertEqual(control.integer(3), 3)
        XCTAssertEqual(control.integer(999), 999)
        XCTAssertEqual(control.integer(-5), -5)
        // Everything `Int(exactly:)` refuses is brought back into the control's range.
        XCTAssertEqual(control.integer(.nan), 0)
        XCTAssertEqual(control.integer(.infinity), 10)
        XCTAssertEqual(control.integer(-.infinity), 0)
        XCTAssertEqual(control.integer(Double(Int64.max)), 10)
        XCTAssertEqual(control.integer(9_223_372_036_854_775_808), 10)
        XCTAssertEqual(control.integer(1e300), 10)
        // Same clamp with no declared options: the range is the built-in `0...512`.
        let free = SettingControl(setting: try makeSetting(entryJSON(id: "free-stepper", type: "integer", on: "20", off: "0")))
        XCTAssertEqual(free.integer(.nan), 0)
        XCTAssertEqual(free.integer(1e300), 512)
    }

    /// The stepper label shows the typed value, and the staged text keeps the declared
    /// type: whole positions for integers, decimals otherwise.
    func testStepValueAndTextKeepTheDeclaredType() throws {
        let int = SettingControl(setting: try makeSetting(
            entryJSON(id: "stepper", type: "integer", on: "5", off: "0")
        ))
        XCTAssertEqual(int.stepValue(for: "12").canonicalText, "12")
        XCTAssertEqual(int.stepText(12), "12")
        let float = SettingControl(setting: try makeSetting(
            entryJSON(id: "float-stepper", type: "float", on: "1.5", off: "0")
        ))
        XCTAssertEqual(float.stepText(2.5), "2.5")
        XCTAssertEqual(float.stepText(3), "3")
    }
}
