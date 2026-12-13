# SwiftDefaults — build interface.
#
# `make` prints the list of targets. Every target is phony.

SHELL := /bin/bash

APP_NAME := SwiftDefaults
SRC_DIR  := $(APP_NAME)
# The release ships one bundle per architecture. Each build keeps a scratch
# directory of its own, because SwiftPM writes every architecture to one output
# path otherwise, and the last build would win.
SPM_DIR := .build
# One entry per architecture: <target suffix>:<SwiftPM arch>:<display name>.
# A hyphen in the display name prints as a space. Everything that names an
# architecture derives from this list: the app-* and dmg-* rules, the bundle and
# disk image names, install, verify and help.
ARCHES := arm:arm64:Apple-silicon intel:x86_64:Intel
ARCH_SUFFIXES := $(foreach p,$(ARCHES),$(word 1,$(subst :, ,$(p))))
ARCH_VALUES := $(foreach p,$(ARCHES),$(word 2,$(subst :, ,$(p))))
APP_BUNDLES := $(addprefix $(APP_NAME)-,$(addsuffix .app,$(ARCH_VALUES)))
APP_BUNDLE_DEBUG := $(APP_NAME)-Debug.app

# $(1) the target suffix (arm) gives the SwiftPM architecture (arm64).
arch_of = $(word 2,$(subst :, ,$(filter $1:%,$(ARCHES))))
INSTALL_DIR ?= $(HOME)/Applications
INSTALL_APP := $(INSTALL_DIR)/$(APP_NAME).app
ICON := $(SRC_DIR)/Resources/AppIcon.icns
ENTITLEMENTS := $(SRC_DIR)/$(APP_NAME).entitlements
# SwiftPM generates this; Bundle.module fatalErrors without it, so the .app must ship it.
RESOURCE_BUNDLE := $(APP_NAME)_$(SRC_DIR).bundle
# The release artifacts land here: the disk images and the checksum file next to them.
RELEASE_DIR := release
CHECKSUMS := $(RELEASE_DIR)/checksums.txt

# The version comes from the command line: `make release VERSION=1.2.3`.
# It never comes from a file in the repository.
VERSION ?=

# The disk image names carry the architecture. The tap matches each asset by name,
# so they never change.
DMGS := $(addprefix $(APP_NAME)-$(VERSION)-,$(addsuffix .dmg,$(ARCH_VALUES)))

# The bundles `make verify` checks: both by default. A missing one is an error,
# so a build that produced nothing cannot pass. After a single-architecture build
# name the bundle that exists: make verify BUNDLES=SwiftDefaults-arm64.app
BUNDLES ?= $(APP_BUNDLES)

# SwiftPM's build engine records the deployment target in LC_BUILD_VERSION's sdk
# field. macOS reads that field to decide whether an app gets the Liquid Glass
# design, so a plain `swift build` looks like a macOS 15 binary to AppKit even
# when the newest SDK is installed. Restate the real SDK version at link time.
# Keep the deployment target in sync with `platforms` in Package.swift and
# LSMinimumSystemVersion in Info.plist.
MACOS_DEPLOYMENT_TARGET := 15.0
MACOS_SDK_VERSION := $(shell xcrun --sdk macosx --show-sdk-version)
LINK_SDK_FLAGS := -Xlinker -platform_version -Xlinker macos \
	-Xlinker $(MACOS_DEPLOYMENT_TARGET) -Xlinker $(MACOS_SDK_VERSION)

# The build number is the version without its dots and letters: 1.2.3 gives 123.
BUILD_NUMBER := $(shell printf '%s' '$(VERSION)' | tr -cd '0-9')

.PHONY: help build test verify run install app app-bundle-debug run-bundle-debug \
	dmg release-artifacts release-notes release clean _require_version \
	$(addprefix app-,$(ARCH_SUFFIXES)) $(addprefix dmg-,$(ARCH_SUFFIXES))

.DEFAULT_GOAL := help

# $(1) the target prefix, $(2) what the target builds. One help line per
# architecture in ARCHES, so a new architecture needs no change here.
arch_help = $(foreach p,$(ARCHES),printf '  %-21s%s\n' '$(1)-$(word 1,$(subst :, ,$(p)))' 'Build the $(subst -, ,$(word 3,$(subst :, ,$(p)))) $(2).';)

## help — list every target

help:
	@printf '%s\n\n' 'SwiftDefaults — build targets.'
	@awk '/^## / { line = substr($$0, 4); sep = index(line, " — "); \
		if (sep) printf "  %-21s%s\n", substr(line, 1, sep - 1), substr(line, sep + 5); \
		else printf "  %s\n", line }' $(MAKEFILE_LIST)
	@$(call arch_help,app,bundle)
	@$(call arch_help,dmg,disk image)
	@printf '%s\n' \
		'' \
		'Notes' \
		'  The app bundle is assembled by hand from the SwiftPM build. `swift build` alone' \
		'  gives a bare executable without the resources the app needs.'
	@names=""; for p in $(ARCHES); do arch="$${p#*:}"; arch="$${arch%%:*}"; disp="$${p##*:}"; disp="$${disp//-/ }"; [ -n "$$names" ] && names="$$names and"; names="$$names $(APP_NAME)-<version>-$$arch.dmg for $$disp"; done; names="$${names# }"; printf '  The release ships one disk image per architecture, %s. The tap matches\n  each asset by name, so the names never change.\n' "$$names"
	@printf '%s\n' \
		'  The tweak registry ships in Contents/Resources, where the app reads it. The bundle' \
		'  holds nothing in the app root, because codesign seals only what lives in Contents/.' \
		'  CHANGELOG.md follows the shared shape and `make test` checks it.' \
		'  Signing stays ad-hoc: codesign --force --sign - --options runtime. There is no' \
		'  Developer ID identity and no notarization.' \
		'  `make release VERSION=1.2.3` moves [Unreleased] to the version, runs the tests,' \
		'  builds and verifies the artifacts, commits the bump and creates the tag v1.2.3.' \
		'  It prints the push commands and never pushes by itself.'

## build — build the package

build:
	swift build $(LINK_SDK_FLAGS)

## test — check the changelog and run the test suite

test:
	./scripts/changelog.sh check
	swift test $(LINK_SDK_FLAGS)

## verify — check the built bundles

verify:
	@test -n "$(strip $(BUNDLES))" || { echo "error: BUNDLES is empty; nothing to verify."; exit 1; }; \
	for bundle in $(BUNDLES); do \
		test -d "$$bundle" || { \
			echo "error: $$bundle is missing. Run make app first, or name the bundle that exists with BUNDLES=."; \
			exit 1; \
		}; \
		unslashed="$$bundle"; while [ "$$unslashed" != "$${unslashed%/}" ]; do unslashed="$${unslashed%/}"; done; \
		expected="$${unslashed##*/}"; \
		expected="$${expected%.app}"; \
		expected="$${expected#$(APP_NAME)-}"; \
		case " $(ARCH_VALUES) " in \
			*" $$expected "*) ;; \
			*) echo "error: $$bundle names no architecture; expected one of $(ARCH_VALUES)."; exit 1 ;; \
		esac; \
		registry="$$bundle/Contents/Resources/$(RESOURCE_BUNDLE)/Contents/Resources/tweaks.json"; \
		test -f "$$registry" || { \
			echo "error: $$registry is missing; the app cannot load its registry."; \
			exit 1; \
		}; \
		test ! -e "$$bundle/$(RESOURCE_BUNDLE)" || { \
			echo "error: $$bundle/$(RESOURCE_BUNDLE) is in the app root; codesign will refuse it."; \
			exit 1; \
		}; \
		test -f "$$bundle/Contents/Resources/AppIcon.icns" || { \
			echo "error: $$bundle ships no AppIcon.icns."; \
			exit 1; \
		}; \
		count="$$(jq length "$$registry")"; \
		source_count="$$(jq length "$(SRC_DIR)/Resources/tweaks.json")"; \
		echo "$$bundle registry: $$count entries (source: $$source_count)"; \
		test "$$count" = "$$source_count" || { \
			echo "error: the registry in $$bundle holds $$count entries, the source holds $$source_count."; \
			exit 1; \
		}; \
		jq -e 'length >= 1 and all(.[]; .id and .category and .title and .description and .domain and .key and .type and (.onValue != null) and (.offValue != null))' "$$registry" >/dev/null || { \
			echo "error: the registry in $$bundle has an entry without a required field."; \
			exit 1; \
		}; \
		binary="$$bundle/Contents/MacOS/$(APP_NAME)"; \
		archs="$$(lipo -archs "$$binary")"; \
		echo "$$bundle architectures: $$archs (expected $$expected)"; \
		test "$$archs" = "$$expected" || { \
			echo "error: $$bundle is $$archs, but $$expected was expected."; \
			exit 1; \
		}; \
		if [ -n "$(strip $(VERSION))" ]; then \
			version="$$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$$bundle/Contents/Info.plist")"; \
			echo "$$bundle version: $$version (expected $(VERSION))"; \
			test "$$version" = "$(VERSION)" || { \
				echo "error: $$bundle reports $$version, but $(VERSION) was expected."; \
				exit 1; \
			}; \
		else \
			echo "$$bundle version: $$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$$bundle/Contents/Info.plist") (no VERSION given)"; \
		fi; \
		codesign --verify --deep --strict "$$bundle" || exit 1; \
		echo "Verified $$bundle."; \
	done

## run — install the bundle for this Mac and launch it

run: install
	open "$(INSTALL_APP)"

## install — copy the bundle for this Mac into ~/Applications

install: app
	@arch="$$(uname -m)"; \
	case " $(ARCH_VALUES) " in \
		*" $$arch "*) ;; \
		*) echo "error: uname -m printed $$arch; expected one of $(ARCH_VALUES)."; exit 1 ;; \
	esac; \
	bundle="$(APP_NAME)-$$arch.app"; \
	mkdir -p "$(INSTALL_DIR)"; \
	rm -rf "$(INSTALL_APP)"; \
	cp -R "$$bundle" "$(INSTALL_APP)"; \
	echo "Installed $$bundle as $(INSTALL_APP)"

## app — the bundles the product ships

app: $(addprefix app-,$(ARCH_SUFFIXES))

# app-<suffix>: one architecture's bundle, in a scratch directory of its own.
# The stem picks the architecture from ARCHES; the bundle carries its name.
$(addprefix app-,$(ARCH_SUFFIXES)): app-%:
	$(call build_bundle,-c release --arch $(call arch_of,$*) --scratch-path $(SPM_DIR)/$(call arch_of,$*),$(APP_NAME)-$(call arch_of,$*).app)

## app-bundle-debug — the bundle for development

app-bundle-debug:
	swift build $(LINK_SDK_FLAGS)
	$(call assemble_bundle,$(call spm_bin_path,),$(APP_BUNDLE_DEBUG))
	@echo "Built $(APP_BUNDLE_DEBUG)"

## run-bundle-debug — build the debug bundle and open it

run-bundle-debug: app-bundle-debug
	open "$(APP_BUNDLE_DEBUG)"

## dmg — the disk images the tap installs

dmg: $(addprefix dmg-,$(ARCH_SUFFIXES))

# dmg-<suffix>: one architecture's disk image. The image name carries the
# version and the architecture, so the tap can match each asset by name.
$(addprefix dmg-,$(ARCH_SUFFIXES)): dmg-%: _require_version app-%
	$(call build_dmg,$(call arch_of,$*),$(APP_NAME)-$(call arch_of,$*).app,$(APP_NAME)-$(VERSION)-$(call arch_of,$*).dmg)

## release-artifacts — the disk images and the checksum file the tap expects

release-artifacts: dmg
	@cd "$(RELEASE_DIR)" && shasum -a 256 $(notdir $(DMGS)) > "$(notdir $(CHECKSUMS))"
	@cd "$(RELEASE_DIR)" && shasum -a 256 -c "$(notdir $(CHECKSUMS))"
	@echo "$(CHECKSUMS):"
	@cat "$(CHECKSUMS)"

## release-notes — print the changelog section of a version (make release-notes VERSION=x.y.z)

release-notes:
	@if [ -z "$(strip $(VERSION))" ]; then \
		echo "error: make release-notes needs a version, for example: make release-notes VERSION=1.2.3"; \
		exit 1; \
	fi
	@./scripts/changelog.sh notes "$(VERSION)"

## release — bump, test, build, verify, commit and tag, without pushing (make release VERSION=x.y.z)

release: _require_version
	@APP_NAME="$(APP_NAME)" ./scripts/release.sh "$(VERSION)"

## clean — remove everything the build produces

clean:
	rm -rf "$(SPM_DIR)" $(APP_BUNDLES) "$(APP_BUNDLE_DEBUG)" "$(RELEASE_DIR)"
	@echo "Removed $(SPM_DIR)/, $(APP_BUNDLES), $(APP_BUNDLE_DEBUG) and $(RELEASE_DIR)/."

# The name of a release artifact carries the version, so the version must be there.
_require_version:
	@if [ -z "$(strip $(VERSION))" ]; then \
		echo "error: $(MAKECMDGOALS) needs a version, for example: make $(MAKECMDGOALS) VERSION=1.2.3"; \
		exit 1; \
	fi

# $(1) the swift build flags that pick the configuration. Prints its bin
# directory. --show-bin-path only resolves the path; it compiles nothing, so the
# build itself runs exactly once.
spm_bin_path = $(shell swift build $(1) --show-bin-path)

# $(1) the bin directory of the build just made, $(2) the path of the bundle. The
# binary comes from that directory, so the executable always matches the build.
define assemble_bundle
	@bin="$(1)/$(APP_NAME)"; \
	rm -rf "$(2)"; \
	mkdir -p "$(2)/Contents/MacOS" "$(2)/Contents/Resources"; \
	cp "$$bin" "$(2)/Contents/MacOS/$(APP_NAME)"; \
	sed -e 's/$$(EXECUTABLE_NAME)/$(APP_NAME)/g' \
		-e 's/$$(PRODUCT_BUNDLE_IDENTIFIER)/com.wigglysheets.$(APP_NAME)/g' \
		-e 's/$$(PRODUCT_NAME)/$(APP_NAME)/g' \
		"$(SRC_DIR)/Info.plist" > "$(2)/Contents/Info.plist"; \
	mkdir -p "$(2)/Contents/Resources/$(RESOURCE_BUNDLE)/Contents/Resources"; \
	cp "$(SRC_DIR)/Resources/tweaks.json" "$(2)/Contents/Resources/$(RESOURCE_BUNDLE)/Contents/Resources/tweaks.json"; \
	cp "$(ICON)" "$(2)/Contents/Resources/$(RESOURCE_BUNDLE)/Contents/Resources/AppIcon.icns"; \
	printf '%s\n' \
		'<?xml version="1.0" encoding="UTF-8"?>' \
		'<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' \
		'<plist version="1.0"><dict>' \
		'<key>CFBundleIdentifier</key><string>com.wigglysheets.$(APP_NAME).resources</string>' \
		'<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>' \
		'<key>CFBundleName</key><string>$(RESOURCE_BUNDLE)</string>' \
		'<key>CFBundlePackageType</key><string>BNDL</string>' \
		'</dict></plist>' > "$(2)/Contents/Resources/$(RESOURCE_BUNDLE)/Contents/Info.plist"; \
	cp "$(ICON)" "$(2)/Contents/Resources/"; \
	if [ -f "$(ENTITLEMENTS)" ]; then cp "$(ENTITLEMENTS)" "$(2)/Contents/Resources/"; fi
endef

# $(1) the swift build flags that pick the architecture and its scratch directory,
# $(2) the path of the bundle. Builds once and assembles from that build's bin
# directory. Stamps the version when one is given and signs ad-hoc.
define build_bundle
	swift build $(1) $(LINK_SDK_FLAGS)
	$(call assemble_bundle,$(call spm_bin_path,$(1)),$(2))
	@if [ -n "$(strip $(VERSION))" ]; then \
		/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $(VERSION)" "$(2)/Contents/Info.plist"; \
		/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $(BUILD_NUMBER)" "$(2)/Contents/Info.plist"; \
	fi
	codesign --force --sign - --options runtime "$(2)"
	codesign --verify --deep --strict "$(2)"
	@echo "Built and signed $(2)"
endef

# $(1) the architecture, $(2) the path of the bundle, $(3) the disk image name.
define build_dmg
	@stage="$(SPM_DIR)/dmg-stage-$(1)"; \
	rm -rf "$$stage"; \
	mkdir -p "$$stage" "$(RELEASE_DIR)"; \
	ditto "$(2)" "$$stage/$(APP_NAME).app"; \
	ln -s /Applications "$$stage/Applications"; \
	hdiutil create -volname "$(APP_NAME)" -srcfolder "$$stage" -ov -format UDZO "$(RELEASE_DIR)/$(3)"; \
	rm -rf "$$stage"; \
	echo "Built $(RELEASE_DIR)/$(3)"
endef
