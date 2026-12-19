import Foundation
import XCTest
@testable import SwiftDefaults

/// The shipped registry, read through the same path the app uses at launch.
final class RegistryTests: XCTestCase {

    /// Also the `Bundle.module` check: this only passes if `tweaks.json` resolves from
    /// inside the test bundle. The count is not pinned here — it moves whenever a
    /// tweak is added — and the registry itself is still asserted non-empty.
    func testRegistryLoadsFromBundleModule() throws {
        XCTAssertFalse(try Registry.load().isEmpty)
    }

    /// A picker built from `options` must be able to show the setting's own on and off
    /// state. `load()` already rejects duplicate ids and targets, so that needs no
    /// separate test here.
    func testOptionsContainOnAndOffValues() throws {
        for entry in try Registry.load() {
            guard let options = entry.options else { continue }
            XCTAssertTrue(options.contains(entry.onValue), "\(entry.id) options miss onValue \(entry.onValue)")
            XCTAssertTrue(options.contains(entry.offValue), "\(entry.id) options miss offValue \(entry.offValue)")
        }
    }

    /// Every shipped category has a catalog entry, so the sidebar has one group and icon
    /// table. `load()` already validates, so this also pins that `validate()` accepts
    /// the shipped registry.
    func testEveryRegistryCategoryIsInTheCatalog() throws {
        let known = Set(CategoryCatalog.all.map(\.name))
        for entry in try Registry.load() {
            XCTAssertTrue(known.contains(entry.category), "category \(entry.category) is missing from CategoryCatalog")
        }
    }

    /// Settings whose key accepts any value beyond the listed presets declare it,
    /// while enumerated choices stay pickers.
    func testFreeFormSettingsAllowCustomValues() throws {
        let byId = Dictionary(uniqueKeysWithValues: try Registry.load().map { ($0.id, $0) })
        for id in [
            "dock-icon-size", "dock-large-size", "dock-autohide-animation", "dock-autohide-delay",
            "finder-toolbar-rollover-delay", "menubar-date-format", "mouse-scaling",
            "activity-monitor-update-period", "appearance-glass-corner-radius",
            "appearance-convolution-override", "screenshot-thumbnail-expiration",
            "keyboard-repeat-rate", "keyboard-repeat-delay", "menubar-status-item-spacing",
            "menubar-status-item-padding", "trackpad-tracking-speed",
        ] {
            XCTAssertEqual(try XCTUnwrap(byId[id]).allowsCustomValue, true, id)
        }
        for id in ["dock-position", "dock-minimize-effect", "screenshot-format", "finder-default-view-style"] {
            XCTAssertNotEqual(try XCTUnwrap(byId[id]).allowsCustomValue, true, id)
        }
    }

    // MARK: - Rejected registries

    func testValidateRejectsDuplicateID() throws {
        let entries = try makeSettings("[" + [entryJSON(id: "same", category: "Dock"), entryJSON(id: "same", category: "Dock")].joined(separator: ",") + "]")
        XCTAssertThrowsError(try Registry.validate(entries)) { error in
            XCTAssertTrue("\(error)".contains("id same"), "\(error)")
        }
    }

    func testValidateRejectsDuplicateDomainAndKey() throws {
        let entries = try makeSettings("[" + [
            entryJSON(id: "a", category: "Dock", domain: "com.apple.dock", key: "autohide"),
            entryJSON(id: "b", category: "Dock", domain: "com.apple.dock", key: "autohide"),
        ].joined(separator: ",") + "]")
        XCTAssertThrowsError(try Registry.validate(entries)) { error in
            XCTAssertTrue("\(error)".contains("domain+key"), "\(error)")
        }
    }

    func testValidateRejectsHalfSplitCategory() throws {
        let entries = try makeSettings("[" + [
            entryJSON(id: "a", category: "Dock", subcategory: "Behaviour"),
            entryJSON(id: "b", category: "Dock", key: "tilesize"),
        ].joined(separator: ",") + "]")
        XCTAssertThrowsError(try Registry.validate(entries)) { error in
            XCTAssertTrue("\(error)".contains("subcategory"), "\(error)")
        }
    }

    func testValidateAcceptsFullySplitAndFullyFlatCategories() throws {
        let split = try makeSettings("[" + [
            entryJSON(id: "a", category: "Dock", subcategory: "Behaviour"),
            entryJSON(id: "b", category: "Dock", subcategory: "Layout", key: "tilesize"),
        ].joined(separator: ",") + "]")
        XCTAssertNoThrow(try Registry.validate(split))
        let flat = try makeSettings("[" + [
            entryJSON(id: "a", category: "Dock"),
            entryJSON(id: "b", category: "Dock", key: "tilesize"),
        ].joined(separator: ",") + "]")
        XCTAssertNoThrow(try Registry.validate(flat))
    }

    func testValidateRejectsKeyLeadingHyphen() throws {
        let entries = try makeSettings("[" + entryJSON(id: "a", category: "Dock", key: "-autohide") + "]")
        XCTAssertThrowsError(try Registry.validate(entries)) { error in
            XCTAssertTrue("\(error)".contains("domain/key"), "\(error)")
        }
    }

    func testValidateRejectsUnknownCategory() throws {
        let entries = try makeSettings("[" + entryJSON(id: "a", category: "Probe") + "]")
        XCTAssertThrowsError(try Registry.validate(entries)) { error in
            XCTAssertTrue("\(error)".contains("unknown category Probe"), "\(error)")
        }
    }

    // MARK: - Sidebar grouping

    /// Defensive only: validated registries reject unknown categories at load
    /// (see `testValidateRejectsUnknownCategory`), so this exercises grouping fed
    /// unvalidated seam settings directly. An unknown category falls into the
    /// `Other` group instead of vanishing.
    func testSidebarGroupsFollowCatalogOrderAndKeepUnknownCategories() throws {
        let entries = try makeSettings("[" + [
            entryJSON(id: "a", category: "Dock", subcategory: "Behaviour"),
            entryJSON(id: "b", category: "Dock", subcategory: "Behaviour", key: "tilesize"),
            entryJSON(id: "c", category: "Keyboard"),
            entryJSON(id: "d", category: "Probe"),
        ].joined(separator: ",") + "]")
        let groups = SidebarModel.groups(for: entries)
        XCTAssertEqual(groups.map(\.name), ["System", "Input", CategoryCatalog.fallbackGroup])
        let dock = try XCTUnwrap(groups[0].categories.first)
        XCTAssertEqual(dock.name, "Dock")
        XCTAssertEqual(dock.icon, "dock.rectangle")
        XCTAssertEqual(dock.subcategories, [SidebarSubcategory(name: "Behaviour", count: 2)])
        XCTAssertEqual(groups[1].categories.map(\.name), ["Keyboard"])
        XCTAssertEqual(groups[2].categories.map(\.name), ["Probe"])
        XCTAssertEqual(groups[2].categories[0].icon, CategoryCatalog.fallbackIcon)
    }

    func testSelectionStorageKeyRoundTrips() {
        let selections: [SidebarSelection?] = [
            nil,
            .category("Dock"),
            .subcategory(category: "Dock", name: "Behaviour"),
        ]
        for selection in selections {
            XCTAssertEqual(SidebarModel.selection(forStorageKey: SidebarModel.storageKey(for: selection)), selection)
        }
        XCTAssertNil(SidebarModel.selection(forStorageKey: "bogus"))
    }

    func testOptionLabelsAreHumanized() throws {
        let registry = try Registry.load()
        let byId = Dictionary(uniqueKeysWithValues: registry.map { ($0.id, $0) })
        let minimize = try XCTUnwrap(byId["dock-minimize-effect"])
        XCTAssertEqual(SettingControl(setting: minimize).displayLabel(forCanonical: "genie"), "Genie")
        let viewStyle = try XCTUnwrap(byId["finder-default-view-style"])
        XCTAssertEqual(SettingControl(setting: viewStyle).displayLabel(forCanonical: "Nlsv"), "List")
        let format = try XCTUnwrap(byId["screenshot-format"])
        XCTAssertEqual(SettingControl(setting: format).displayLabel(forCanonical: "png"), "PNG")
        let scope = try XCTUnwrap(byId["finder-default-search-scope"])
        XCTAssertEqual(SettingControl(setting: scope).displayLabel(forCanonical: "SCev"), "This Mac")
        let newWindow = try XCTUnwrap(byId["finder-new-window-target"])
        XCTAssertEqual(SettingControl(setting: newWindow).displayLabel(forCanonical: "PfLo"), "Other")
        let filter = try XCTUnwrap(byId["activity-monitor-default-filter"])
        XCTAssertEqual(SettingControl(setting: filter).displayLabel(forCanonical: "100"), "All Processes")
        let accent = try XCTUnwrap(byId["appearance-accent-color"])
        XCTAssertEqual(SettingControl(setting: accent).displayLabel(forCanonical: "-2"), "Multicolor")
        let scrollBars = try XCTUnwrap(byId["appearance-scroll-bars"])
        XCTAssertEqual(SettingControl(setting: scrollBars).displayLabel(forCanonical: "WhenScrolling"), "When Scrolling")
        let pressure = try XCTUnwrap(byId["trackpad-force-click-pressure"])
        XCTAssertEqual(SettingControl(setting: pressure).displayLabel(forCanonical: "1"), "Medium")
    }
}
