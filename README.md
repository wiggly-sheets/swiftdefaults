<div align="center">

  <h1>SwiftDefaults</h1>

  <img src="Assets/app-icon.png" alt="SwiftDefaults app icon" width="220">

  <p><b>Tweak macOS without touching Terminal.</b></p>

  <p>
    A native Mac utility for browsing and toggling system defaults.<br/>
    Open source, revert-safe.
  </p>

<p>
  <a href="https://github.com/wiggly-sheets/swiftdefaults/actions/workflows/ci.yml"><img src="https://github.com/wiggly-sheets/swiftdefaults/actions/workflows/ci.yml/badge.svg" alt="Build status" /></a>
  <a href="#license"><img src="https://img.shields.io/badge/license-MIT-blue" alt="License: MIT" /></a>
  <a href="https://github.com/wiggly-sheets/swiftdefaults/releases/latest"><img src="https://img.shields.io/github/v/release/wiggly-sheets/swiftdefaults" alt="Release" /></a>
</p>

  <p>
    <a href="#download"><b>Download</b></a>
    &nbsp;·&nbsp;
    <a href="#installation">Install guide</a>
    &nbsp;·&nbsp;
    <a href="#build-from-source">Build from source</a>
    &nbsp;·&nbsp;
    <a href="#security">Security</a>
  </p>

</div>

---

Your Mac hides dozens of useful settings behind `defaults write` commands. SwiftDefaults catalogs them, explains each in plain English, and applies them with one Apply.

> [!NOTE]
> Every change is revertible. SwiftDefaults captures the value present when it reads your settings at launch, and restores it on Revert — deleting the key when it did not exist, so the system default returns.

You do not need to know what a domain or plist key is. But if you want to check, the `id`, `domain` and `key` of every tweak live in [`SwiftDefaults/Resources/tweaks.json`](SwiftDefaults/Resources/tweaks.json), so any value can be verified with `defaults read <domain> <key>` first.

> [!NOTE]
> The latest release is 1.1.1. Download the DMG below, or install via Homebrew.

---

## Features

### Categorized tweaks

137 tweaks across 21 categories (Dock, Finder, Screenshots, Window Manager, Keyboard, and more):

- Human-readable title plus plain-English description per tweak
- Sidebar groups tweaks into System, Input and Apps, and shows a count on subcategory rows only
- Search across title, description, key, category, domain and id
- Hidden hardware accent colors from the [Accents](https://mahdi.jp/apps/accents) app: enable `Hardware Accent Support`, then pick an iMac 2021, iMac 2024 or MacBook Neo color in `Hardware Accent Color`

### Staged edits, one Apply

- Flip a switch to stage the new value; nothing writes until Apply
- Apply writes all pending edits via `/usr/bin/defaults`, keeping failures staged
- Reset discards pending edits and reverts every setting this session applied
- Live state: each launch reads current values with one `defaults export <domain> -` per domain, falling back to `defaults read` per key when a domain will not parse
- Pending edits show a Pending badge on the row until applied or discarded

### Revert safety

- The original value is captured on first read at launch
- **Revert** button restores the captured value, or deletes the key when it did not exist
- Revert appears on a row only after Apply has written that key in the current session

### Restart guidance

- Rows declaring `appToRestart` show "Takes effect after X relaunches"
- Rows needing a wider relaunch flag `requiresRelaunch`
- The app never force-restarts anything on its own; only an explicit Relaunch Now click sends `killall`

### macOS version awareness

- Registry entries carry optional `minMacOS` / `maxMacOS` bounds in `major` or `major.minor` form
- Unsupported settings stay visible with their reason badge (e.g. `Requires macOS 26+`), and their controls are disabled
- Unverified settings (no declared range) stay available with an `Unverified` badge and tooltip
- Profile imports skip unsupported entries on the receiving Mac and report them under `Not imported (N)`

### Registry-driven

- All tweaks live in one JSON file: `SwiftDefaults/Resources/tweaks.json`
- Adding a tweak to an existing category is a JSON edit, no Swift changes needed; a new category also needs a `CategoryCatalog` entry
- Option lists (`options`) document valid values for multi-choice settings; `allowsCustomValue` turns an entry into an editable field with a Presets menu when the key accepts arbitrary values
- Hovering a row shows the equivalent `defaults write` command for the current value; click the copy icon on the row (or right-click → Copy Terminal Command) to copy it to the clipboard

---

## Download

Download the disk image for your Mac from the [Releases page](https://github.com/wiggly-sheets/swiftdefaults/releases): `SwiftDefaults-<version>-arm64.dmg` for Apple silicon, `SwiftDefaults-<version>-x86_64.dmg` for Intel, both macOS 15+.

It is **ad-hoc signed and not notarized**: the Makefile signs the bundle ad-hoc when it builds it, so no developer identity is attached to it. macOS may still block the first open, because the app is not notarized. Control-click the app in Finder and choose Open, or remove the quarantine attribute:

```bash
xattr -dr com.apple.quarantine /Applications/SwiftDefaults.app
```

Only run the quarantine command for apps you downloaded from a source you trust. Developer ID signing and notarization are on the [Roadmap](#roadmap).

The release page also carries a checksum file, `checksums.txt`, with one line per disk image. Download it next to the disk image and verify the download against it:

```bash
shasum -a 256 -c checksums.txt
```

Or install via Homebrew:

```bash
brew install --cask wiggly-sheets/homebrew-tap/swiftdefaults
```

Homebrew carries the updates. To move to a newer release:

```bash
brew update && brew upgrade --cask swiftdefaults
```

---

## Installation

Two ways to run SwiftDefaults: a double-clickable `.app` bundle, or straight from the terminal.

### Run from terminal (fastest)

```bash
git clone https://github.com/wiggly-sheets/swiftdefaults.git
cd swiftdefaults
make run
```

`make run` builds the shipping bundle, installs it into `/Applications` and
launches it, so the app you run is the app you ship. `make run-bundle-debug`
builds the debug bundle and opens it for a faster inner loop.

### Install manually

Build the app bundle, then copy it to your Applications folder:

```bash
make app
make install        # /Applications/SwiftDefaults.app
```

Then double-click **SwiftDefaults** in Applications. No Xcode required — only the Swift toolchain.

The bundle you build is signed ad-hoc, so macOS may still block the first open, because the app is not notarized. Right-click **SwiftDefaults** in Applications, choose **Open**, then confirm.

---

## Updating

No updater yet. To update a source install:

```bash
cd swiftdefaults
git pull
make run
```

If you installed with `make install`, rebuild and replace it:

```bash
git pull
make install
```

Your revert history is per-launch (in memory), so updating resets it. Applied system settings are untouched by updates.

---

## Build from source

### Prerequisites

- macOS 15 or later on Apple silicon or Intel (see [Requirements](#requirements))
- Swift 6 toolchain (`swift --version` should print 6.x; ships with Xcode 16+ or swift.org)
- No Xcode project step needed — Swift Package Manager is canonical

### Step 1: Clone the repo

```bash
git clone https://github.com/wiggly-sheets/swiftdefaults.git
cd swiftdefaults
```

### Step 2: Build and run

```bash
make run
```

Or step by step:

```bash
swift build
swift run
```

### Make targets

`make` prints this list. Every target is phony.

| Target | Command | Output |
|--------|---------|--------|
| `build` | `swift build` | Debug binary in `.build/debug/` |
| `test` | changelog check + `swift test` | Runs the test suite |
| `verify` | checks each built bundle | Per-bundle architecture, registry, version and signature |
| `run` | `make install` then `open` | Installs and launches the app |
| `install` | `make app` then copies | `/Applications/SwiftDefaults.app` |
| `app` | builds + assembles + signs both `.app` bundles | `SwiftDefaults-arm64.app` and `SwiftDefaults-x86_64.app` in repo root |
| `app-arm` | builds + assembles + signs the arm64 `.app` | `SwiftDefaults-arm64.app` in repo root |
| `app-intel` | builds + assembles + signs the x86_64 `.app` | `SwiftDefaults-x86_64.app` in repo root |
| `app-bundle-debug` | builds + assembles `.app` | `SwiftDefaults-Debug.app` in repo root |
| `run-bundle-debug` | builds + assembles `.app`, then opens it | Runs `SwiftDefaults-Debug.app` |
| `dmg` | `make app` + `hdiutil` | `release/SwiftDefaults-<version>-arm64.dmg` and `release/SwiftDefaults-<version>-x86_64.dmg` |
| `dmg-arm` | `make app-arm` + `hdiutil` | `release/SwiftDefaults-<version>-arm64.dmg` |
| `dmg-intel` | `make app-intel` + `hdiutil` | `release/SwiftDefaults-<version>-x86_64.dmg` |
| `release-artifacts` | `make dmg` + `shasum` + `shasum -c` | Both disk images and their verified `release/checksums.txt` |
| `release-notes VERSION=x.y.z` | prints the changelog section | Release body |
| `release VERSION=x.y.z` | bump, test, build, verify, commit, tag | Tag `v<x.y.z>`, prints the push commands |
| `clean` | removes the build output | Clears `.build/`, the bundles and `release/` |

`make app` wraps the release binary with `Info.plist`, `AppIcon.icns` and a resource bundle that carries `tweaks.json` into launchable `SwiftDefaults-arm64.app` and `SwiftDefaults-x86_64.app` bundles. `make install` and `make run` copy the bundle that matches `uname -m` into `/Applications`. The resource bundle ships in `Contents/Resources`, where the app reads it. The bundle holds nothing in the app root, because `codesign` seals only what lives in `Contents/`.

`make dmg` and `make release-artifacts` need a version, for example `make release-artifacts VERSION=1.2.3`. `make release VERSION=1.2.3` moves `[Unreleased]` to that version, runs the tests, builds and verifies the artifacts, commits the changelog bump and creates the tag `v1.2.3`. It prints the push commands and never pushes by itself.

### Running the tests

The suite lives in `Tests/SwiftDefaultsTests/` (`ParsingTests`, `RegistryTests`, `ProfileTests`, `BatchExecutorTests`, `SettingsViewModelTests`) and covers the parsing, profile, registry, version-gating, batching and view-model lifecycle contracts — 75 tests. Run it with:

```bash
make test
```

### Sanity-checking the registry

```bash
jq length SwiftDefaults/Resources/tweaks.json
jq '[.[].category] | unique' SwiftDefaults/Resources/tweaks.json
```

---

## Requirements

- macOS 15.0 or later
- Apple silicon (arm64) or Intel (x86_64) — the release ships one disk image per architecture, and `make install` copies the bundle that matches the Mac it runs on
- Write access to user defaults (no Full Disk Access, no sandbox entitlements beyond default)

---

## Privacy

SwiftDefaults runs entirely on your Mac. The registry, live reads, and revert history stay in memory or the local bundle. Nothing is uploaded. Plain `defaults` writes never read file contents; only a file you explicitly choose in the profile import/export picker is read or written.

---

## Security

SwiftDefaults writes system settings, so caution applies:

- **Revert by default**: the value present at launch is captured; Revert restores it or deletes a key the app created.
- **Explicit engine only**: writes go through `/usr/bin/defaults` with typed flags (`-bool`, `-int`, `-string`, `-float`). No shell strings, no `sh -c`.
- **You choose what goes**: the app shows what each toggle does; nothing applies at launch or in bulk.
- **Open source**: the full write path (`DefaultsEngine`) and registry are in this repo to read or build yourself.
- **Notarization: not yet** — releases are ad-hoc signed but not notarized until the [Roadmap](#roadmap) items land. Building from source is the verifiable path today.

> [!CAUTION]
> Some entries carry their own `CAUTION` in the description (e.g. quarantine warnings, auto-empty Bin, experimental appearance keys). Read the row before toggling. A few tweaks need their target app relaunched, or a logout, to take effect.

Found a wrong default value or a risky entry? See [Support](#support).

---

## Roadmap

- [ ] Signed + notarized DMG on GitHub Releases
- [x] Homebrew cask
- [x] Test suite (`swift test`)
- [ ] Dry-run preview (show command before executing)
- [x] Import/export profiles

---

## License

This project is licensed under [MIT](LICENSE).

---

## Support

Report bugs, wrong default values and risky entries in the [issue tracker](https://github.com/wiggly-sheets/swiftdefaults/issues).

Include the tweak `id`, your macOS version and the `defaults read <domain> <key>` output, so the entry can be reproduced.

---

## Documentation

- [Architecture](docs/ARCHITECTURE.md) — MVVM flow, reading live values, staging and revert model
- [Changelog](CHANGELOG.md) — what changed in each release
