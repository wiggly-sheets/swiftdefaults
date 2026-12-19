import Foundation
import XCTest
@testable import SwiftDefaults

/// Profile file contracts: what a receiving Mac accepts, what it refuses, and why.
final class ProfileTests: XCTestCase {

    private func profile(_ entries: [SettingsProfile.Entry], format: Int = SettingsProfile.currentFormat) -> SettingsProfile {
        SettingsProfile(format: format, appVersion: "1.0", macOSVersion: "26.1.0", values: entries)
    }

    /// Matching is by domain and key, not by id, so an entry survives an id rename.
    /// Every canonical value in the file resolves back to the same typed value.
    func testProfileRoundTripResolvesByDomainAndKey() throws {
        let settings = try makeSettings("""
        [
          \(entryJSON(id: "dock-autohide", domain: "com.apple.dock", key: "autohide")),
          \(entryJSON(id: "clock-format", domain: "com.apple.menuextra.clock", key: "DateFormat", type: "string", on: "\" EEE d MMM HH:mm:ss \"", off: "\"\""))
        ]
        """)
        let texts = [
            "dock-autohide": "1",
            "clock-format": " EEE d MMM HH:mm:ss ",
        ]
        let file = SettingsProfile.make(
            settings: settings,
            texts: texts,
            include: Set(settings.map(\.id)),
            appVersion: "1.0",
            macOSVersion: "26.1.0"
        )
        let decoded = try JSONDecoder().decode(
            SettingsProfile.self,
            from: JSONEncoder().encode(file)
        )
        let plan = SettingsProfile.plan(
            decoded,
            settings: settings,
            osVersion: OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0)
        )
        let resolved = Dictionary(uniqueKeysWithValues: plan.values.map {
            ($0.setting.id, $0.value.canonicalText)
        })
        XCTAssertEqual(resolved, texts)
        XCTAssertTrue(plan.skipped.isEmpty)
        XCTAssertTrue(plan.warnings.isEmpty)
    }

    /// A file from another Mac may name keys this version lacks, repeat itself, hold text
    /// that is not the declared type, or declare a type that has since changed. The first
    /// occurrence wins and everything else is reported, never guessed. What resolves comes
    /// back typed, so the caller stages it without re-parsing.
    func testPlanSkipsUnknownDuplicateInvalidAndRetypedEntries() throws {
        let settings = try makeSettings("""
        [
          \(entryJSON(id: "dock-autohide", domain: "com.apple.dock", key: "autohide")),
          \(entryJSON(id: "dock-tilesize", domain: "com.apple.dock", key: "tilesize", type: "integer", on: "48", off: "64")),
          \(entryJSON(id: "finder-desktop", domain: "com.apple.finder", key: "CreateDesktop", on: "true", off: "false"))
        ]
        """)
        let file = profile([
            .init(domain: "com.apple.dock", key: "autohide", type: .boolean, value: "true"),
            .init(domain: "com.apple.dock", key: "autohide", type: .boolean, value: "false"),
            .init(domain: "com.apple.dock", key: "tilesize", type: .integer, value: "not-a-number"),
            .init(domain: "com.apple.dock", key: "tilesize", type: .string, value: "48"),
            .init(domain: "com.apple.finder", key: "CreateDesktop", type: .string, value: "true"),
            .init(domain: "com.apple.old", key: "gone", type: .boolean, value: "1"),
        ])
        let plan = SettingsProfile.plan(
            file,
            settings: settings,
            osVersion: OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0)
        )
        XCTAssertEqual(plan.values.count, 1)
        XCTAssertEqual(plan.values.first?.setting.id, "dock-autohide")
        XCTAssertEqual(plan.values.first?.value, .boolean(true))
        XCTAssertEqual(plan.skipped.count, 4)
        XCTAssertEqual(plan.warnings.count, 1)
        XCTAssertTrue(plan.skipped.contains { $0.contains("appears more than once") })
        XCTAssertTrue(plan.skipped.contains { $0.contains("does not match its type") })
        XCTAssertTrue(plan.skipped.contains { $0.contains("not in this version") })
        XCTAssertTrue(plan.warnings[0].contains("type changed"))
    }

    /// A major macOS change moves keys around, so it is surfaced even though the import
    /// still applies what the registry knows.
    func testVersionNoteFlagsDifferentMajorVersionOnly() {
        let file = profile([])
        XCTAssertNil(SettingsProfile.versionNote(profile: file, currentMacOSVersion: "26.2.0"))
        XCTAssertNotNil(SettingsProfile.versionNote(profile: file, currentMacOSVersion: "27.0.0"))
    }

    /// A newer file shape is refused whole; nothing from it is staged.
    @MainActor
    func testImportRefusesNewerFormatAndMalformedFiles() throws {
        let viewModel = SettingsViewModel()
        let newer = profile([], format: SettingsProfile.currentFormat + 1)
        let data = try JSONEncoder().encode(newer)
        XCTAssertThrowsError(try viewModel.importProfile(data)) { error in
            guard case ProfileError.newerFormat = error else {
                return XCTFail("expected newerFormat, got \(error)")
            }
        }
        XCTAssertThrowsError(try viewModel.importProfile(Data("not json".utf8))) { error in
            guard case ProfileError.invalidFile = error else {
                return XCTFail("expected invalidFile, got \(error)")
            }
        }
    }

    /// A value longer than the staging limit is skipped and reported, never staged.
    func testPlanSkipsOverLongValue() throws {
        let settings = try makeSettings("[" + entryJSON(
            id: "clock-format", domain: "com.apple.menuextra.clock", key: "DateFormat",
            type: "string", on: "\"\"", off: "\"\""
        ) + "]")
        let file = profile([
            .init(domain: "com.apple.menuextra.clock", key: "DateFormat", type: .string,
                  value: String(repeating: "a", count: 513)),
        ])
        let plan = SettingsProfile.plan(
            file,
            settings: settings,
            osVersion: OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0)
        )
        XCTAssertTrue(plan.values.isEmpty)
        XCTAssertEqual(plan.skipped.count, 1)
        XCTAssertTrue(plan.skipped.contains { $0.contains("too long") }, "\(plan.skipped)")
    }

    /// A value for a setting outside its declared macOS range is skipped with its
    /// reason and never staged; the same file resolves once the OS is in range.
    func testPlanSkipsUnsupportedSettingOnReceivingMacOS() throws {
        let future = try makeSetting(entryJSON(
            id: "future", category: "Dock", extra: ", \"minMacOS\": \"26\""
        ))
        let legacy = try makeSetting(entryJSON(
            id: "legacy", category: "Dock", key: "tilesize", type: "integer", on: "48", off: "64",
            extra: ", \"maxMacOS\": \"26\""
        ))
        let file = profile([
            .init(domain: future.domain, key: future.key, type: .boolean, value: "1"),
            .init(domain: legacy.domain, key: legacy.key, type: .integer, value: "48"),
        ])
        let old = SettingsProfile.plan(
            file,
            settings: [future, legacy],
            osVersion: OperatingSystemVersion(majorVersion: 15, minorVersion: 4, patchVersion: 0)
        )
        XCTAssertEqual(old.values.count, 1)
        XCTAssertEqual(old.values.first?.setting.id, "legacy")
        XCTAssertEqual(old.skipped.count, 1)
        XCTAssertTrue(old.skipped[0].contains("future"), old.skipped[0])
        XCTAssertTrue(old.skipped[0].contains("requires macOS 26 or later"), old.skipped[0])

        let newer = SettingsProfile.plan(
            file,
            settings: [future, legacy],
            osVersion: OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0)
        )
        XCTAssertEqual(newer.values.map(\.setting.id), ["future"])
        XCTAssertEqual(newer.skipped.count, 1)
        XCTAssertTrue(newer.skipped[0].contains("legacy"), newer.skipped[0])
        XCTAssertTrue(newer.skipped[0].contains("supported up to macOS 26"), newer.skipped[0])

        let supported = SettingsProfile.plan(
            file,
            settings: [future, legacy],
            osVersion: OperatingSystemVersion(majorVersion: 26, minorVersion: 6, patchVersion: 0)
        )
        XCTAssertEqual(supported.values.map(\.setting.id), ["future", "legacy"])
        XCTAssertTrue(supported.skipped.isEmpty)
    }

    /// The view model uses its injected macOS version for both import gating and
    /// the cross-version note, and reports the skipped count in the summary.
    @MainActor
    func testImportSkipsUnsupportedSettingAndReportsCount() throws {
        let gated = try makeSetting(entryJSON(
            id: "gated", category: "Dock", extra: ", \"minMacOS\": \"26\""
        ))
        let plain = try makeSetting(entryJSON(
            id: "plain", category: "Dock", key: "tilesize", type: "integer", on: "48", off: "64"
        ))
        let viewModel = SettingsViewModel(
            settings: [gated, plain],
            osVersion: OperatingSystemVersion(majorVersion: 15, minorVersion: 4, patchVersion: 0)
        )
        let file = profile([
            .init(domain: gated.domain, key: gated.key, type: .boolean, value: "1"),
            .init(domain: plain.domain, key: plain.key, type: .integer, value: "48"),
        ])
        let result = try viewModel.importProfile(JSONEncoder().encode(file))
        XCTAssertEqual(result.staged, 1)
        XCTAssertEqual(result.skipped.count, 1)
        XCTAssertTrue(result.skipped[0].contains("gated"), result.skipped[0])
        XCTAssertNil(viewModel.state(gated)?.staged)
        XCTAssertEqual(viewModel.state(plain)?.staged, .integer(48))
        XCTAssertTrue(result.summary.contains("Not imported (1):"), result.summary)
        XCTAssertTrue(result.warnings.contains { $0.contains("Exported on macOS 26; this Mac runs macOS 15") }, "\(result.warnings)")

        let supported = SettingsViewModel(
            settings: [gated],
            osVersion: OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)
        )
        let file26 = SettingsProfile(
            format: SettingsProfile.currentFormat,
            appVersion: "1.0",
            macOSVersion: "26.0.0",
            values: [.init(domain: gated.domain, key: gated.key, type: .boolean, value: "1")]
        )
        let staged = try supported.importProfile(JSONEncoder().encode(file26))
        XCTAssertEqual(staged.staged, 1)
        XCTAssertTrue(staged.skipped.isEmpty)
        XCTAssertEqual(supported.state(gated)?.staged, .boolean(true))
    }

    /// VM import counting through the real seam: a value differing from disk is
    /// staged, a value already matching disk counts as unchanged.
    @MainActor
    func testImportCountsStagedAndUnchangedExactly() throws {
        let bool = try makeSetting(entryJSON(id: "bool", category: "Dock"))
        let int = try makeSetting(entryJSON(
            id: "int", category: "Dock", key: "tilesize", type: "integer", on: "48", off: "64"
        ))
        let viewModel = SettingsViewModel(settings: [bool, int])
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let file = SettingsProfile(
            format: SettingsProfile.currentFormat,
            appVersion: "1.0",
            macOSVersion: "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)",
            values: [
                .init(domain: bool.domain, key: bool.key, type: .boolean, value: "1"),
                .init(domain: int.domain, key: int.key, type: .integer, value: "64"),
            ]
        )
        let result = try viewModel.importProfile(JSONEncoder().encode(file))
        XCTAssertEqual(result.staged, 1)
        XCTAssertEqual(result.unchanged, 1)
        XCTAssertTrue(result.skipped.isEmpty)
        XCTAssertEqual(viewModel.state(bool)?.staged, .boolean(true))
        XCTAssertTrue(result.summary.contains("Press Apply"), result.summary)
        XCTAssertNil(viewModel.state(int)?.staged)
    }

    /// An imported value equal to disk discards a prior staged edit; that discard
    /// counts as cleared, separately from values that matched with nothing staged.
    @MainActor
    func testImportCountsClearedStagedEditSeparatelyFromUnchanged() throws {
        let bool = try makeSetting(entryJSON(id: "bool", category: "Dock"))
        let int = try makeSetting(entryJSON(
            id: "int", category: "Dock", key: "tilesize", type: "integer", on: "48", off: "64"
        ))
        let viewModel = SettingsViewModel(settings: [bool, int])
        viewModel.stage(bool, on: true)
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let file = SettingsProfile(
            format: SettingsProfile.currentFormat,
            appVersion: "1.0",
            macOSVersion: "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)",
            values: [
                .init(domain: bool.domain, key: bool.key, type: .boolean, value: "0"),
                .init(domain: int.domain, key: int.key, type: .integer, value: "64"),
            ]
        )
        let result = try viewModel.importProfile(JSONEncoder().encode(file))
        XCTAssertEqual(result.staged, 0)
        XCTAssertEqual(result.cleared, 1)
        XCTAssertEqual(result.unchanged, 1)
        XCTAssertNil(viewModel.state(bool)?.staged)
        XCTAssertFalse(result.summary.contains("Press Apply"), result.summary)
        XCTAssertTrue(result.summary.contains("cleared"), result.summary)
    }

    /// Duplicate domain+key settings through the seam must not trap plan(); the
    /// first setting wins deterministically.
    func testPlanWithDuplicateDomainAndKeySettingsDoesNotTrapAndFirstWins() throws {
        let first = try makeSetting(entryJSON(id: "first", domain: "com.apple.dock", key: "autohide"))
        let second = try makeSetting(entryJSON(id: "second", domain: "com.apple.dock", key: "autohide"))
        let file = profile([
            .init(domain: "com.apple.dock", key: "autohide", type: .boolean, value: "1"),
        ])
        let plan = SettingsProfile.plan(
            file,
            settings: [first, second],
            osVersion: OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0)
        )
        XCTAssertEqual(plan.values.count, 1)
        XCTAssertEqual(plan.values.first?.setting.id, "first")
        XCTAssertEqual(plan.values.first?.value, .boolean(true))
    }
}

