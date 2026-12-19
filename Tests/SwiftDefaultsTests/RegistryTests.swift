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

    /// Both Dock autohide durations are float seconds on every supported macOS.
    func testDockAutohideDurationsUseSeconds() throws {
        let byId = Dictionary(uniqueKeysWithValues: try Registry.load().map { ($0.id, $0) })
        let animation = try XCTUnwrap(byId["dock-autohide-animation"])
        XCTAssertEqual(animation.type, .float)
        XCTAssertEqual(animation.options, [.float(0.5), .float(2.0), .float(0.0)])
        XCTAssertEqual(animation.defaultValue, .float(0.5))
        let delay = try XCTUnwrap(byId["dock-autohide-delay"])
        XCTAssertEqual(delay.type, .float)
        XCTAssertEqual(delay.options, [.float(0.2), .float(0.0)])
        XCTAssertEqual(delay.defaultValue, .float(0.2))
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

    func testValidateRejectsMalformedMacOSBounds() throws {
        let cases: [(field: String, value: String)] = [
            ("minMacOS", "15.3.1"),
            ("minMacOS", "abc"),
            ("minMacOS", ""),
            ("maxMacOS", "26."),
            ("maxMacOS", "-1"),
            ("maxMacOS", "15.0.0"),
            ("maxMacOS", "15.x"),
        ]
        for (field, value) in cases {
            let entries = try makeSettings("[" + entryJSON(
                id: "a",
                category: "Dock",
                extra: ", \"\(field)\": \"\(value)\""
            ) + "]")
            XCTAssertThrowsError(try Registry.validate(entries), "\(field)=\(value)") { error in
                XCTAssertTrue("\(error)".contains(field), "\(error)")
                XCTAssertTrue("\(error)".contains("major.minor"), "\(error)")
            }
        }
    }

    func testValidateRejectsInvertedMacOSRange() throws {
        let entries = try makeSettings("[" + entryJSON(
            id: "a",
            category: "Dock",
            extra: ", \"minMacOS\": \"26\", \"maxMacOS\": \"15\""
        ) + "]")
        XCTAssertThrowsError(try Registry.validate(entries)) { error in
            XCTAssertTrue("\(error)".contains("minMacOS 26 is after maxMacOS 15"), "\(error)")
        }
        let narrow = try makeSettings("[" + entryJSON(
            id: "b",
            category: "Dock",
            extra: ", \"minMacOS\": \"15.4\", \"maxMacOS\": \"15.3\""
        ) + "]")
        XCTAssertThrowsError(try Registry.validate(narrow)) { error in
            XCTAssertTrue("\(error)".contains("minMacOS 15.4 is after maxMacOS 15.3"), "\(error)")
        }
    }

    func testValidateAcceptsOrderedMacOSRanges() throws {
        let extras = [
            ", \"minMacOS\": \"15\"",
            ", \"maxMacOS\": \"26\"",
            ", \"minMacOS\": \"15.3\", \"maxMacOS\": \"26\"",
            ", \"minMacOS\": \"15.3\", \"maxMacOS\": \"15.3\"",
            ", \"minMacOS\": \"15.3\", \"maxMacOS\": \"15\"",
        ]
        for extra in extras {
            let entries = try makeSettings("[" + entryJSON(id: "a", category: "Dock", extra: extra) + "]")
            XCTAssertNoThrow(try Registry.validate(entries), extra)
        }
    }

    // MARK: - macOS availability

    func testMacOSAvailabilityBoundaries() throws {
        let os152 = OperatingSystemVersion(majorVersion: 15, minorVersion: 2, patchVersion: 9)
        let os153 = OperatingSystemVersion(majorVersion: 15, minorVersion: 3, patchVersion: 0)
        let os157 = OperatingSystemVersion(majorVersion: 15, minorVersion: 7, patchVersion: 0)
        let os260 = OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)
        let os266 = OperatingSystemVersion(majorVersion: 26, minorVersion: 6, patchVersion: 0)
        let os270 = OperatingSystemVersion(majorVersion: 27, minorVersion: 0, patchVersion: 0)
        let os273 = OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0)

        let min153 = try makeSetting(entryJSON(
            id: "min153", category: "Dock",
            extra: ", \"minMacOS\": \"15.3\""
        ))
        XCTAssertEqual(min153.availability(on: os152), .unsupported)
        XCTAssertEqual(min153.availability(on: os153), .supported)
        XCTAssertEqual(min153.availability(on: os157), .supported)
        XCTAssertEqual(min153.availabilityBadge(on: os152), "Requires macOS 15.3+")

        let min26 = try makeSetting(entryJSON(
            id: "min26", category: "Dock",
            extra: ", \"minMacOS\": \"26\""
        ))
        XCTAssertEqual(min26.availability(on: os157), .unsupported)
        XCTAssertEqual(min26.availability(on: os260), .supported)
        XCTAssertEqual(min26.availability(on: os273), .supported)
        XCTAssertEqual(min26.availabilityBadge(on: os157), "Requires macOS 26+")
        XCTAssertTrue(min26.availabilityMessage(on: os157)?.contains("requires macOS 26 or later") == true)

        let max26 = try makeSetting(entryJSON(
            id: "max26", category: "Dock",
            extra: ", \"maxMacOS\": \"26\""
        ))
        XCTAssertEqual(max26.availability(on: os157), .supported)
        XCTAssertEqual(max26.availability(on: os266), .supported)
        XCTAssertEqual(max26.availability(on: os270), .unsupported)
        XCTAssertEqual(max26.availabilityBadge(on: os270), "Available up to macOS 26")

        let range = try makeSetting(entryJSON(
            id: "range", category: "Dock",
            extra: ", \"minMacOS\": \"15\", \"maxMacOS\": \"26\""
        ))
        XCTAssertEqual(range.availability(on: os157), .supported)
        XCTAssertEqual(range.availability(on: os266), .supported)
        XCTAssertEqual(range.availability(on: os273), .unsupported)
        XCTAssertEqual(range.availabilityBadge(on: os273), "Available on macOS 15–26")
        XCTAssertTrue(range.availabilityMessage(on: os273)?.contains("supported on macOS 15–26") == true)

        let exact = try makeSetting(entryJSON(
            id: "exact", category: "Dock",
            extra: ", \"minMacOS\": \"15.3\", \"maxMacOS\": \"15.3\""
        ))
        XCTAssertEqual(exact.availability(on: os152), .unsupported)
        XCTAssertEqual(exact.availability(on: os153), .supported)
        XCTAssertEqual(exact.availability(on: os157), .unsupported)

        let unverified = try makeSetting(entryJSON(id: "plain", category: "Dock"))
        XCTAssertEqual(unverified.availability(on: os152), .unverified)
        XCTAssertEqual(unverified.availability(on: os273), .unverified)
        XCTAssertEqual(unverified.availabilityBadge(on: os273), "Unverified")
        XCTAssertTrue(unverified.availabilityMessage(on: os273)?.contains("Not yet verified on macOS 27.3") == true)
    }

    /// Seeded from PowerChest `supportedOS` and the Tahoe-only appearance keys;
    /// entries without a matched source stay unverified rather than blocked.
    func testShippedRegistrySeedsVerifiedMacOSRanges() throws {
        let byId = Dictionary(uniqueKeysWithValues: try Registry.load().map { ($0.id, $0) })
        XCTAssertEqual(byId["wm-stage-manager"]?.minMacOS, "15")
        XCTAssertEqual(byId["appearance-glass-corner-radius"]?.minMacOS, "26")
        XCTAssertEqual(byId["finder-column-autosize"]?.minMacOS, "26")
        XCTAssertEqual(byId["misc-apple-intelligence"]?.minMacOS, "15.3")
        XCTAssertNil(byId["dock-autohide"]?.minMacOS)
        XCTAssertEqual(byId["dock-dim-hidden"]?.maxMacOS, "26")
        XCTAssertEqual(byId.values.filter { $0.maxMacOS != nil }.count, 1)
    }

    /// The hidden hardware accent pair from Accents writes both NSGlobalDomain keys:
    /// one enables simulation, the other picks the enclosure color and names it.
    func testHiddenHardwareAccentEntries() throws {
        let byId = Dictionary(uniqueKeysWithValues: try Registry.load().map { ($0.id, $0) })
        let support = try XCTUnwrap(byId["appearance-hardware-accent"])
        XCTAssertEqual(support.category, "Appearance")
        XCTAssertEqual(support.domain, "NSGlobalDomain")
        XCTAssertEqual(support.key, "NSColorSimulateHardwareAccent")
        XCTAssertEqual(support.type, .boolean)
        XCTAssertEqual(support.onValue, .boolean(true))
        XCTAssertEqual(support.offValue, .boolean(false))
        XCTAssertEqual(support.minMacOS, "15")
        XCTAssertEqual(support.requiresRelaunch, true)

        let color = try XCTUnwrap(byId["appearance-hardware-accent-color"])
        XCTAssertEqual(color.category, "Appearance")
        XCTAssertEqual(color.domain, "NSGlobalDomain")
        XCTAssertEqual(color.key, "NSColorSimulatedHardwareEnclosureNumber")
        XCTAssertEqual(color.type, .integer)
        XCTAssertEqual(color.options, (3...17).map { SettingValue.integer($0) })
        // 0 is a not-set sentinel outside the valid options, so an absent key shows
        // "Not set" and picking Yellow (3) still stages a real change.
        XCTAssertEqual(color.defaultValue, .integer(0))
        XCTAssertEqual(color.minMacOS, "15")
        XCTAssertEqual(color.requiresRelaunch, true)

        let control = SettingControl(setting: color)
        XCTAssertEqual(control.displayLabel(forCanonical: "0"), "Not set")
        let labels = [
            "3": "Yellow — iMac 2021", "4": "Green — iMac 2021",
            "5": "Blue — iMac 2021", "6": "Pink — iMac 2021",
            "7": "Purple — iMac 2021", "8": "Orange — iMac 2021",
            "9": "Yellow — iMac 2024", "10": "Green — iMac 2024",
            "11": "Blue — iMac 2024", "12": "Pink — iMac 2024",
            "13": "Purple — iMac 2024", "14": "Orange — iMac 2024",
            "15": "Indigo — MacBook Neo", "16": "Citrus — MacBook Neo",
            "17": "Blush — MacBook Neo",
        ]
        for (code, label) in labels {
            XCTAssertEqual(control.displayLabel(forCanonical: code), label, code)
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
