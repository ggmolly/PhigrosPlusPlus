# phigros++ development against the device plugged in over adb, see the wiki's Development page

APKS ?= ../apks/Phigros-4.2.0
# the game's decrypted ipa, for make ipa
IPA ?= ../apks/Phigros-ios-4.2.0/Phigros.ipa
# Phigros++ installs as its own app, next to the game
export PACKAGE := sh.molly.phigrosplusplus
LIB := build/libphigrospp.so
DEX := build/java.dex
# the discord social sdk's aar (discord's developer portal) unpacked: its library and classes go in the apk
export DISCORD ?= ../sdks/aar
# the library of its xcframework's ios-arm64 slice, which phigros.tools puts in the ios game (scripts/ipa.ts)
export DISCORD_IOS ?= ../sdks/ios/libdiscord_partner_sdk.dylib
DISCORD_DEX := build/discord.dex
SPLIT := out/split_config.arm64_v8a.apk
IOS := build/phigrospp.ios
SOURCES := $(wildcard phigrospp/* phigrospp/lua/* phigrospp/samuelle/* phigrospp/shaders/* mods/* mods/*/* vendor/lua/* vendor/opus/*/* \
	vendor/ogg/*/* vendor/tremor/* vendor/coo/build.zig vendor/coo/build.zig.zon vendor/coo/src/* vendor/coo/src/*/*) \
	build.zig build.zig.zon scripts/build-lib.sh scripts/bundle.sh

# every target talks to the same device or files, one at a time
.NOTPARALLEL:

.PHONY: all lib apk ios ipa ios-logs verify install install-full push push-core reset start stop restart logs profile dev release publish api clean

all: apk

lib: $(LIB)
$(LIB): $(SOURCES) $(APKS)/base.apk $(DEX)
	scripts/build-lib.sh $(APKS)

# android's file picker and its own dialog (android.lua), as a dex the bundle carries
$(DEX): $(wildcard phigrospp/*.java)
	rm -rf build/java
	javac -Xlint:-options -cp $(ANDROID_PLATFORMS)/*/android.jar -d build/java $^
	$(ANDROID_BUILD_TOOLS)/*/d8 --release --min-api 26 --lib $(ANDROID_PLATFORMS)/*/android.jar --output build/java \
		build/java/phigrospp/*.class
	mv build/java/classes.dex $@

# the library's JNI_OnLoad looks for webrtc's classes too
$(DISCORD_DEX): $(DISCORD)/libs/discord_partner_sdk.jar $(DISCORD)/libs/libwebrtc.jar
	$(ANDROID_BUILD_TOOLS)/*/d8 --release --min-api 26 --lib $(ANDROID_PLATFORMS)/*/android.jar --output build $^
	mv build/classes.dex $@

apk: $(SPLIT)
$(SPLIT): $(LIB) $(DISCORD_DEX) scripts/build-apk.sh scripts/patch_libmain.py scripts/patch_apk.py $(wildcard $(APKS)/*.apk)
	scripts/build-apk.sh $(APKS)

# what patches the game's ipa, on phigros.tools too: the library for each ios game of phigrospp/GAMES and the names
# the sources may hook. no game file goes in, so CI builds the same (.github/workflows/ios.yml)
ios: $(IOS)
# mods/taptap.lua hooks nothing, but the classes it calls would count as hooks older patches don't have
HOOKED := $(filter-out mods/taptap.lua,$(wildcard phigrospp/*.c phigrospp/*.zig phigrospp/lua/*.lua \
	phigrospp/samuelle/*.lua mods/*.lua mods/*/*.lua))
$(IOS): $(SOURCES) $(DEX) scripts/build-ios.ts
	node scripts/build-ios.ts $@ $(HOOKED)

# the game's ipa with phigros++ in it, for AltStore or SideStore to sign and install (see the wiki's Development page)
ipa: build/Phigros++.ipa
build/Phigros++.ipa: $(IOS) scripts/ipa.ts scripts/patch_ipa.ts scripts/icon.py scripts/patch_apk.py $(IPA) $(DISCORD_IOS)
	node scripts/patch_ipa.ts $(IPA) $@ $(IOS) $(DISCORD_IOS)

ios-logs:
	idevicesyslog -m libphigrospp

# checks that the apks of a release (RELEASE=<folder>) are these, signature aside
verify: $(SPLIT)
	set -e; for apk in $(RELEASE)/*.apk; do apksigcopier compare --min-sdk-version 24 $$apk out/$${apk##*/}; echo "same: $${apk##*/}"; done

# only the native split, the game data and the other splits stay
install: $(SPLIT)
	adb install-multiple -p $(PACKAGE) $(SPLIT)

install-full: $(SPLIT)
	adb install-multiple -r out/*.apk

push:
	scripts/push.sh

push-core:
	scripts/push.sh --core

reset:
	scripts/push.sh --reset

start:
	adb shell monkey -p $(PACKAGE) -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1

stop:
	adb shell am force-stop $(PACKAGE)

restart: stop start

logs:
	adb logcat -s 'phigros++' DEBUG

# where the game's main thread spends SECONDS of play, by C# method, and a flame graph of every thread
profile:
	python3 scripts/profile.py $(APKS)/dump/script.json $(or $(SECONDS),10)

# the signed bundle, its version line, the lib, the installer's manifest and what patches the ios game in out/ (needs
# the release key, see scripts/release.sh)
release: $(LIB) $(IOS) $(DISCORD_DEX)
	IPA=$(IPA) scripts/release.sh

# a github release of phigrospp/VERSION with what release made, a pre-release for a beta (1.1.0-beta.1).
# the installer has its own releases (github.com/ggmolly/PhigrosPlusPlus-Installer) and patches the game with this one
publish: release
	v=$$(cat phigrospp/VERSION); case $$v in *-*) kind=--prerelease ;; *) kind=--latest ;; esac; \
	gh release create v$$v out/phigrospp.bundle out/phigrospp.version out/phigrospp.installer \
		out/libphigrospp.so out/libdiscord_partner_sdk.so out/discord.dex out/phigrospp.ios \
		out/libdiscord_partner_sdk.dylib api.lua \
		--title "Phigros++ $$v" --generate-notes $$kind

# the wiki's Mod API page, from api.lua (which a release carries for mod authors' editors)
api:
	node scripts/api.ts

dev: install push
	adb logcat -c
	$(MAKE) restart logs

clean:
	rm -rf build out
