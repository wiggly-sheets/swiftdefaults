# AGENTS.md — SwiftDefaults

## Project map

- `SwiftDefaults/SwiftDefaultsApp.swift` — app entry, owns `SettingsViewModel`
- `SwiftDefaults/Models/DefaultSetting.swift` — `DefaultSetting`, `SettingType`, `SettingValue`
- `SwiftDefaults/Models/LiveSetting.swift` — one setting's disk/staged/original state
- `SwiftDefaults/Models/Registry.swift` — bundle lookup, decode and `validate()`
- `SwiftDefaults/Models/CategoryCatalog.swift` — category → group/icon table and sidebar grouping
- `SwiftDefaults/Models/SettingsProfile.swift` — profile file and typed `plan()`
- `SwiftDefaults/Models/ProfileTransfer.swift` — profile export selection/encoding and import staging/counting over live states
- `SwiftDefaults/Models/SettingControls.swift` — folder-option, option-label and numeric-step helpers (Foundation-only)
- `SwiftDefaults/Services/DefaultsEngine.swift` — thin async wrapper over `/usr/bin/defaults`
- `SwiftDefaults/Services/ProcessRunner.swift` — the one detached `Process` runner
- `SwiftDefaults/Services/BatchExecutor.swift` — parallel batches, results in input order
- `SwiftDefaults/Services/SettingsDisk.swift` — disk seam protocol; `LiveSettingsDisk` wraps `DefaultsEngine` (tests inject a fake)
- `SwiftDefaults/Services/SettingsReader.swift` — domain read units, per-key fallback, container guard, original capture
- `SwiftDefaults/Services/AppRelaunch.swift` — `killall` wrapper behind the relaunch prompt
- `SwiftDefaults/ViewModels/SettingsViewModel.swift` — orchestration and `@Published` UI state
- `SwiftDefaults/Views/` — `ContentView` (split view), `SidebarView`, `SettingRowView`
- `SwiftDefaults/Resources/tweaks.json` — the tweak registry (131 entries, 21 categories, 16 subcategories across 7 fully split categories)
- `SwiftDefaults/Info.plist` — bundle metadata (`LSMinimumSystemVersion` 15.0)
- `Package.swift` — SPM executable target `SwiftDefaults` plus test target `SwiftDefaultsTests`, macOS 15, resources via `.process("Resources")`
- `Makefile` — `help build test verify run install app app-arm app-intel app-bundle-debug run-bundle-debug dmg dmg-arm dmg-intel release-artifacts release-notes release clean`; assembles the per-architecture `.app` bundles and the `SwiftDefaults_SwiftDefaults.bundle` resource bundle by hand, signs each bundle ad-hoc, installs the bundle for this Mac to `/Applications`, builds and verifies both disk images and `release/checksums.txt`
- `scripts/changelog.sh` — the shared changelog shape: `check`, `bump X.Y.Z`, `notes X.Y.Z`
- `scripts/release.sh` — the release driver: bump the changelog, test, build, verify, commit the bump, tag
- `Tests/SwiftDefaultsTests/` — `ParsingTests`, `RegistryTests`, `ProfileTests`, `BatchExecutorTests`, `SettingsViewModelTests`, `TestSupport` (75 tests)
- `.github/workflows/ci.yml` — `make build`, `make test`, `make app-arm`, `make app-intel`, `make verify` on push to main and on pull requests
- `.github/workflows/swiftdefaults-release.yml` — tag `v*` only: tests, `make release-artifacts`, `make verify`, `scripts/changelog.sh notes`, publish
- `docs/ARCHITECTURE.md` — MVVM flow and restart handling
- `CHANGELOG.md` — release notes, checked by `make test`
- `Assets/app-icon.png` — README hero image, rendered from `SwiftDefaults/Resources/AppIcon.icns`

## SPM layout

- Swift Package Manager is canonical. No Xcode project exists; open `Package.swift` in Xcode if needed.
- Two targets: executable `SwiftDefaults` (path `SwiftDefaults/`) and test target `SwiftDefaultsTests` (path `Tests/SwiftDefaultsTests/`).
- Resources: `tweaks.json` is processed via `.process("Resources")`. The `.app` does not ship SwiftPM's generated bundle: the `Makefile` builds `SwiftDefaults_SwiftDefaults.bundle` by hand in the classic macOS layout (`Contents/Info.plist`, `Contents/Resources/tweaks.json`, `Contents/Resources/AppIcon.icns`) and places it in `Contents/Resources`. The app reads that copy and keeps `Bundle.module` only as a fallback, because `Bundle.module` fatalErrors when it finds neither. The bundle holds nothing in the app root: `codesign` seals only what lives in `Contents/`, so a file in the app root makes the signing fail with "unsealed contents present in the bundle root". `make app` assembles `SwiftDefaults-arm64.app` and `SwiftDefaults-x86_64.app` and signs each bundle ad-hoc (`codesign --force --sign - --options runtime`).
- Platforms: macOS 15+, Swift tools 6.0.

## Registry schema (`tweaks.json`)

Each entry is a `DefaultSetting`:

| Field | Required | Meaning |
|-------|----------|---------|
| `id` | yes | Stable kebab-case identifier |
| `category` | yes | Sidebar group (e.g. `Dock`, `Finder`) |
| `subcategory` | no | Second sidebar level inside `category`; all or nothing per category |
| `title` | yes | Human-readable name |
| `description` | yes | Plain-English explanation; prefix with `CAUTION:` for risky tweaks |
| `domain` | yes | Defaults domain (e.g. `com.apple.dock`, `NSGlobalDomain`) |
| `key` | yes | Key within the domain |
| `type` | yes | `boolean` \| `integer` \| `string` \| `float` |
| `onValue` / `offValue` | yes | Values written on toggle on/off (JSON bool, number, or string) |
| `defaultValue` | no | Shown for a key with nothing on disk; falls back to `offValue` |
| `options` | no | Documents valid values for multi-choice settings |
| `allowsCustomValue` | no | `true` renders an editable field plus a Presets menu for entries whose key accepts arbitrary values |
| `minMacOS` / `maxMacOS` | no | Inclusive supported OS range as `"major"` or `"major.minor"` (e.g. `"15.3"`, `"26"`). Omit when unverified; entries stay available and show an Unverified badge |
| `appToRestart` | no | App name shown as "Takes effect after X relaunches" |
| `requiresRelaunch` | no | True when a relaunch/logout is needed beyond one app |

### Adding a tweak

1. Append one JSON object to `SwiftDefaults/Resources/tweaks.json`. A new category also needs a `CategoryCatalog` entry (name, group, icon) in the same change — `validate()` rejects any category absent from the catalog.
2. Verify types match: `type: boolean` needs JSON bools in `onValue`/`offValue`; `integer` needs ints; `float` needs decimals; `string` needs strings.
3. Verify parse + count:
   `jq length SwiftDefaults/Resources/tweaks.json`
   `jq '[.[].category] | unique' SwiftDefaults/Resources/tweaks.json`
4. Verify `swift build` and `swift test` still pass (registry loads at runtime via `Bundle.module`).
5. Splitting a category into subcategories is all or nothing: either every entry in a category sets `subcategory` or none does. `validate()` rejects a half-split registry at load, naming the entry that is missing one.
6. Prefer `appToRestart` over `requiresRelaunch` when a single app relaunch suffices; use `CAUTION:` in the description for destructive or security-adjacent entries.
7. Set `minMacOS`/`maxMacOS` only for a verified range; `validate()` rejects malformed bounds (anything but `major` or `major.minor`) and `minMacOS` after `maxMacOS`. An omitted minor in `maxMacOS` covers the whole major (e.g. `"26"` includes 26.6). Leave unverified entries without a range: they stay available with an Unverified badge, and unsupported rows stay visible but disabled. Profile import skips unsupported entries and reports them in the skipped count.
8. Value semantics that genuinely differ by macOS version get per-version presets for that entry only; do not add a generic variant engine.

## Engine rules

- `/usr/bin/defaults` via `Process` only. Never `sh -c`, never interpolated shell strings.
- `DefaultsEngine` is a stateless `enum` with `async throws` functions: `read`, `readDomain`, `write`, `delete`, plus the helpers `rendered(_:)` and `indicatesAbsent(_:)`.
- `read` returns `nil` when the key or the domain is absent, matching `defaults` not-found output; any other nonzero exit throws `DefaultsError` with exit status and output. `delete` treats an already-absent key as success, because revert needs it.
- Type mapping is strict: `boolean → -bool`, `integer → -int`, `string → -string`, `float → -float`. Mismatches throw `typeMismatch(id:)`.
- Booleans do not have one textual form. `defaults read` prints `1`/`0` in most domains but `true`/`false` in others — `com.apple.dock autohide` returns `1`, `com.apple.finder CreateDesktop` returns `true`. Every place that parses a boolean accepts both spellings (`SettingValue.boolean(_:)`). The app's own canonical form, `SettingValue.canonicalText`, used for display and staged edits, stays `1`/`0`. Staged state is typed (`LiveSetting.staged: SettingValue?`), never canonical text, so nothing re-parses on apply.
- `readDomain` uses `defaults export <domain> -`, not `defaults read <domain>`. `read` prints old-style plist, in which an `NSData` value prints as `{length = 684, bytes = 0x...}` and the whole output fails to parse; `export` emits XML plist for the same data and parses cleanly, `NSData` included. `readDomain` therefore returns booleans as `1`/`0` even in domains where the per-key `read` prints `true`/`false`; both paths parse to the same boolean. Containers are rendered to openstep-shaped text by hand (`{k = v;}`, `(a, b)`) because Foundation cannot write openstep, and always start with `{` or `(` so `isPlistContainer` refuses to capture one as a `String`.
- `kCFPreferencesAnyApplication` has no domain of its own to export, so `SettingsReader` keeps its entry on the per-key path.
- String values keep edge spaces verbatim, and are written in the form macOS stores: a leading `~/` stays literal on disk and is expanded by the reading app, so nothing expands it here.
- Edits are staged in memory: `stage`/`stageOption` store a typed `SettingValue` on `LiveSetting.staged`; nothing reaches disk until `applyPending` writes them all. Failures stay staged, and so do ids with no captured original — those are never written either and set an error message. An edit staged while an apply runs is kept, and a written edit clears only if it was not re-staged meanwhile. `discardPending` drops staged edits.
- Revert semantics live in `LiveSetting`: the original is captured once (`original: LiveSetting.Original?`) as a typed `SettingValue` — or `.absent` when the key was not on disk — during the first read in `SettingsReader.refresh()`; a value that does not match its declared type is not captured, and neither is one that reads back as a plist container (text starting with `{` or `(`). `markReverted()` keeps that capture, because disk now holds it again, so the same tweak can be applied and reverted again without a re-read. Revert rewrites the captured value, or `delete`s the key when it was absent.
- `resetAll` discards edits staged when it started and reverts every id this session applied (`LiveSetting.applied`); a failed restore leaves that id's staged edits untouched, and an edit staged during a successful restore clears only if not re-staged meanwhile.
- macOS gating is pure on `DefaultSetting.availability(on:)` over an injected `OperatingSystemVersion` (production: `ProcessInfo.processInfo.operatingSystemVersion`). `SettingsViewModel` refuses stage/stageOption and applyPending for an unsupported entry; profile import resolves against the receiving Mac's OS and reports skipped entries. `unverified` (no metadata) remains available and stageable with an Unverified badge/tooltip.
- No force-unwrap, no background daemons, no bulk apply. One toggle stages one key; only `applyPending`, `resetAll` and `revert` write to disk.

## Build / verify

```bash
make build
make test
make app
jq length SwiftDefaults/Resources/tweaks.json
```

`make app` builds the release binary for arm64 and for x86_64 with `swift build -c release --arch <arch> --scratch-path .build/<arch>`, assembles `SwiftDefaults-arm64.app` and `SwiftDefaults-x86_64.app`, stamps the version when `VERSION=` is given, signs each bundle ad-hoc and verifies the signature. The per-architecture scratch directories exist because SwiftPM otherwise writes every architecture to the same output path. `make verify` checks every bundle named in `BUNDLES=` (both by default), fails when one of them is missing, and holds each bundle to the architecture in its name; after a single-architecture build name the bundle that exists, as in `make verify BUNDLES=SwiftDefaults-arm64.app`. `make dmg` and `make release-artifacts` need a version: `make release-artifacts VERSION=1.2.3` writes `release/SwiftDefaults-<version>-arm64.dmg`, `release/SwiftDefaults-<version>-x86_64.dmg` and `release/checksums.txt`.

Build through `make`, not a bare `swift build`. SwiftPM records the deployment target in the Mach-O's `LC_BUILD_VERSION` SDK field, and macOS uses that field to decide whether an app gets the Liquid Glass design. The Makefile restates the installed SDK version at link time; `vtool -show-build SwiftDefaults-arm64.app/Contents/MacOS/SwiftDefaults` must report `minos 15.0` and the current SDK (27.2 here).

Tests live in `Tests/SwiftDefaultsTests/` (75 tests): `ParsingTests` covers boolean and numeric parsing, absence detection, staging, revert bookkeeping and container rendering; `RegistryTests` covers the shipped registry, `validate()`, macOS range gating, the hidden hardware accent entries and labels, the category catalog and sidebar grouping; `ProfileTests` covers import planning, unsupported-entry skipping and import counting; `BatchExecutorTests` covers batch ordering and chunk boundaries; `SettingsViewModelTests` covers VM apply/revert/reset lifecycles, version-gated staging and failed-restore staging preservation against an in-memory fake `SettingsDisk`. Run them with `make test`.

## Git conventions

- Conventional commits: `feat:`, `fix:`, `chore:`, `docs:`.
- Docs-only changes use `docs:` and must not touch `SwiftDefaults/` sources, `Package.swift`, or `Makefile`.
- Keep diffs surgical; do not reformat adjacent code.

## Do not do

- Do not re-add an Xcode project; SPM + Makefile are the only build path.
- Do not add dependencies (no new packages, pods, or npm tooling).
- Do not add shell-outs beyond `/usr/bin/defaults` (and `killall`-style restarts only if explicitly requested).
- Do not force-restart apps or add auto-apply on launch.
- Do not persist staged edits or captured originals to disk without an explicit task (currently in-memory by design).
- Do not commit build artifacts (`.build/`, `SwiftDefaults-arm64.app`, `SwiftDefaults-x86_64.app`).
