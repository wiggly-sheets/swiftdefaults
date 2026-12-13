import Foundation

/// One registry category and the sidebar section it belongs to. This is the only table
/// mapping a category name to a group and an icon: the sidebar grouping below and the
/// sidebar view both read it.
struct SettingCategory: Identifiable, Sendable {
    let name: String
    let group: String
    let icon: String

    var id: String { name }
}

enum CategoryCatalog {
    static let groups = ["System", "Input", "Apps"]
    /// Defensive only: a validated registry never reaches this (Registry.validate
    /// rejects unknown categories at load). It covers unvalidated seam settings that
    /// reach sidebar grouping directly, so they appear instead of vanishing.
    static let fallbackGroup = "Other"
    static let fallbackIcon = "square.grid.2x2"

    static let all: [SettingCategory] = [
        SettingCategory(name: "Appearance", group: "System", icon: "paintpalette"),
        SettingCategory(name: "Desktop", group: "System", icon: "desktopcomputer"),
        SettingCategory(name: "Dock", group: "System", icon: "dock.rectangle"),
        SettingCategory(name: "Finder", group: "System", icon: "folder"),
        SettingCategory(name: "Menu Bar", group: "System", icon: "menubar.rectangle"),
        SettingCategory(name: "Screenshots", group: "System", icon: "camera"),
        SettingCategory(name: "Window Manager", group: "System", icon: "macwindow"),
        SettingCategory(name: "Mission Control", group: "System", icon: "square.grid.3x3"),
        SettingCategory(name: "Miscellaneous", group: "System", icon: "squareshape.squareshape.dashed"),
        SettingCategory(name: "Windows", group: "System", icon: "macwindow.on.rectangle"),
        SettingCategory(name: "Keyboard", group: "Input", icon: "keyboard"),
        SettingCategory(name: "Trackpad", group: "Input", icon: "cursorarrow.rays"),
        SettingCategory(name: "Mouse", group: "Input", icon: "cursorarrow.click"),
        SettingCategory(name: "Xcode", group: "Apps", icon: "hammer"),
        SettingCategory(name: "TextEdit", group: "Apps", icon: "doc.text"),
        SettingCategory(name: "Safari", group: "Apps", icon: "safari"),
        SettingCategory(name: "Activity Monitor", group: "Apps", icon: "gauge.with.dots.needle.67percent"),
        SettingCategory(name: "Feedback Assistant", group: "Apps", icon: "exclamationmark.bubble"),
        SettingCategory(name: "Simulator", group: "Apps", icon: "iphone.gen3"),
        SettingCategory(name: "Time Machine", group: "Apps", icon: "clock.arrow.trianglehead.counterclockwise.rotate.90"),
        SettingCategory(name: "Messages", group: "Apps", icon: "message"),
    ]

    private static let byName = Dictionary(uniqueKeysWithValues: all.map { ($0.name, $0) })

    static func category(named name: String) -> SettingCategory {
        byName[name] ?? SettingCategory(name: name, group: fallbackGroup, icon: fallbackIcon)
    }
}

/// One subcategory section of a split category, with the item count the sidebar shows.
struct SidebarSubcategory: Identifiable, Equatable, Sendable {
    let name: String
    let count: Int

    var id: String { name }
}

/// One sidebar category with its icon. `subcategories` is empty when it stays flat.
struct SidebarCategory: Identifiable, Sendable {
    let name: String
    let icon: String
    let subcategories: [SidebarSubcategory]

    var id: String { name }
}

/// A sidebar section holding categories.
struct SidebarGroup: Identifiable, Sendable {
    let name: String
    let categories: [SidebarCategory]

    var id: String { name }
}

/// What the sidebar has selected: a whole category or one of its subcategories.
enum SidebarSelection: Hashable, Sendable {
    case category(String)
    case subcategory(category: String, name: String)
}

/// Builds the sidebar tree from the loaded registry, in catalog order.
/// Also owns detail-pane filtering: which settings a selection plus search shows,
/// and the pane title for a selection. Pure functions over settings and selection.
enum SidebarModel {
    static func groups(for settings: [DefaultSetting]) -> [SidebarGroup] {
        let present = Set(settings.map(\.category))
        var groups: [SidebarGroup] = []
        for group in CategoryCatalog.groups {
            let categories = CategoryCatalog.all
                .filter { $0.group == group && present.contains($0.name) }
                .map { node(for: $0, in: settings) }
            if !categories.isEmpty {
                groups.append(SidebarGroup(name: group, categories: categories))
            }
        }
        let known = Set(CategoryCatalog.all.map(\.name))
        let unknown = present.subtracting(known).sorted()
        if !unknown.isEmpty {
            groups.append(SidebarGroup(
                name: CategoryCatalog.fallbackGroup,
                categories: unknown.map { node(for: CategoryCatalog.category(named: $0), in: settings) }
            ))
        }
        return groups
    }

    /// Settings the detail pane shows for a selection and search text. A subcategory
    /// selection scopes to that subcategory only; search then matches title,
    /// description, key, category, domain, or id.
    static func filteredSettings(
        _ settings: [DefaultSetting],
        selection: SidebarSelection?,
        searchText: String
    ) -> [DefaultSetting] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let scoped: [DefaultSetting]
        switch selection {
        case .category(let name):
            scoped = settings.filter { $0.category == name }
        case .subcategory(let category, let name):
            scoped = settings.filter { $0.category == category && $0.subcategory == name }
        case nil:
            scoped = settings
        }
        if query.isEmpty {
            return scoped
        }
        return scoped.filter { setting in
            setting.title.localizedCaseInsensitiveContains(query)
                || setting.description.localizedCaseInsensitiveContains(query)
                || setting.key.localizedCaseInsensitiveContains(query)
                || setting.category.localizedCaseInsensitiveContains(query)
                || setting.domain.localizedCaseInsensitiveContains(query)
                || setting.id.localizedCaseInsensitiveContains(query)
        }
    }

    /// `@SceneStorage` form of a selection. Category names never contain `|`.
    static func storageKey(for selection: SidebarSelection?) -> String {
        switch selection {
        case .category(let name):
            "category|\(name)"
        case .subcategory(let category, let name):
            "subcategory|\(category)|\(name)"
        case nil:
            "all"
        }
    }

    static func selection(forStorageKey key: String) -> SidebarSelection? {
        let parts = key.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        switch parts.first {
        case "category" where parts.count == 2:
            return .category(parts[1])
        case "subcategory" where parts.count == 3:
            return .subcategory(category: parts[1], name: parts[2])
        default:
            return nil
        }
    }

    /// Title for the detail pane: the picked subcategory, else its category, else All.
    static func selectedTitle(for selection: SidebarSelection?) -> String {
        switch selection {
        case .category(let name), .subcategory(_, let name):
            name
        case nil:
            "All"
        }
    }

    /// Registry subcategories of a category, in first-seen order, each with its count.
    private static func node(for category: SettingCategory, in settings: [DefaultSetting]) -> SidebarCategory {
        var order: [String] = []
        var counts: [String: Int] = [:]
        for setting in settings where setting.category == category.name {
            guard let subcategory = setting.subcategory else { continue }
            if counts[subcategory] == nil {
                order.append(subcategory)
            }
            counts[subcategory, default: 0] += 1
        }
        let subcategories = order.map { SidebarSubcategory(name: $0, count: counts[$0] ?? 0) }
        return SidebarCategory(name: category.name, icon: category.icon, subcategories: subcategories)
    }
}
