import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers

/// Owns the loaded registry and the window's published state, and sequences stage /
/// apply / reset / revert / discard. Everything else is delegated: registry checks in
/// `Registry`, reading live values in `SettingsReader` over the injected
/// `SettingsDisk`, profile transfer (export selection, import counting) in
/// `ProfileTransfer`, relaunch prompt content in `AppRelaunch`, sidebar grouping and
/// detail filtering in `SidebarModel`, and batching in `BatchExecutor`.
@MainActor
final class SettingsViewModel: ObservableObject {
    @Published private(set) var states: [LiveSetting] = []
    @Published var selection: SidebarSelection?
    @Published var searchText = ""
    @Published private(set) var errorMessage: String?
    @Published private(set) var isLoading = false
    /// In-flight apply, reset or single revert. Set by the view model itself so every
    /// entry point takes part in the same re-entry guard.
    @Published private(set) var isApplying = false
    /// Apps that must relaunch for the values just written to show. Filled only by a
    /// write, never at load, so the prompt appears after the user asked for a change.
    @Published private(set) var relaunchApps: [String] = []
    @Published private(set) var relaunchNeedsLogout = false

    private var stateIndex: [String: Int] = [:]

    private let disk: any SettingsDisk
    private let osVersion: OperatingSystemVersion

    /// `settings` is a preloaded-registry seam for tests; production starts empty and
    /// fills through `load()`. `disk` defaults to the live engine; tests inject a fake.
    init(
        settings: [DefaultSetting] = [],
        disk: any SettingsDisk = LiveSettingsDisk(),
        osVersion: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion
    ) {
        self.disk = disk
        self.osVersion = osVersion
        setStates(settings.map { LiveSetting(setting: $0) })
    }

    var settings: [DefaultSetting] { states.map(\.setting) }

    /// Registry entries after the user's show/hide filters for unsupported and
    /// unverified settings. Defaults to showing both so nothing disappears by surprise.
    var visibleSettings: [DefaultSetting] {
        settings.filter { setting in
            switch setting.availability(on: osVersion) {
            case .supported:
                return true
            case .unsupported:
                return UserDefaults.standard.object(forKey: "showUnsupported") as? Bool ?? true
            case .unverified:
                return UserDefaults.standard.object(forKey: "showUnverified") as? Bool ?? true
            }
        }
    }

    var groupedCategories: [SidebarGroup] { SidebarModel.groups(for: visibleSettings) }

    var filteredSettings: [DefaultSetting] {
        SidebarModel.filteredSettings(visibleSettings, selection: selection, searchText: searchText)
    }

    var selectedTitle: String {
        SidebarModel.selectedTitle(for: selection)
    }

    // MARK: - Per-setting state

    func state(_ setting: DefaultSetting) -> LiveSetting? {
        stateIndex[setting.id].map { states[$0] }
    }

    func canRevert(_ setting: DefaultSetting) -> Bool {
        state(setting)?.applied ?? false
    }

    /// Display value: a staged edit wins over what is on disk.
    func stagedString(_ setting: DefaultSetting) -> String {
        state(setting)?.displayed.canonicalText ?? setting.fallbackValue.canonicalText
    }

    func stagedIsOn(_ setting: DefaultSetting) -> Bool {
        state(setting)?.isOn ?? false
    }

    var pendingCount: Int { states.filter { $0.staged != nil }.count }

    var hasPending: Bool { pendingCount > 0 }

    var canRevertAll: Bool { states.contains { $0.applied } }

    var isResetDisabled: Bool { !hasPending && !canRevertAll }

    func hasStaged(_ setting: DefaultSetting) -> Bool {
        state(setting)?.staged != nil
    }

    // MARK: - macOS availability

    func availability(_ setting: DefaultSetting) -> DefaultSetting.Availability {
        setting.availability(on: osVersion)
    }

    func isAvailable(_ setting: DefaultSetting) -> Bool {
        availability(setting) != .unsupported
    }

    func availabilityBadge(_ setting: DefaultSetting) -> String? {
        setting.availabilityBadge(on: osVersion)
    }

    func availabilityMessage(_ setting: DefaultSetting) -> String? {
        setting.availabilityMessage(on: osVersion)
    }

    /// Blocks staging for settings outside their supported macOS range. Unverified
    /// entries stay available so checkboxes and new OS releases do not hide them.
    private func ensureAvailable(_ setting: DefaultSetting) -> Bool {
        guard isAvailable(setting) else {
            let reason = setting.availabilityMessage(on: osVersion)
                ?? "not available on macOS \(osVersion.shortText)"
            errorMessage = "\(setting.title): \(reason)"
            return false
        }
        return true
    }

    /// Asks through `requestReset()`/`resetAll()` semantics: confirms only when the
    /// user left "Ask before Reset" on (unset counts as on, matching @AppStorage).
    func requestReset() {
        let confirm = UserDefaults.standard.object(forKey: "confirmReset") as? Bool ?? true
        guard confirm else {
            Task { await resetAll() }
            return
        }
        // App-modal, not a window alert: the toolbar button and the menu command
        // both reach here, possibly with the Settings window frontmost.
        let alert = NSAlert()
        alert.messageText = "Reset applied tweaks?"
        alert.informativeText = "Discard pending edits and restore every tweak this session applied."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Reset")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            Task { await resetAll() }
        }
    }

    // MARK: - Staging (memory only; nothing reaches disk before applyPending)

    /// Stage a boolean edit locally; no disk write until applyPending.
    func stage(_ setting: DefaultSetting, on: Bool) {
        guard ensureAvailable(setting) else { return }
        stage(setting, value: on ? setting.onValue : setting.offValue)
    }

    /// Stage a non-boolean edit locally; validates without writing.
    func stageOption(_ setting: DefaultSetting, stringValue: String) {
        guard ensureAvailable(setting) else { return }
        // File paths are staged as text; existence is not checked here.
        // String values keep edge spaces (e.g. " EEE d MMM HH:mm:ss ").
        let length = setting.type == .string
            ? stringValue.count
            : stringValue.trimmingCharacters(in: .whitespacesAndNewlines).count
        guard length <= 512 else {
            errorMessage = "Value for \(setting.id) exceeds 512 characters"
            return
        }
        let canonical = SettingValue.canonicalText(stringValue, as: setting.type)
        guard let value = SettingValue.parse(canonical, as: setting.type) else {
            errorMessage = "Could not parse value for \(setting.id)"
            return
        }
        stage(setting, value: value)
    }

    /// A value equal to what is on disk is not a change, so it clears the staged edit.
    private func stage(_ setting: DefaultSetting, value: SettingValue) {
        guard let index = stateIndex[setting.id] else { return }
        states[index].staged = value == states[index].current ? nil : value
    }

    /// Drops one setting's staged edit; disk value shows again.
    func discardPending(_ setting: DefaultSetting) {
        guard let index = stateIndex[setting.id] else { return }
        var next = states
        next[index].staged = nil
        setStates(next)
    }

    func discardPending() {
        var next = states
        for index in next.indices {
            next[index].staged = nil
        }
        setStates(next)
    }

    // MARK: - Disk

    /// Writes all staged edits and keeps failures staged. Only edits present when the
    /// run started are written; an edit staged meanwhile stays, and a written edit is
    /// cleared only if it was not re-staged in the meantime.
    @discardableResult
    func applyPending() async -> Bool {
        guard !isApplying else { return false }
        let snapshot = states
        var work: [(index: Int, setting: DefaultSetting, value: SettingValue)] = []
        var ok = true
        var firstError: String?
        for (index, state) in snapshot.enumerated() {
            guard let staged = state.staged else { continue }
            guard state.setting.availability(on: osVersion) != .unsupported else {
                ok = false
                if firstError == nil {
                    firstError = "\(state.setting.title) is not available on macOS \(osVersion.shortText); nothing was written"
                }
                continue
            }
            guard state.original != nil else {
                ok = false
                if firstError == nil {
                    firstError = "No original captured for \(state.setting.id); nothing was written"
                }
                continue
            }
            work.append((index, state.setting, staged))
        }
        guard !work.isEmpty else {
            if !ok {
                errorMessage = firstError
            }
            return ok
        }
        isApplying = true
        defer { isApplying = false }
        let disk = self.disk
        let outcomes = await BatchExecutor.map(work) { item in
            do {
                try await disk.write(item.value, for: item.setting)
                return (true, "")
            } catch {
                return (false, error.localizedDescription)
            }
        }
        var next = states
        var written: Set<String> = []
        for (item, outcome) in zip(work, outcomes) {
            guard outcome.0 else {
                ok = false
                if firstError == nil {
                    firstError = outcome.1
                }
                continue
            }
            next[item.index].current = item.value
            next[item.index].applied = true
            written.insert(item.setting.id)
            if next[item.index].staged == snapshot[item.index].staged {
                next[item.index].staged = nil
            }
        }
        setStates(next)
        errorMessage = firstError
        updateRelaunchPrompt(for: written)
        return ok
    }

    /// Discards edits staged when the run started, restores originals for applied
    /// tweaks. Merge mirrors `applyPending`: a restore that succeeds clears staged
    /// only if the edit was not re-staged meanwhile; a failed restore leaves staged
    /// untouched, so edits staged during the run are never silently dropped (the
    /// detail list is disabled during a run, so this is the programmatic seam).
    @discardableResult
    func resetAll() async -> Bool {
        guard !isApplying else { return false }
        let snapshot = states
        var work: [(index: Int, setting: DefaultSetting, original: LiveSetting.Original)] = []
        var ok = true
        var firstError: String?
        for (index, state) in snapshot.enumerated() where state.applied {
            guard let original = state.original else {
                ok = false
                if firstError == nil {
                    firstError = "No original value captured for \(state.setting.id); nothing was changed."
                }
                continue
            }
            work.append((index, state.setting, original))
        }
        guard !work.isEmpty else {
            discardPending()
            errorMessage = firstError
            return ok
        }
        isApplying = true
        defer { isApplying = false }
        let disk = self.disk
        let outcomes = await BatchExecutor.map(work) { item in
            do {
                try await Self.restore(item.original, for: item.setting, disk: disk)
                return ""
            } catch {
                return error.localizedDescription
            }
        }
        var next = states
        let workIds = Set(work.map(\.setting.id))
        var message = firstError
        var reverted: Set<String> = []
        for (item, failure) in zip(work, outcomes) {
            guard failure.isEmpty else {
                ok = false
                if message == nil {
                    message = failure
                }
                continue
            }
            // Preserve an edit staged during the run, unless it now equals disk.
            let restaged = next[item.index].staged != snapshot[item.index].staged
                ? next[item.index].staged : nil
            next[item.index].markReverted()
            if let restaged, restaged != next[item.index].current {
                next[item.index].staged = restaged
            }
            reverted.insert(item.setting.id)
        }
        // Non-work ids: drop edits present at the start, keep any staged meanwhile.
        for index in next.indices where !workIds.contains(next[index].setting.id) {
            if next[index].staged == snapshot[index].staged {
                next[index].staged = nil
            }
        }
        setStates(next)
        errorMessage = message
        updateRelaunchPrompt(for: reverted)
        return ok
    }

    func load() async {
        guard states.isEmpty else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            setStates(try Registry.load().map { LiveSetting(setting: $0) })
            await refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func clearError() {
        errorMessage = nil
    }

    /// Delegates reading to `SettingsReader` over the injected disk; results
    /// publish once, at the end. The publish merges against the snapshot the reader
    /// started from (mirroring `resetAll`): an edit staged, or an apply that
    /// published, while the reader was in flight must survive. An id whose only
    /// mid-run change is a staged edit still adopts the reader's current and
    /// captured original (an edit staged during the first load must not lose the
    /// original); an id whose applied, current or original moved mid-run keeps
    /// its newer state whole, so a stale captured value never overwrites it.
    /// A programmatic refresh can run while applying, so this guard cannot
    /// rely on the UI's disabled state alone.
    func refresh() async {
        guard !states.isEmpty else { return }
        let snapshot = states
        let outcome = await SettingsReader.refresh(states: snapshot, disk: disk)
        let snapshotById = Dictionary(
            snapshot.map { ($0.setting.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let incomingById = Dictionary(
            outcome.states.map { ($0.setting.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var next = states
        for index in next.indices {
            let id = next[index].setting.id
            guard let snap = snapshotById[id], let incoming = incomingById[id] else { continue }
            if next[index].applied == snap.applied, next[index].current == snap.current,
               next[index].original == snap.original {
                if next[index].staged == snap.staged {
                    next[index] = incoming
                } else {
                    next[index].current = incoming.current
                    next[index].original = incoming.original
                    if next[index].staged == incoming.current {
                        next[index].staged = nil
                    }
                }
            }
        }
        setStates(next)
        if let firstError = outcome.firstError {
            errorMessage = "\(outcome.failureCount) of \(settings.count) reads failed: \(firstError)"
        }
    }

    /// Restores the value read at load, parsed through the declared type.
    /// Deletes the key when it did not exist at load, restoring the system default.
    /// Shares the apply/reset guard so a row revert cannot interleave with a bulk run.
    @discardableResult
    func revert(_ setting: DefaultSetting) async -> Bool {
        guard !isApplying else { return false }
        guard let index = stateIndex[setting.id], let original = states[index].original else {
            errorMessage = "No original value captured for \(setting.id); nothing was changed."
            return false
        }
        let snapshotStaged = states[index].staged
        isApplying = true
        defer { isApplying = false }
        do {
            try await Self.restore(original, for: setting, disk: disk)
        } catch {
            // Failure keeps staged untouched, including any edit staged mid-run.
            errorMessage = error.localizedDescription
            return false
        }
        var next = states
        // Mirror `resetAll`: clear staged only if it did not change during the write.
        let restaged = next[index].staged != snapshotStaged ? next[index].staged : nil
        next[index].markReverted()
        if let restaged, restaged != next[index].current {
            next[index].staged = restaged
        }
        setStates(next)
        errorMessage = nil
        updateRelaunchPrompt(for: [setting.id])
        return true
    }

    /// The disk half of a revert: rewrite the captured value, or delete the key when it
    /// was absent at load. `nonisolated` so bulk batches spawn these off the main actor.
    private nonisolated static func restore(
        _ original: LiveSetting.Original,
        for setting: DefaultSetting,
        disk: any SettingsDisk
    ) async throws {
        switch original {
        case .value(let value):
            try await disk.write(value, for: setting)
        case .absent:
            try await disk.delete(domain: setting.domain, key: setting.key)
        }
    }

    private func setStates(_ newStates: [LiveSetting]) {
        // One state per id, first occurrence wins entirely: `validate()` rejects
        // duplicates in the shipped registry, but the `init(settings:)` seam must
        // not trap on them, so subsequent duplicate rows are dropped.
        var seen = Set<String>()
        states = newStates.filter { seen.insert($0.setting.id).inserted }
        stateIndex = Dictionary(
            states.enumerated().map { ($0.element.setting.id, $0.offset) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    // MARK: - Relaunch

    private func updateRelaunchPrompt(for ids: Set<String>) {
        let touched = settings.filter { ids.contains($0.id) }
        let prompt = AppRelaunch.prompt(for: touched)
        relaunchApps = prompt.apps
        relaunchNeedsLogout = prompt.needsLogout
    }

    func dismissRelaunchPrompt() {
        relaunchApps = []
        relaunchNeedsLogout = false
    }

    var relaunchMessage: String {
        AppRelaunch.message(apps: relaunchApps, needsLogout: relaunchNeedsLogout)
    }

    /// Runs only from the prompt button; a failure is reported, never retried.
    func relaunchAppsNow() async {
        let apps = relaunchApps
        dismissRelaunchPrompt()
        guard !apps.isEmpty else { return }
        let failures = await AppRelaunch.relaunch(apps)
        if !failures.isEmpty {
            errorMessage = "Could not relaunch \(failures.joined(separator: ", ")). Quit and reopen them yourself."
        }
    }

    // MARK: - Profiles

    /// JSON data for the export panel, via `ProfileTransfer`.
    func profileData() throws -> Data {
        try ProfileTransfer.exportData(states: states)
    }

    /// Resolves the file against this registry via `ProfileTransfer` and applies the
    /// staged states it returns. Nothing is written here; the normal Apply path does
    /// that, so revert still works. Callers must load/refresh first: import compares
    /// against `LiveSetting.current`, which holds the registry fallback until the
    /// first refresh reads disk.
    func importProfile(_ data: Data) throws -> ProfileImportResult {
        guard !isApplying, !isLoading else { throw ProfileError.busy }
        let transferred = try ProfileTransfer.importData(
            data,
            states: states,
            osVersion: osVersion
        )
        setStates(transferred.states)
        return transferred.result
    }

    // MARK: - Profile panels (used by Settings and the File menu)

    func exportProfile() {
        let data: Data
        do {
            data = try profileData()
        } catch {
            showProfileAlert(error.localizedDescription)
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "SwiftDefaults Profile.json"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try data.write(to: url)
                self.showProfileAlert("Profile saved to \(url.lastPathComponent).")
            } catch {
                self.showProfileAlert(error.localizedDescription)
            }
        }
    }

    func importProfile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                let data = try Data(contentsOf: url)
                self.showProfileAlert(try self.importProfile(data).summary)
            } catch {
                self.showProfileAlert(error.localizedDescription)
            }
        }
    }

    /// Panel outcomes are app-modal alerts, not a Settings window alert: the File
    /// menu reaches the same panels with the main window frontmost and Settings
    /// closed, so the message must appear where the panel completed.
    private func showProfileAlert(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "Profile"
        alert.informativeText = message
        alert.runModal()
    }
}
