import Foundation

/// Reads live values off disk and merges them into `LiveSetting` state. Owns the domain
/// read units, the per-key fallback reads, the plist-container guard, and the decision
/// to capture an original for revert. Publishing stays in the view model.
enum SettingsReader {
    struct Outcome: Sendable {
        var states: [LiveSetting]
        var failureCount: Int
        var firstError: String?
    }

    private static let pseudoDomain = "kCFPreferencesAnyApplication"

    private struct ReadUnit: Sendable {
        let domain: String
        let entries: [DefaultSetting]
        let bulk: Bool
    }

    private struct ReadResult: Sendable {
        let setting: DefaultSetting
        let text: String?
        let error: String?
    }

    /// One spawn per domain covers every entry in it; `kCFPreferencesAnyApplication` is a
    /// CFPreferences pseudo-domain with no domain of its own, so its entries stay on the
    /// per-key path. A domain whose bulk output will not parse falls back to per-key
    /// reads, so a parse failure never becomes a user-visible error.
    static func refresh(states: [LiveSetting], disk: any SettingsDisk) async -> Outcome {
        let settings = states.map(\.setting)
        var indexById: [String: Int] = [:]
        for (index, state) in states.enumerated() where indexById[state.setting.id] == nil {
            indexById[state.setting.id] = index
        }
        let units = readUnits(for: settings)
        let results = await BatchExecutor.map(units) { unit in
            if unit.bulk, let values = try? await disk.readDomain(unit.domain) {
                return unit.entries.map { ReadResult(setting: $0, text: values[$0.key], error: nil) }
            }
            return await readPerKey(unit.entries, disk: disk)
        }
        var next = states
        var failureCount = 0
        var firstError: String?
        var processedIds = Set<String>()
        for result in results.joined() {
            // One result per id, first wins entirely for both current and original:
            // a duplicate result must not pair a later current with the first original.
            guard processedIds.insert(result.setting.id).inserted else { continue }
            guard let index = indexById[result.setting.id] else { continue }
            var state = next[index]
            if let error = result.error {
                // Transient read error: keep prior state, leave absent if never set.
                failureCount += 1
                if firstError == nil { firstError = error }
                continue
            }
            if let text = result.text, !isPlistContainer(text),
               let parsed = SettingValue.parse(text, as: result.setting.type) {
                state.current = parsed
                if state.original == nil { state.original = .value(parsed) }
            } else {
                // Absent, or a value that will not parse as its declared type: show the
                // registry fallback and, when absent, capture that nothing is on disk.
                state.current = state.setting.fallbackValue
                if result.text == nil, state.original == nil { state.original = .absent }
            }
            if state.staged == state.current {
                state.staged = nil
            }
            next[index] = state
        }
        return Outcome(states: next, failureCount: failureCount, firstError: firstError)
    }

    /// Domains in stable order, so a refresh always spawns the same way.
    private static func readUnits(for settings: [DefaultSetting]) -> [ReadUnit] {
        var units: [ReadUnit] = []
        for domain in Set(settings.map(\.domain)).sorted() {
            let entries = settings.filter { $0.domain == domain }
            if domain == pseudoDomain {
                units.append(contentsOf: entries.map { ReadUnit(domain: domain, entries: [$0], bulk: false) })
            } else {
                units.append(ReadUnit(domain: domain, entries: entries, bulk: true))
            }
        }
        return units
    }

    /// One spawn per entry. Used for the pseudo-domain and as the bulk path's fallback.
    private static func readPerKey(_ entries: [DefaultSetting], disk: any SettingsDisk) async -> [ReadResult] {
        var results: [ReadResult] = []
        for setting in entries {
            do {
                let text = try await disk.read(domain: setting.domain, key: setting.key)
                results.append(ReadResult(setting: setting, text: text, error: nil))
            } catch {
                results.append(ReadResult(setting: setting, text: nil, error: error.localizedDescription))
            }
        }
        return results
    }

    /// Any text parses as a String, so a dictionary or array read back as a plist
    /// container must be rejected explicitly or revert would write it as a string.
    private static func isPlistContainer(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        return trimmed.hasPrefix("{") || trimmed.hasPrefix("(")
    }
}
