import Foundation

enum RegistryError: Error, LocalizedError {
    case missingFile
    case invalidEntry(String)
    case duplicate(String)

    var errorDescription: String? {
        switch self {
        case .missingFile:
            "Could not find tweaks.json in the app bundle."
        case .invalidEntry(let detail):
            "Invalid registry entry: \(detail)"
        case .duplicate(let detail):
            "Duplicate registry entry: \(detail)"
        }
    }
}

/// The tweak registry: bundle lookup, decode, and the checks the app relies on.
enum Registry {
    static func load() throws -> [DefaultSetting] {
        for bundle in bundles() {
            if let url = bundle.url(forResource: "tweaks", withExtension: "json") {
                let data = try Data(contentsOf: url)
                let decoded = try JSONDecoder().decode([DefaultSetting].self, from: data)
                try validate(decoded)
                return decoded
            }
        }
        throw RegistryError.missingFile
    }

    /// The app ships the registry in `Contents/Resources/SwiftDefaults_SwiftDefaults.bundle`.
    /// `Bundle.module` fatalErrors when the toolchain looks for the bundle in the app root,
    /// so read the shipped bundle first and keep `Bundle.module` for SwiftPM builds only.
    private static func bundles() -> [Bundle] {
        let main = Bundle.main
        if let url = main.url(forResource: "SwiftDefaults_SwiftDefaults", withExtension: "bundle"),
           let bundle = Bundle(url: url) {
            return [bundle, main]
        }
        #if SWIFT_PACKAGE
        return [Bundle.module, main]
        #else
        return [main]
        #endif
    }

    static func validate(_ entries: [DefaultSetting]) throws {
        let knownCategories = Set(CategoryCatalog.all.map(\.name))
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-")
        var ids = Set<String>()
        var targets = Set<String>()
        for entry in entries {
            guard ids.insert(entry.id).inserted else {
                throw RegistryError.duplicate("id \(entry.id)")
            }
            let target = "\(entry.domain)\u{0}\(entry.key)"
            guard targets.insert(target).inserted else {
                throw RegistryError.duplicate("domain+key \(entry.domain) \(entry.key)")
            }
            guard knownCategories.contains(entry.category) else {
                throw RegistryError.invalidEntry("\(entry.id): unknown category \(entry.category); add it to CategoryCatalog")
            }
            for field in [entry.domain, entry.key] {
                guard !field.isEmpty,
                      !field.hasPrefix("-"),
                      field.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
                      field.rangeOfCharacter(from: allowed.inverted) == nil
                else {
                    throw RegistryError.invalidEntry("\(entry.id): domain/key \(entry.domain) \(entry.key)")
                }
            }
            let minMacOS = try validatedMacOSBound(entry.minMacOS, field: "minMacOS", id: entry.id)
            let maxMacOS = try validatedMacOSBound(entry.maxMacOS, field: "maxMacOS", id: entry.id)
            if let minMacOS, let maxMacOS, !MacOSVersion.rangeIsOrdered(min: minMacOS, max: maxMacOS) {
                throw RegistryError.invalidEntry(
                    "\(entry.id): minMacOS \(minMacOS.text) is after maxMacOS \(maxMacOS.text)"
                )
            }
        }
        // A category is either fully split into subcategories or fully flat, so the
        // sidebar never shows one section at category level and another one deeper.
        for (category, group) in Dictionary(grouping: entries, by: \.category) {
            guard let unlabelled = group.first(where: { $0.subcategory == nil }) else { continue }
            guard group.contains(where: { $0.subcategory != nil }) else { continue }
            throw RegistryError.invalidEntry("\(category): \(unlabelled.id) has no subcategory, but others in the category do")
        }
    }

    /// Validates one optional `minMacOS`/`maxMacOS` boundary; nil stays unverified.
    private static func validatedMacOSBound(
        _ text: String?,
        field: String,
        id: String
    ) throws -> MacOSVersion? {
        guard let text else { return nil }
        guard let parsed = MacOSVersion(text) else {
            throw RegistryError.invalidEntry(
                "\(id): \(field) must be major or major.minor, got \(text)"
            )
        }
        return parsed
    }
}
