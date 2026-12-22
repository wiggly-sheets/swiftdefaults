# Changelog

All notable changes to SwiftDefaults are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.3.0] - 2026-12-22

### Added

- Dim Hidden Apps: dims Dock icons for apps whose windows are hidden (`com.apple.dock` `showhidden`). No longer works on macOS 27; Apple removed it.
- Settings toggles to hide settings not supported on this Mac and to hide unverified settings.
- Disable App Icon Bouncing (`no-bouncing`), Group Windows by App in Mission Control (`expose-group-by-app`), Switch to Space with Open Windows (`workspaces-auto-swoosh`), Delay Dock Autohide in Fullscreen (`autohide-fullscreen-delayed`), and Mission Control Animation Duration (`expose-animation-duration`). (Rearrange Spaces Automatically already exists as `mission-control-mru-spaces`.)


## [1.2.0] - 2026-12-19

### Added

- Settings whose key accepts values outside the preset list (`allowsCustomValue` in the registry) show an editable field with a Presets menu. Hovering a row shows the equivalent `defaults write` command for its current value; click the row's copy icon or choose `Copy Terminal Command` from its context menu to copy it.
- Added hidden hardware accent colors from the Accents app: turn on `Hardware Accent Support` (`NSColorSimulateHardwareAccent`) and pick one of 15 `Hardware Accent Color` values (`NSColorSimulatedHardwareEnclosureNumber`) covering iMac 2021 (3-8), iMac 2024 (9-14) and MacBook Neo (15-17; macOS 26.3.1+). Both entries require a relaunch or logout.
- Registry entries carry optional `minMacOS` / `maxMacOS` bounds (`major` or `major.minor`), seeded for 115 of the 137 entries. Settings outside their supported range stay visible but disabled with a reason badge such as `Requires macOS 26+`; entries without a verified range stay usable with an `Unverified` badge and tooltip. Profile import skips unsupported entries on the receiving Mac and reports them under `Not imported (N)`.
- Added 36 tweaks to the registry: Dock launch, running-indicator and minimize controls; Finder new-window location and Trash warning; keyboard repeat rate/delay and smart text substitutions; menu bar 24-hour/analog clocks and icon spacing; trackpad Force Click and tracking speed; Stage Manager and tiling controls; appearance accent color, scroll bars and menu icons; mouse natural scrolling and scrollbar jump; network/USB `.DS_Store` suppression; and more.

### Changed

- Removed the vestigial `SwiftDefaults.xcodeproj`. Swift Package Manager and the Makefile are the only build path; open `Package.swift` in Xcode if needed.
- Removed the row status dot in favor of `Pending` and availability badges beside each setting's title.
- Dock autohide animation and delay entries are back to float seconds (the earlier millisecond rewrite was incorrect); both accept arbitrary values.

## [1.1.1] - 2026-11-23

### Added

- The release ships one disk image per architecture: `release/SwiftDefaults-<version>-arm64.dmg` for Apple silicon and `release/SwiftDefaults-<version>-x86_64.dmg` for Intel. `release/checksums.txt` holds one `shasum -a 256` line per disk image.

### Changed

- `make app` writes `SwiftDefaults-arm64.app` and `SwiftDefaults-x86_64.app` instead of a single `SwiftDefaults.app`, and `make dmg` builds both disk images. `make install` and `make run` copy the bundle that matches `uname -m`, and `make verify` checks every built bundle against the architecture in its name.
- The CI job builds both architectures and verifies both bundles. The release workflow publishes both disk images with `checksums.txt`, and the release notes carry its contents.

## [1.1.0] - 2026-11-23

### Added

- Liquid Glass now renders natively on macOS 26 and 27, built against the macOS 27.2 SDK. The toolbar keeps a plain Apply and Reset group and the row status dot is a tinted glass bead. macOS 15 and later still build and run the same binary with the plain controls.
- The settings window (Command-comma) exports the values this Mac has set, plus edits from the current session, to one versioned JSON profile, and imports a profile from another Mac. Import matches entries by domain and key, validates values against the registry, stages the usable ones for Apply, and reports entries that are unknown, invalid, duplicated or no longer the same type. A profile from another macOS major version imports with a warning; a profile from a newer app version is refused.
- After Apply, Reset or Revert writes a value whose entry names an app, a prompt offers Relaunch Now or Later, names the apps, and warns that open windows close and unsaved work can be lost. Entries that need a logout say so instead.
- The settings window has "Show setting descriptions" and "Ask before Reset" preferences.
- `make build`, `make test`, `make run`, `make app` and `make app-bundle-debug` restate the installed SDK version in `LC_BUILD_VERSION`. SwiftPM otherwise records the 15.0 deployment target there, which makes macOS treat the app as linked against an old SDK and skip the Liquid Glass design for the window chrome. `vtool -show-build` on a `make app` binary now reports `minos 15.0, sdk 27.2`.

### Changed

- The Makefile follows the shared build vocabulary: `make` prints the targets, and `make build`, `make test`, `make app`, `make dmg`, `make release-artifacts`, `make release VERSION=x.y.z` and `make clean` do the work. SwiftDefaults is Apple silicon only, so there is no per-architecture target.
- `make run` now installs the shipping bundle into `~/Applications` and launches it; `make verify` checks the registry, the icon, the architecture, the version and the signature; `make test` checks the changelog shape; and `make release` moves `[Unreleased]` to the released version, tests, builds, verifies, commits the bump and creates the tag.
- The Makefile owns the packaging now. `make app` assembles the bundle, stamps the version and signs it ad-hoc, `make dmg` builds `release/SwiftDefaults-<version>.dmg`, and `make release-artifacts` writes `release/SwiftDefaults-<version>.dmg.sha256` next to it. The release workflow calls those targets instead of running `hdiutil`, `shasum` and `PlistBuddy` itself.
- `make release VERSION=x.y.z` refuses a dirty working tree and a version whose tag already exists, builds the artifacts, creates the annotated tag `v<x.y.z>` locally and prints the command that pushes the commit and the tag. It never pushes by itself.
- Options whose labels are longer than 12 characters use a menu picker, so the Digital Clock Format values no longer overlap in a segmented control.
- The app reads the tweak registry from `Contents/Resources/SwiftDefaults_SwiftDefaults.bundle` and keeps `Bundle.module` only as a fallback, because `Bundle.module` fatalErrors when it finds no bundle. The bundle no longer holds the spare copy in the app root, because `codesign` seals only what lives in `Contents/`.

### Fixed

- Selecting a subcategory in the sidebar now filters to that subcategory instead of showing an empty list, and highlights only the selected row.

## [1.0.1] - 2026-10-19

### Changed

- The release asset is now versioned: `SwiftDefaults-<version>.dmg` replaces `SwiftDefaults.dmg`. Update any pinned download URL.

### Fixed

- Domain reads use `defaults export <domain> -` instead of `defaults read <domain>`, so domains containing `NSData` parse correctly. 13 of 24 domains previously failed to bulk-parse and fell back to per-key reads.
- Plist containers (dictionaries, arrays) render to openstep-shaped text, so dictionary and array values are no longer captured and rewritten flat.
- Booleans accept both `1`/`0` and `true`/`false`. Rows now report the correct state and can be reverted.
- First launch spawns far fewer `defaults` processes.

## [1.0.0] - 2026-10-17

### Added

- Initial release: 93 tweaks in 21 categories.
- Staged edits applied with one Apply button.
- Per-setting Revert, restoring the value captured when the app read your settings at launch.
- Restart guidance, naming the app to relaunch where needed.
- DMG build for macOS 15+.

[Unreleased]: https://github.com/wiggly-sheets/swiftdefaults/compare/v1.0.1...HEAD
[1.0.1]: https://github.com/wiggly-sheets/swiftdefaults/compare/v1.0.0...v1.0.1
[1.0.0]: https://github.com/wiggly-sheets/swiftdefaults/releases/tag/v1.0.0
