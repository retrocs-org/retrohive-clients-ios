# The three things worth typing.
#
# Everything here shells out to tools Xcode already installed, except xcodegen -
# `brew install xcodegen` once.

# Where this file lives, so none of it depends on where you are standing.
#
# `make -C /path/to/retrohive-clients-ios test` always worked - -C changes directory
# first. `make -f /path/to/retrohive-clients-ios/Makefile test` did not, because -f does
# not, and every relative path here was then relative to somebody else's
# directory. Both forms work now, and so does a symlinked Makefile.
ROOT := $(patsubst %/,%,$(dir $(abspath $(lastword $(MAKEFILE_LIST)))))

PROJECT := $(ROOT)/RetroHive.xcodeproj
SCHEME  := RetroHive

# Which simulator to run the tests on. Empty means "whichever iPhone is
# installed", and that is the default on purpose: a device name written down
# here goes stale the moment Apple stops shipping that phone, and the failure
# when it does is a wall of available destinations rather than an answer. Name
# one when a particular phone or iPad is wanted:
#
#   make test SIM='iPhone 17 Pro'
#   make test SIM='iPad Air 11-inch (M4)'
#
SIM ?=

# The connected device's identifier.
#
# Found by looking for a UUID on a line that says connected, rather than by
# counting columns: the first column is the device's name and a name has spaces
# in it. "Tommy's iPhone 16" made a pattern anchored on one word before the
# identifier match nothing at all, and the target then reported no device while
# Xcode was showing it in the menu.
#
# The second pass drops the "connected" requirement, because a phone paired over
# the network is listed differently and is still installable.
# DEVICE= names one, for a Mac with more than one thing paired.
#
# `DEVICE=` and `device=`, because make variables are case sensitive and nothing
# about that is obvious at a prompt.
#
# `device` is also a target in this file. That is not a conflict - make reads
# `name=value` on the command line as a variable and a bare word as a goal - but
# it is why `make install device=1234` did nothing before this existed: with no
# `device` variable defined, the assignment set one nothing read, and the install
# went to whatever was first in the list. An Apple TV, as it turned out.
DEVICE ?= $(device)

# iPhones and iPads only.
#
# devicectl lists everything paired with this Mac - phones, tablets, watches,
# an Apple TV in the same room. This took the first UUID it saw whatever it
# belonged to, and the install then failed with "This app is not made for this
# device" and a device family number, which describes the app rather than the
# mistake.
#
# The grep is on the model name because that is what the list carries. A Vision
# Pro or a watch is excluded by not being named here, which is the safe
# direction: an unrecognised device is skipped rather than installed onto.
FIND_DEVICE = list=$$(xcrun devicectl list devices 2>/dev/null); \
              pat='[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}'; \
              if [ -n "$(DEVICE)" ]; then printf '%s' "$(DEVICE)"; else \
              phones=$$(printf '%s\n' "$$list" | grep -Ei 'iphone|ipad'); \
              u=$$(printf '%s\n' "$$phones" | grep -i connected | grep -oE "$$pat" | head -1); \
              [ -n "$$u" ] || u=$$(printf '%s\n' "$$phones" | grep -oE "$$pat" | head -1); \
              printf '%s' "$$u"; fi

# What simctl launches. It is in project.yml as well, and the two have to agree -
# a launch of the wrong identifier fails with "the request was denied by service
# delegate", which says nothing about which identifier it looked for.
BUNDLE_ID := se.retrohive.app

# Your Apple Developer Team ID, for the targets that build for a phone.
#
# `team=` as well as `TEAM=`, because make variables are case sensitive and
# nothing about that is obvious at a prompt.
#
# Left unset, it is read from the signing certificate's OU field.
#
# Not from the name. "Apple Development: Your Name (ABCDE12345)" puts an
# identifier in the parentheses, and it is tempting because it is right there in
# `security find-identity` output - but that is the individual, not the team. On
# a personal team the two differ, and handing xcodebuild the wrong one produces
# "No Account for Team ...", which sends you looking for a missing account rather
# than a wrong number. The Team ID is the OU of the certificate.
#
# TEAM= still wins, for more than one team or when this finds nothing.
TEAM ?= $(team)
ifeq ($(strip $(TEAM)),)
TEAM := $(shell security find-certificate -a -c "Apple Development" -p 2>/dev/null | \
                openssl x509 -noout -subject 2>/dev/null | \
                sed -n 's/.*OU *= *\([A-Z0-9]\{10\}\).*/\1/p' | head -1)
endif

# Building needs an SDK, not a device, so it asks for no particular one and
# works on a machine with no simulators installed at all.
BUILD_DEST := generic/platform=iOS Simulator

# Newest installed iPhone, by udid. A udid because a name is ambiguous: with two
# runtimes installed the same phone exists twice, and xcodebuild refuses to pick.
FIND_SIM := xcrun simctl list devices available | \
            sed -n 's/^ *iPhone[^(]*(\([0-9A-Fa-f-]\{36\}\)).*/\1/p' | tail -1

.PHONY: help project open build run test device install devices teams destinations lint lint-fix clean archive upload

## The simulator and the phone are separate targets on purpose
##
##   simulator   make run · make test · make build
##   phone       make device TEAM=… · make install TEAM=…
##
## Nothing switches mode behind your back: a target that touches the phone says
## so in its name and refuses without a TEAM.
help:
	@echo
	@echo "  Simulator"
	@echo "    make run                 build, boot a simulator, install, launch"
	@echo "    make run  SIM='iPhone 17 Pro'"
	@echo "    make test                the decoding tests"
	@echo "    make build               compile only, no device needed"
	@echo "    make destinations        simulators installed"
	@echo
	@echo "  iPhone"
	@echo "    make device  TEAM=ABCDE12345    build, signed"
	@echo "    make install TEAM=ABCDE12345    and put it on the phone"
	@echo "    make install DEVICE=...         a particular one, if several are paired"
	@echo "    make devices                    what this Mac can install onto"
	@echo "    make teams                      signing teams it has a certificate for"
	@echo
	@echo "  App Store"
	@echo "    make archive TEAM=ABCDE12345    a signed Release archive, in dist/ios"
	@echo "    make upload  TEAM=...           and send it to App Store Connect (needs an API key, see BUILD.md)"
	@echo
	@echo "  Both"
	@echo "    make project             regenerate the Xcode project"
	@echo "    make open                and open it"
	@echo "    make lint                what SwiftLint finds"
	@echo "    make lint-fix            and what it can correct itself"
	@echo "    make clean"
	@echo

# The build number, from the BUILD file.
#
# One number, in one place: the version in the bundle is the version in the
# repository rather than a second copy somebody has to remember to change.
#
# Falls back to 1 rather than 0. A missing BUILD file should not produce a
# version somebody could mistake for a real one, and it must never produce an
# empty string - CFBundleVersion has to be a number, and an invalid one is not a
# build error, it is an app that launches and is killed.
BUILD_NUMBER := $(shell cat $(ROOT)/BUILD 2>/dev/null || echo 1)

# Passed to xcodebuild rather than written into project.yml.
#
# project.yml carries a literal, because a substitution that fails there reaches
# CFBundleVersion as text and iOS kills the app at launch without saying why.
# A build setting on the command line either applies or does not.
VERSION_ARG := CURRENT_PROJECT_VERSION=$(BUILD_NUMBER)

## Generate the Xcode project from project.yml
project:
	@echo "Build $(BUILD_NUMBER)"
	cd $(ROOT) && xcodegen generate

## Generate it and open Xcode
open: project
	open $(PROJECT)

## Build for the simulator without opening Xcode
build: project
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -destination '$(BUILD_DEST)' $(VERSION_ARG) build

## Run the decoding tests
test: project
	@if [ -n "$(SIM)" ]; then \
	    dest="platform=iOS Simulator,name=$(SIM)"; \
	else \
	    udid=$$($(FIND_SIM)); \
	    if [ -z "$$udid" ]; then \
	        echo "No iPhone simulator installed. Install one under"        >&2; \
	        echo "Xcode > Settings > Components, or name a device you have:" >&2; \
	        echo "    make test SIM='iPad Air 11-inch (M4)'"               >&2; \
	        exit 1; \
	    fi; \
	    dest="id=$$udid"; \
	fi; \
	echo "xcodebuild -destination '$$dest' test"; \
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -destination "$$dest" $(VERSION_ARG) test

## Boot a simulator, install and launch — without opening Xcode
##
## The same pick as `make test`: the newest installed iPhone, by udid. Override
## with SIM, as everywhere else.
##
##   make run SIM='iPhone 17 Pro'
run: project
	@if [ -n "$(SIM)" ]; then \
	    udid=$$(xcrun simctl list devices available | \
	            sed -n "s/^ *$(SIM) (\([0-9A-Fa-f-]\{36\}\)).*/\1/p" | tail -1); \
	else \
	    udid=$$($(FIND_SIM)); \
	fi; \
	if [ -z "$$udid" ]; then \
	    echo "No such simulator. make destinations lists what is installed." >&2; \
	    exit 1; \
	fi; \
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -destination "id=$$udid" $(VERSION_ARG) build || exit 1; \
	app=$$(xcodebuild -project $(PROJECT) -scheme $(SCHEME) -destination "id=$$udid" \
	         -showBuildSettings 2>/dev/null | \
	       awk -F' = ' '/ BUILT_PRODUCTS_DIR /{d=$$2} / FULL_PRODUCT_NAME /{n=$$2} END{print d"/"n}'); \
	xcrun simctl boot "$$udid" 2>/dev/null || true; \
	open -a Simulator; \
	xcrun simctl install "$$udid" "$$app"; \
	xcrun simctl launch "$$udid" $(BUNDLE_ID)

## Build for a connected iPhone
##
## Signing is passed on the command line rather than written into project.yml,
## which is regenerated from scratch every time and would lose it - and a team id
## in a file everybody shares is somebody else's account in your commits.
##
##   make device TEAM=ABCDE12345
device: project
	@test -n "$(TEAM)" || { \
	    echo "No Apple Developer Team ID, and none could be found."      >&2; \
	    echo                                                             >&2; \
	    echo "    make device TEAM=ABCDE12345"                           >&2; \
	    echo                                                             >&2; \
	    echo "It is the ten characters in the parentheses here - not the" >&2; \
	    echo "long fingerprint, which is the certificate:"               >&2; \
	    echo                                                             >&2; \
	    security find-identity -v -p codesigning 2>/dev/null | head -5   >&2 || true; \
	    echo                                                             >&2; \
	    echo "Xcode > Settings > Accounts shows it too."                 >&2; \
	    echo                                                             >&2; \
	    echo "An Apple ID must be signed in there either way. A free one" >&2; \
	    echo "is enough, but without it the build fails with \"No Account" >&2; \
	    echo "for Team\" however right the number is."                    >&2; \
	    exit 1; \
	}
	@echo "Signing with team $(TEAM)"
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) \
	    -destination 'generic/platform=iOS' \
	    $(VERSION_ARG) \
	    DEVELOPMENT_TEAM=$(TEAM) \
	    CODE_SIGN_STYLE=Automatic \
	    CODE_SIGN_IDENTITY="Apple Development" \
	    -allowProvisioningUpdates \
	    build
	@echo
	@echo "Built and signed. It is not on the phone yet:"
	@echo "    make install$(if $(TEAM), TEAM=$(TEAM),)"
	@echo

## Build it and put it on the phone that is plugged in
##
##   make install TEAM=ABCDE12345
install: device
	@udid=$$($(FIND_DEVICE)); \
	if [ -z "$$udid" ]; then \
	    echo                                                                  >&2; \
	    echo "No iPhone or iPad found. Plug one in, unlock it, and answer"    >&2; \
	    echo "Trust This Computer. Name one with DEVICE=... if there are several." >&2; \
	    echo                                                                  >&2; \
	    echo "What devicectl can see - note that anything that is not a phone" >&2; \
	    echo "or a tablet is skipped, because this app is built for those:"    >&2; \
	    echo                                                                  >&2; \
	    xcrun devicectl list devices 2>&1 | head -12                          >&2; \
	    exit 1; \
	fi; \
	app=$$(xcodebuild -project $(PROJECT) -scheme $(SCHEME) \
	         -destination 'generic/platform=iOS' -showBuildSettings 2>/dev/null | \
	       awk -F' = ' '/ BUILT_PRODUCTS_DIR /{d=$$2} / FULL_PRODUCT_NAME /{n=$$2} END{print d"/"n}'); \
	echo "Installing $$app onto $$udid"; \
	xcrun devicectl device install app --device "$$udid" "$$app"

## Devices this Mac can install onto
##
## Marked up rather than passed through. devicectl lists everything paired -
## phones, tablets, watches, an Apple TV in the same room - and `make install`
## only offers the ones this app is built for. A raw list invites somebody to
## copy the wrong identifier, which is how an app reached a television.
devices:
	@list=$$(xcrun devicectl list devices 2>/dev/null) || { \
	    echo "  devicectl needs Xcode 15 or later; use Xcode's Run button instead." >&2; \
	    exit 1; \
	}; \
	pat='[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}'; \
	chosen=$$($(FIND_DEVICE)); \
	found=0; \
	printf '%s\n' "$$list" | grep -oE "$$pat" | while read -r u; do \
	    line=$$(printf '%s\n' "$$list" | grep "$$u"); \
	    name=$$(printf '%s' "$$line" | sed -E "s/[[:space:]]{2,}$$u.*//" | sed 's/[[:space:]]*$$//'); \
	    if printf '%s' "$$line" | grep -qEi 'iphone|ipad'; then \
	        if [ "$$u" = "$$chosen" ]; then mark="* "; else mark="  "; fi; \
	    else \
	        mark="- "; \
	    fi; \
	    printf '  %s%-34s %s\n' "$$mark" "$$name" "$$u"; \
	done; \
	echo; \
	if [ -n "$$chosen" ]; then \
	    echo "  * is what make install would use. Name another with DEVICE=..."; \
	else \
	    echo "  Nothing here is an iPhone or iPad, so make install has nothing to use."; \
	fi; \
	echo "  - is paired but not something this app is built for."

## Signing teams this Mac has a certificate for
##
## What DEVICE= is to install, TEAM= is to signing - and finding the number has
## been the harder of the two. `security find-identity` puts an identifier in
## parentheses after the name and it is tempting, but that is the individual. The
## Team ID is the certificate's OU, which is what this reads.
##
## Every certificate, not the first. The detection above takes the first it finds,
## which is right on a Mac with one team and silently wrong on a Mac with two.
teams:
	@certs=$$(security find-certificate -a -c "Apple Development" -p 2>/dev/null); \
	if [ -z "$$certs" ]; then \
	    echo "  No Apple Development certificate in the keychain." >&2; \
	    echo "  Xcode > Settings > Accounts, then Manage Certificates." >&2; \
	    exit 1; \
	fi; \
	tmp=$$(mktemp -d); \
	printf '%s\n' "$$certs" | \
	  csplit -sz -f "$$tmp/c-" - '/BEGIN CERTIFICATE/' '{*}' 2>/dev/null || true; \
	for f in "$$tmp"/c-*; do \
	    [ -f "$$f" ] || continue; \
	    subj=$$(openssl x509 -noout -subject -in "$$f" 2>/dev/null) || continue; \
	    id=$$(printf '%s' "$$subj" | sed -n 's/.*OU *= *\([A-Z0-9]\{10\}\).*/\1/p'); \
	    who=$$(printf '%s' "$$subj" | sed -n 's/.*CN *= *Apple Development: *\([^,/]*\).*/\1/p'); \
	    [ -n "$$id" ] || continue; \
	    if [ "$$id" = "$(TEAM)" ]; then mark="* "; else mark="  "; fi; \
	    printf '  %s%-34s %s\n' "$$mark" "$$who" "$$id"; \
	done | sort -u -k3; \
	rm -rf "$$tmp"; \
	echo; \
	echo "  * is what the build would use. Name another with TEAM=..."


## What SwiftLint finds
##
## Needs `brew install swiftlint`, and says so rather than failing with
## "swiftlint: command not found" - which reads like a broken Makefile rather
## than a missing tool.
##
## Not part of `make build` or `make test` on purpose. A linter that can stop a
## build is one people learn to route around, and the compiler and the tests
## answer a different question: whether it works, rather than whether it reads
## the way the rest of the file does.
lint:
	@command -v swiftlint >/dev/null 2>&1 || { \
	    echo "SwiftLint is not installed:"        >&2; \
	    echo "    brew install swiftlint"         >&2; \
	    exit 1; \
	}
	@cd $(ROOT) && swiftlint lint --quiet --config .swiftlint.yml

## What SwiftLint can correct on its own
##
## Separate from `lint`, and never run by anything else: this rewrites files.
## A target that edits the tree should be one somebody typed on purpose.
lint-fix:
	@command -v swiftlint >/dev/null 2>&1 || { \
	    echo "SwiftLint is not installed:"        >&2; \
	    echo "    brew install swiftlint"         >&2; \
	    exit 1; \
	}
	@cd $(ROOT) && swiftlint --fix --config .swiftlint.yml
	@echo
	@echo "Files were rewritten. Check what changed before committing:"
	@echo "    git diff"
	@echo

## What is installed to run on
destinations:
	@xcrun simctl list devices available

clean:
	rm -rf $(PROJECT) $(ROOT)/.build $(ROOT)/DerivedData

## A Release archive for the App Store
##
## Under dist/ios rather than build/: on a case-insensitive Mac, build/ and the
## BUILD file are one path - the trap the Android client already fell into.
## dist/ is ignored by git and by the release tool.
##
## Signed for development here; `make upload` re-signs it for distribution when
## it exports, which is the order Xcode's own Organizer uses. The build number
## comes from BUILD, as everywhere, and App Store Connect refuses one it has
## seen before - `make bump-build` first.
ARCHIVE    := $(ROOT)/dist/ios/RetroHive.xcarchive
EXPORT_DIR := $(ROOT)/dist/ios/export

archive: project
	@test -n "$(TEAM)" || { echo "No Team ID: make archive TEAM=ABCDE12345 (make teams lists them)" >&2; exit 1; }
	@echo "Archiving build $(BUILD_NUMBER) for team $(TEAM)"
	rm -rf "$(ARCHIVE)"
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) -configuration Release \
	    -destination 'generic/platform=iOS' \
	    -archivePath "$(ARCHIVE)" \
	    $(VERSION_ARG) \
	    DEVELOPMENT_TEAM=$(TEAM) \
	    CODE_SIGN_STYLE=Automatic \
	    CODE_SIGN_IDENTITY="Apple Development" \
	    -allowProvisioningUpdates \
	    archive
	@echo
	@echo "  $(ARCHIVE)"
	@echo "  Next: make upload TEAM=$(TEAM)"

## Export the archive and upload it to App Store Connect
##
## With an App Store Connect API key, so no Apple ID password is involved and it
## works over SSH: App Store Connect > Users and Access > Integrations > Keys,
## role App Manager. Keep the .p8 where altool and Xcode look for it:
##
##   ~/.appstoreconnect/private_keys/AuthKey_<KEY_ID>.p8
##
##   make upload TEAM=ABCDE12345 ASC_KEY_ID=XXXXXXXXXX ASC_ISSUER_ID=xxxxxxxx-xxxx-...
##
## The build appears in TestFlight once Apple has processed it; submitting it
## for review stays a decision made in App Store Connect.
ASC_KEY_ID    ?=
ASC_ISSUER_ID ?=
ASC_KEY_PATH  ?= $(HOME)/.appstoreconnect/private_keys/AuthKey_$(ASC_KEY_ID).p8

upload:
	@test -d "$(ARCHIVE)" || { echo "No archive yet: make archive TEAM=..." >&2; exit 1; }
	@test -n "$(TEAM)" || { echo "No Team ID: make upload TEAM=ABCDE12345" >&2; exit 1; }
	@test -n "$(ASC_KEY_ID)" -a -n "$(ASC_ISSUER_ID)" || { \
	    echo "Needs an App Store Connect API key:" >&2; \
	    echo "    make upload TEAM=$(TEAM) ASC_KEY_ID=... ASC_ISSUER_ID=..." >&2; \
	    echo "BUILD.md says where to make one and where the .p8 goes." >&2; exit 1; }
	@test -f "$(ASC_KEY_PATH)" || { echo "No key file at $(ASC_KEY_PATH)" >&2; exit 1; }
	@mkdir -p "$(EXPORT_DIR)"
	@printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>' \
	    '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' \
	    '<plist version="1.0"><dict>' \
	    '<key>method</key><string>app-store-connect</string>' \
	    '<key>destination</key><string>upload</string>' \
	    '<key>teamID</key><string>$(TEAM)</string>' \
	    '<key>signingStyle</key><string>automatic</string>' \
	    '<key>manageAppVersionAndBuildNumber</key><false/>' \
	    '</dict></plist>' > "$(EXPORT_DIR)/ExportOptions.plist"
	xcodebuild -exportArchive \
	    -archivePath "$(ARCHIVE)" \
	    -exportOptionsPlist "$(EXPORT_DIR)/ExportOptions.plist" \
	    -exportPath "$(EXPORT_DIR)" \
	    -allowProvisioningUpdates \
	    -authenticationKeyPath "$(ASC_KEY_PATH)" \
	    -authenticationKeyID "$(ASC_KEY_ID)" \
	    -authenticationKeyIssuerID "$(ASC_ISSUER_ID)"
	@echo
	@echo "  Uploaded build $(BUILD_NUMBER). It shows in TestFlight once Apple has processed it."

include tools/release.mk
