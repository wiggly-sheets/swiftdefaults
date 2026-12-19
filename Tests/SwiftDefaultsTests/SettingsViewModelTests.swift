import Foundation
import XCTest
@testable import SwiftDefaults

/// VM lifecycle at the real seam: refresh captures the original, apply writes,
/// revert/reset restore, and the same tweak can be applied again afterwards.
/// Runs against an in-memory fake disk; nothing here spawns `defaults`.
final class SettingsViewModelTests: XCTestCase {

    private func boolSetting() throws -> DefaultSetting {
        try makeSetting(entryJSON(id: "bool", category: "Dock"))
    }

    @MainActor
    func testApplyRevertStageAgainApplySucceeds() async throws {
        let setting = try boolSetting()
        let disk = FakeSettingsDisk(seed: [setting.domain: [setting.key: .boolean(false)]])
        let viewModel = SettingsViewModel(settings: [setting], disk: disk)
        await viewModel.refresh()
        XCTAssertEqual(viewModel.state(setting)?.original, .value(.boolean(false)))

        viewModel.stage(setting, on: true)
        let applied = await viewModel.applyPending()
        XCTAssertTrue(applied)
        XCTAssertEqual(disk.storedValue(domain: setting.domain, key: setting.key), .boolean(true))
        XCTAssertEqual(viewModel.state(setting)?.applied, true)

        let reverted = await viewModel.revert(setting)
        XCTAssertTrue(reverted)
        XCTAssertEqual(disk.storedValue(domain: setting.domain, key: setting.key), .boolean(false))
        XCTAssertEqual(viewModel.state(setting)?.applied, false)
        XCTAssertNotNil(viewModel.state(setting)?.original, "revert must keep the captured original")

        viewModel.stage(setting, on: true)
        let reapplied = await viewModel.applyPending()
        XCTAssertTrue(reapplied)
        XCTAssertEqual(disk.storedValue(domain: setting.domain, key: setting.key), .boolean(true))
    }

    @MainActor
    func testApplyResetAllStageAgainApplySucceeds() async throws {
        let setting = try boolSetting()
        let disk = FakeSettingsDisk(seed: [setting.domain: [setting.key: .boolean(false)]])
        let viewModel = SettingsViewModel(settings: [setting], disk: disk)
        await viewModel.refresh()

        viewModel.stage(setting, on: true)
        let applied = await viewModel.applyPending()
        XCTAssertTrue(applied)
        XCTAssertEqual(disk.storedValue(domain: setting.domain, key: setting.key), .boolean(true))

        let resetDone = await viewModel.resetAll()
        XCTAssertTrue(resetDone)
        XCTAssertEqual(disk.storedValue(domain: setting.domain, key: setting.key), .boolean(false))
        XCTAssertEqual(viewModel.state(setting)?.applied, false)
        XCTAssertNotNil(viewModel.state(setting)?.original, "reset must keep the captured original")

        viewModel.stage(setting, on: true)
        let reapplied = await viewModel.applyPending()
        XCTAssertTrue(reapplied)
        XCTAssertEqual(disk.storedValue(domain: setting.domain, key: setting.key), .boolean(true))
    }

    /// A restore that fails during reset must not drop an edit staged while the run
    /// was in flight (the fake's write hook stages it before the restore fails).
    @MainActor
    func testResetAllPreservesEditStagedDuringFailedRestore() async throws {
        let setting = try boolSetting()
        let disk = FakeSettingsDisk(seed: [setting.domain: [setting.key: .boolean(false)]])
        let viewModel = SettingsViewModel(settings: [setting], disk: disk)
        await viewModel.refresh()
        viewModel.stage(setting, on: true)
        let applied = await viewModel.applyPending()
        XCTAssertTrue(applied)

        disk.failingWrites.insert(FakeSettingsDisk.target(domain: setting.domain, key: setting.key))
        disk.onWrite = { [weak viewModel] in
            await MainActor.run { viewModel?.stage(setting, on: false) }
        }
        let restored = await viewModel.resetAll()
        XCTAssertFalse(restored)
        XCTAssertEqual(viewModel.state(setting)?.staged, .boolean(false), "mid-run edit must survive a failed restore")
        XCTAssertEqual(viewModel.state(setting)?.applied, true)
        XCTAssertEqual(disk.storedValue(domain: setting.domain, key: setting.key), .boolean(true))
        XCTAssertNotNil(viewModel.errorMessage)
    }

    /// Duplicate ids through the init seam must not trap; one state per id,
    /// first occurrence wins entirely and later duplicates are dropped.
    /// (The shipped registry is shielded by `Registry.validate()`.)
    @MainActor
    func testInitWithDuplicateIdsDoesNotTrapAndFirstWins() throws {
        let first = try makeSetting(entryJSON(id: "dup", category: "Dock", key: "autohide"))
        let second = try makeSetting(entryJSON(id: "dup", category: "Dock", key: "tilesize"))
        let third = try makeSetting(entryJSON(id: "other", category: "Dock", key: "tilesize"))
        let viewModel = SettingsViewModel(settings: [first, second, third])
        XCTAssertEqual(viewModel.settings.map(\.id), ["dup", "other"])
        XCTAssertEqual(viewModel.state(first)?.setting.key, "autohide")
        XCTAssertEqual(viewModel.state(third)?.setting.key, "tilesize")
    }

    /// Duplicate ids through the reader seam: the first result wins entirely, so
    /// current and original stay the coherent pair from that first result.
    func testReaderRefreshWithDuplicateIdsKeepsFirstCurrentAndOriginalPair() async throws {
        let first = try makeSetting(entryJSON(id: "dup", category: "Dock", key: "autohide"))
        let second = try makeSetting(entryJSON(id: "dup", category: "Dock", key: "tilesize"))
        let disk = FakeSettingsDisk(seed: [first.domain: [first.key: .boolean(true), second.key: .boolean(false)]])
        let outcome = await SettingsReader.refresh(
            states: [LiveSetting(setting: first), LiveSetting(setting: second)],
            disk: disk
        )
        XCTAssertEqual(outcome.states[0].current, .boolean(true))
        XCTAssertEqual(outcome.states[0].original, .value(.boolean(true)))
    }

    /// An edit staged while a refresh is in flight must survive the refresh publish;
    /// an untouched setting still takes the reader's disk update. The read hook
    /// stages the edit and changes the other key on disk before the read returns.
    @MainActor
    func testRefreshPreservesEditStagedMidRefreshAndUpdatesUntouchedDiskValues() async throws {
        let setting = try boolSetting()
        let other = try makeSetting(entryJSON(id: "other", category: "Dock", key: "tilesize"))
        let disk = FakeSettingsDisk(seed: [setting.domain: [setting.key: .boolean(false), other.key: .boolean(false)]])
        let viewModel = SettingsViewModel(settings: [setting, other], disk: disk)
        await viewModel.refresh()

        disk.onRead = { [weak viewModel, weak disk] in
            guard let disk else { return }
            disk.setStoredValue(.boolean(true), domain: other.domain, key: other.key)
            await MainActor.run { viewModel?.stage(setting, on: true) }
        }
        await viewModel.refresh()

        XCTAssertEqual(viewModel.state(setting)?.staged, .boolean(true), "edit staged mid-refresh must survive")
        XCTAssertEqual(viewModel.state(other)?.current, .boolean(true), "untouched id takes the reader disk update")
    }

    /// An edit staged during the very first refresh must not lose the original
    /// capture: the reader's current/original still publish for that id, the
    /// staged edit survives, and Apply then works instead of failing forever.
    @MainActor
    func testRefreshCapturesOriginalWhenEditStagedDuringFirstRefresh() async throws {
        let setting = try boolSetting()
        let disk = FakeSettingsDisk(seed: [setting.domain: [setting.key: .boolean(false)]])
        let viewModel = SettingsViewModel(settings: [setting], disk: disk)
        XCTAssertNil(viewModel.state(setting)?.original)

        disk.onRead = { [weak viewModel] in
            await MainActor.run { viewModel?.stage(setting, on: true) }
        }
        await viewModel.refresh()

        XCTAssertEqual(viewModel.state(setting)?.current, .boolean(false))
        XCTAssertEqual(viewModel.state(setting)?.original, .value(.boolean(false)), "first-refresh capture must survive a mid-refresh stage")
        XCTAssertEqual(viewModel.state(setting)?.staged, .boolean(true), "mid-refresh edit must survive")
        disk.onRead = nil
        let applied = await viewModel.applyPending()
        XCTAssertTrue(applied)
    }

    /// ABA during a refresh: the reader captures E (true) for a key, then a later
    /// key's read hook runs revert+apply+revert on it, ending staged/applied equal
    /// to the snapshot but current back at the original (false). The stale
    /// captured E must not overwrite that newer current at publish.
    @MainActor
    func testRefreshDoesNotPublishStaleValueAfterMidRefreshRevertApplyRevert() async throws {
        let setting = try boolSetting()
        let other = try makeSetting(entryJSON(id: "other", category: "Dock", key: "tilesize"))
        let disk = FakeSettingsDisk(seed: [setting.domain: [setting.key: .boolean(false), other.key: .boolean(false)]])
        disk.failingDomains = [setting.domain]
        let viewModel = SettingsViewModel(settings: [setting, other], disk: disk)
        await viewModel.refresh()
        XCTAssertEqual(viewModel.state(setting)?.original, .value(.boolean(false)))

        // Snapshot for the measured refresh: current=E (true), original=O (false).
        disk.setStoredValue(.boolean(true), domain: setting.domain, key: setting.key)
        await viewModel.refresh()
        XCTAssertEqual(viewModel.state(setting)?.current, .boolean(true))
        XCTAssertEqual(viewModel.state(setting)?.applied, false)
        XCTAssertNil(viewModel.state(setting)?.staged)

        disk.onReadKey = { [weak viewModel] _, key in
            guard key == other.key, let viewModel else { return }
            _ = await viewModel.revert(setting)
            await viewModel.stage(setting, on: true)
            _ = await viewModel.applyPending()
            _ = await viewModel.revert(setting)
        }
        await viewModel.refresh()

        XCTAssertEqual(disk.storedValue(domain: setting.domain, key: setting.key), .boolean(false))
        XCTAssertEqual(viewModel.state(setting)?.current, .boolean(false), "stale captured value must not overwrite newer current")
        XCTAssertNil(viewModel.state(setting)?.staged)
        XCTAssertEqual(viewModel.state(setting)?.applied, false)
    }

    /// An edit staged while a revert write is in flight must survive the successful
    /// restore, instead of being cleared with the pre-revert staged state.
    @MainActor
    func testRevertPreservesEditStagedDuringRestore() async throws {
        let setting = try makeSetting(entryJSON(
            id: "int", category: "Dock", key: "tilesize", type: "integer", on: "48", off: "64"
        ))
        let disk = FakeSettingsDisk(seed: [setting.domain: [setting.key: .integer(64)]])
        let viewModel = SettingsViewModel(settings: [setting], disk: disk)
        await viewModel.refresh()
        viewModel.stageOption(setting, stringValue: "48")
        let applied = await viewModel.applyPending()
        XCTAssertTrue(applied)

        disk.onWrite = { [weak viewModel] in
            await MainActor.run { viewModel?.stageOption(setting, stringValue: "20") }
        }
        let reverted = await viewModel.revert(setting)
        XCTAssertTrue(reverted)
        XCTAssertEqual(disk.storedValue(domain: setting.domain, key: setting.key), .integer(64))
        XCTAssertEqual(viewModel.state(setting)?.current, .integer(64))
        XCTAssertEqual(viewModel.state(setting)?.staged, .integer(20), "edit staged mid-revert must survive a successful revert")
    }

    /// A bulk domain read that throws falls back to per-key reads: the per-key value
    /// (true, not the false fallback) is what refresh publishes, with no error shown.
    @MainActor
    func testRefreshFallsBackToPerKeyReadsWhenDomainReadFails() async throws {
        let setting = try boolSetting()
        let disk = FakeSettingsDisk(seed: [setting.domain: [setting.key: .boolean(true)]])
        disk.failingDomains = [setting.domain]
        let viewModel = SettingsViewModel(settings: [setting], disk: disk)
        await viewModel.refresh()
        XCTAssertEqual(viewModel.state(setting)?.current, .boolean(true))
        XCTAssertEqual(viewModel.state(setting)?.original, .value(.boolean(true)))
        XCTAssertNil(viewModel.errorMessage)
    }

    /// A container-looking string must not be captured as the revert original:
    /// revert would write the plist text back as a plain string.
    @MainActor
    func testRefreshDoesNotCaptureContainerStringAsOriginal() async throws {
        let setting = try makeSetting(entryJSON(
            id: "str", domain: "com.example.test", key: "payload", type: "string", on: "\"on\"", off: "\"off\""
        ))
        let disk = FakeSettingsDisk(seed: [setting.domain: [setting.key: .string("{ k = v; }")]])
        let viewModel = SettingsViewModel(settings: [setting], disk: disk)
        await viewModel.refresh()
        XCTAssertNil(viewModel.state(setting)?.original)
        XCTAssertEqual(viewModel.state(setting)?.current, setting.fallbackValue)
    }

    /// A disk value that will not parse as its declared type is not captured either;
    /// the row shows the registry fallback until a readable value appears.
    @MainActor
    func testRefreshDoesNotCaptureUnparsableValueAsOriginal() async throws {
        let setting = try makeSetting(entryJSON(
            id: "int", category: "Dock", key: "tilesize", type: "integer", on: "48", off: "64"
        ))
        let disk = FakeSettingsDisk(seed: [setting.domain: [setting.key: .string("not-a-number")]])
        let viewModel = SettingsViewModel(settings: [setting], disk: disk)
        await viewModel.refresh()
        XCTAssertNil(viewModel.state(setting)?.original)
        XCTAssertEqual(viewModel.state(setting)?.current, .integer(64))
    }

    /// Supported macOS ranges gate staging: an unsupported row rejects both toggle
    /// and custom edits without touching disk, while the same row stages on a
    /// supported OS.
    @MainActor
    func testStageAndApplyRespectMacOSAvailability() async throws {
        let gatedBool = try makeSetting(entryJSON(
            id: "gated-bool", category: "Dock", key: "autohide",
            extra: ", \"minMacOS\": \"26\""
        ))
        let gatedInt = try makeSetting(entryJSON(
            id: "gated-int", category: "Dock", key: "tilesize", type: "integer", on: "48", off: "64",
            extra: ", \"minMacOS\": \"26\""
        ))
        let old = OperatingSystemVersion(majorVersion: 15, minorVersion: 4, patchVersion: 0)
        let disk = FakeSettingsDisk(seed: [
            gatedBool.domain: [gatedBool.key: .boolean(false), gatedInt.key: .integer(64)],
        ])
        let oldVM = SettingsViewModel(settings: [gatedBool, gatedInt], disk: disk, osVersion: old)
        await oldVM.refresh()

        XCTAssertEqual(oldVM.availability(gatedBool), .unsupported)
        XCTAssertFalse(oldVM.isAvailable(gatedBool))
        XCTAssertEqual(oldVM.availabilityBadge(gatedBool), "Requires macOS 26+")
        XCTAssertNotNil(oldVM.availabilityMessage(gatedBool))

        oldVM.stage(gatedBool, on: true)
        XCTAssertNil(oldVM.state(gatedBool)?.staged)
        XCTAssertNotNil(oldVM.errorMessage)
        oldVM.clearError()
        oldVM.stageOption(gatedInt, stringValue: "48")
        XCTAssertNil(oldVM.state(gatedInt)?.staged)
        XCTAssertNotNil(oldVM.errorMessage)
        _ = await oldVM.applyPending()
        XCTAssertEqual(disk.storedValue(domain: gatedBool.domain, key: gatedBool.key), .boolean(false))
        XCTAssertEqual(disk.storedValue(domain: gatedInt.domain, key: gatedInt.key), .integer(64))
        XCTAssertFalse(oldVM.canRevert(gatedBool))

        let new = SettingsViewModel(
            settings: [gatedBool, gatedInt],
            disk: disk,
            osVersion: OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)
        )
        await new.refresh()
        XCTAssertTrue(new.isAvailable(gatedBool))
        new.stage(gatedBool, on: true)
        new.stageOption(gatedInt, stringValue: "48")
        XCTAssertEqual(new.state(gatedBool)?.staged, .boolean(true))
        XCTAssertEqual(new.state(gatedInt)?.staged, .integer(48))
        let applied = await new.applyPending()
        XCTAssertTrue(applied)
        XCTAssertEqual(disk.storedValue(domain: gatedBool.domain, key: gatedBool.key), .boolean(true))
        XCTAssertEqual(disk.storedValue(domain: gatedInt.domain, key: gatedInt.key), .integer(48))
    }

    /// Entries without version metadata remain usable and surface an Unverified
    /// badge/message rather than being disabled.
    @MainActor
    func testUnverifiedSettingStaysAvailableAndStages() throws {
        let plain = try makeSetting(entryJSON(id: "plain", category: "Dock"))
        let viewModel = SettingsViewModel(
            settings: [plain],
            osVersion: OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0)
        )
        XCTAssertEqual(viewModel.availability(plain), .unverified)
        XCTAssertTrue(viewModel.isAvailable(plain))
        XCTAssertEqual(viewModel.availabilityBadge(plain), "Unverified")
        XCTAssertNotNil(viewModel.availabilityMessage(plain))
        viewModel.stage(plain, on: true)
        XCTAssertEqual(viewModel.state(plain)?.staged, .boolean(true))
        XCTAssertNil(viewModel.errorMessage)
    }
}


// MARK: - Fake disk

enum FakeDiskError: Error, LocalizedError {
    case failed(String)
    var errorDescription: String? {
        if case .failed(let detail) = self { return detail }
        return nil
    }
}

/// In-memory `SettingsDisk` faithful to the engine contract the VM relies on:
/// per-key reads return canonical text (nil when absent), domain reads return the
/// whole domain as canonical text, writes store the typed value, deletes remove it.
/// Hooks run inside read/write/delete so a test can stage an edit mid-run.
final class FakeSettingsDisk: SettingsDisk, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: [String: SettingValue]]
    var failingWrites: Set<String> = []
    var failingDeletes: Set<String> = []
    /// Domains whose bulk read throws, exercising the reader's per-key fallback.
    var failingDomains: Set<String> = []
    var onWrite: (@Sendable () async -> Void)?
    var onDelete: (@Sendable () async -> Void)?
    var onRead: (@Sendable () async -> Void)?
    /// Runs after a per-key value is captured, before it is returned.
    var onReadKey: (@Sendable (String, String) async -> Void)?

    init(seed: [String: [String: SettingValue]] = [:]) {
        storage = seed
    }

    static func target(domain: String, key: String) -> String {
        "\(domain)\u{0}\(key)"
    }

    func storedValue(domain: String, key: String) -> SettingValue? {
        lock.lock(); defer { lock.unlock() }
        return storage[domain]?[key]
    }

    func setStoredValue(_ value: SettingValue?, domain: String, key: String) {
        lock.lock(); defer { lock.unlock() }
        if let value {
            storage[domain, default: [:]][key] = value
        } else {
            storage[domain]?[key] = nil
        }
    }

    func read(domain: String, key: String) async throws -> String? {
        let text = storedValue(domain: domain, key: key)?.canonicalText
        if let onReadKey { await onReadKey(domain, key) }
        return text
    }

    func readDomain(_ domain: String) async throws -> [String: String] {
        if let onRead { await onRead() }
        return try domainTexts(domain)
    }

    private func domainTexts(_ domain: String) throws -> [String: String] {
        lock.lock(); defer { lock.unlock() }
        guard !failingDomains.contains(domain) else {
            throw FakeDiskError.failed("domain read failed for \(domain)")
        }
        return (storage[domain] ?? [:]).mapValues(\.canonicalText)
    }

    private func lockedWrite(_ value: SettingValue, for setting: DefaultSetting) throws {
        lock.lock(); defer { lock.unlock() }
        guard !failingWrites.contains(Self.target(domain: setting.domain, key: setting.key)) else {
            throw FakeDiskError.failed("write failed for \(setting.id)")
        }
        storage[setting.domain, default: [:]][setting.key] = value
    }

    private func lockedDelete(domain: String, key: String) throws {
        lock.lock(); defer { lock.unlock() }
        guard !failingDeletes.contains(Self.target(domain: domain, key: key)) else {
            throw FakeDiskError.failed("delete failed for \(domain) \(key)")
        }
        storage[domain]?[key] = nil
    }

    func write(_ value: SettingValue, for setting: DefaultSetting) async throws {
        if let onWrite { await onWrite() }
        try lockedWrite(value, for: setting)
    }

    func delete(domain: String, key: String) async throws {
        if let onDelete { await onDelete() }
        try lockedDelete(domain: domain, key: key)
    }
}
