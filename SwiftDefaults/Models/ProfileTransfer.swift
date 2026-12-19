import Foundation

/// Profile export/import against live setting state: which ids may leave this Mac,
/// the JSON bytes for the export panel, and resolving an imported file into staged
/// states with exact staged/unchanged counts. The view model only applies the
/// returned states and reports the result; `SettingsProfile` owns the file shape
/// and `plan()` resolution.
enum ProfileTransfer {
    /// Keys this Mac may export: present on disk, applied this session, or staged.
    static func exportableIds(in states: [LiveSetting]) -> Set<String> {
        Set(states.compactMap { state in
            let onDisk = state.original?.restoreValue != nil
            return state.applied || state.staged != nil || onDisk ? state.setting.id : nil
        })
    }

    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
    }

    static var macOSVersion: String {
        versionString(for: ProcessInfo.processInfo.operatingSystemVersion)
    }

    static func versionString(for version: OperatingSystemVersion) -> String {
        "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }

    /// JSON data for the export panel. Exports what the window shows, not a re-read,
    /// so staged edits travel too.
    static func exportData(states: [LiveSetting]) throws -> Data {
        var texts: [String: String] = [:]
        for state in states where texts[state.setting.id] == nil {
            texts[state.setting.id] = state.displayed.canonicalText
        }
        let profile = SettingsProfile.make(
            settings: states.map(\.setting),
            texts: texts,
            include: exportableIds(in: states),
            appVersion: appVersion,
            macOSVersion: macOSVersion
        )
        guard !profile.values.isEmpty else { throw ProfileError.empty }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(profile)
    }

    /// Resolves file bytes against the registry in `states` and stages every usable
    /// value into a copy of those states. Returns the new states plus the counts and
    /// notes the caller reports. Nothing is written to disk here. Callers must run
    /// this after load/refresh: the comparison is against `LiveSetting.current`,
    /// which is the registry fallback until the first refresh reads disk.
    static func importData(
        _ data: Data,
        states: [LiveSetting],
        osVersion: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion
    ) throws -> (states: [LiveSetting], result: ProfileImportResult) {
        let profile: SettingsProfile
        do {
            profile = try JSONDecoder().decode(SettingsProfile.self, from: data)
        } catch {
            throw ProfileError.invalidFile
        }
        guard profile.format <= SettingsProfile.currentFormat else {
            throw ProfileError.newerFormat(profile.format)
        }
        var plan = SettingsProfile.plan(
            profile,
            settings: states.map(\.setting),
            osVersion: osVersion
        )
        if let note = SettingsProfile.versionNote(
            profile: profile,
            currentMacOSVersion: versionString(for: osVersion)
        ) {
            plan.warnings.insert(note, at: 0)
        }
        var indexById: [String: Int] = [:]
        for (index, state) in states.enumerated() where indexById[state.setting.id] == nil {
            indexById[state.setting.id] = index
        }
        var next = states
        var staged = 0
        var unchanged = 0
        var cleared = 0
        var plannedIds = Set<String>()
        for item in plan.values {
            // One planned value per id, first wins entirely. `plan()` already reports
            // duplicate file entries as skipped, so a repeat here is dropped silently
            // rather than overwriting staged state or double-counting.
            guard plannedIds.insert(item.setting.id).inserted else { continue }
            guard let index = indexById[item.setting.id] else { continue }
            if next[index].current == item.value {
                // Clearing a prior staged edit is a discard the user should see counted.
                if next[index].staged != nil {
                    cleared += 1
                } else {
                    unchanged += 1
                }
                next[index].staged = nil
            } else {
                next[index].staged = item.value
                staged += 1
            }
        }
        return (next, ProfileImportResult(
            staged: staged,
            unchanged: unchanged,
            cleared: cleared,
            skipped: plan.skipped,
            warnings: plan.warnings
        ))
    }
}
