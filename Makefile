CC := xcrun clang
COMMON_FLAGS := -fobjc-arc -fvisibility=hidden -Wall -Wextra -Werror -O2 -Isrc
FLAGS := -arch arm64e $(COMMON_FLAGS)
CI_FLAGS := -arch arm64 $(COMMON_FLAGS)
LIBS := -framework AppKit -framework Foundation -framework QuartzCore
SDK_PATH := $(shell xcrun --show-sdk-path)
SDK_ACTIVITY_TBD := $(SDK_PATH)/System/Library/PrivateFrameworks/ActivityUIServices.framework/ActivityUIServices.tbd
HAVE_SDK_ACTIVITY := $(if $(FORCE_STUB_SDK),,$(shell grep -q 'SystemApertureMetricsRequest' "$(SDK_ACTIVITY_TBD)" 2>/dev/null && echo 1))
ifeq ($(HAVE_SDK_ACTIVITY),1)
ACTIVITY := -F$(SDK_PATH)/System/Library/PrivateFrameworks -weak_framework ActivityUIServices
else
ACTIVITY := -Fsdk -weak_framework ActivityUIServices
endif
CORE := src/Config.m src/ScreenHooks.m
DYLIB := build/LarpNotch.dylib
DAEMON := build/LarpNotchDaemon
APP := build/LarpNotch.app
APP_SOURCES := app/LarpNotchApp.swift app/ControlCenterView.swift
APP_BIN := $(APP)/Contents/MacOS/LarpNotch
APP_RES := $(APP)/Contents/Resources
SDK_VER := $(shell xcrun --sdk macosx --show-sdk-version)
VERSION ?= 1.0.0
RELEASE_ZIP := build/LarpNotch-v$(VERSION)-arm64e.zip

.PHONY: all app daemon install uninstall clean test test-ci release
.DELETE_ON_ERROR:
all: $(APP)

app: $(APP)

daemon: $(DAEMON)

install: $(APP)
	rm -rf /Applications/LarpNotch.app
	ditto $(APP) /Applications/LarpNotch.app
	sudo /Applications/LarpNotch.app/Contents/MacOS/LarpNotch --install

uninstall:
	sudo /Applications/LarpNotch.app/Contents/MacOS/LarpNotch --uninstall || true
	rm -rf /Applications/LarpNotch.app

build:
	mkdir -p $@

$(DYLIB): src/Entry.m src/ExpandedWidth.m src/CornerHooks.m src/NowPlayingHooks.m src/SpotlightHooks.m src/ScreenCornerOverlay.m src/WindowServerHooks.m src/ActivityMetrics.h $(CORE) src/LarpNotch.h Makefile | build
	$(CC) $(FLAGS) -dynamiclib -Wl,-install_name,@rpath/LarpNotch.dylib $(filter %.m,$^) $(LIBS) $(ACTIVITY) -o $@
	codesign -f -s - $@
	codesign --verify --strict $@

$(DAEMON): src/Daemon.m Makefile | build
	$(CC) $(FLAGS) src/Daemon.m -framework Foundation -framework CoreFoundation -o $@
	codesign -f -s - $@
	codesign --verify --strict $@

$(APP): $(APP_SOURCES) app/Info.plist $(DYLIB) $(DAEMON) Makefile | build
	rm -rf $(APP)
	mkdir -p $(APP)/Contents/MacOS $(APP_RES)
	cp app/Info.plist $(APP)/Contents/Info.plist
	$(if $(BUILD_NUMBER),/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $(BUILD_NUMBER)" $(APP)/Contents/Info.plist,)
	cp $(DYLIB) $(APP_RES)/LarpNotch.dylib
	cp $(DAEMON) $(APP_RES)/LarpNotchDaemon
	xcrun swiftc -O -target arm64-apple-macosx14.0 -parse-as-library -framework AppKit -framework SwiftUI -framework Combine $(APP_SOURCES) -o $(APP_BIN)
	codesign -f -s - $(APP_RES)/LarpNotch.dylib
	codesign -f -s - $(APP_RES)/LarpNotchDaemon
	codesign -f -s - --deep $(APP)
	codesign --verify --deep --strict $(APP)

build/tests: tests/ScreenTests.m $(CORE) src/LarpNotch.h Makefile | build
	$(CC) $(FLAGS) $(filter %.m,$^) $(LIBS) -o $@
	codesign -f -s - $@

test: $(DYLIB) build/tests build/width-tests build/width-test.dylib build/layout-tests build/nowplaying-tests build/corner-tests build/spotlight-tests build/screencorner-tests build/windowserver-tests
	./build/tests
	./build/tests --force
	./build/tests --real
	./build/corner-tests
	./build/spotlight-tests
	./build/screencorner-tests
	./build/windowserver-tests
	./build/nowplaying-tests
	LARPNOTCH_CONFIG='{}' ./build/layout-tests 366
	LARPNOTCH_CONFIG='{"nowPlayingWidth":386,"expandedWidth":440}' ./build/layout-tests 386
	DYLD_INSERT_LIBRARIES="$(CURDIR)/$(DYLIB)" ./build/width-tests 374
	echo '{}' > build/width-test.json
	DYLD_INSERT_LIBRARIES="$(CURDIR)/build/width-test.dylib" ./build/width-tests 550
	echo '{"expandedWidth":480}' > build/width-test.json
	DYLD_INSERT_LIBRARIES="$(CURDIR)/build/width-test.dylib" ./build/width-tests 600
	LARPNOTCH_CONFIG='{"expandedWidth":408}' DYLD_INSERT_LIBRARIES="$(CURDIR)/build/width-test.dylib" ./build/width-tests 510

build/ci-tests: tests/ScreenTests.m $(CORE) src/LarpNotch.h Makefile | build
	$(CC) $(CI_FLAGS) $(filter %.m,$^) $(LIBS) -o $@
	codesign -f -s - $@

build/ci-corner-tests: tests/CornerHookTests.m src/CornerHooks.m src/LarpNotch.h Makefile | build
	$(CC) $(CI_FLAGS) $(filter %.m,$^) $(LIBS) -o $@
	codesign -f -s - $@

build/ci-spotlight-tests: tests/SpotlightHookTests.m src/SpotlightHooks.m src/LarpNotch.h Makefile | build
	$(CC) $(CI_FLAGS) $(filter %.m,$^) $(LIBS) -o $@
	codesign -f -s - $@

build/ci-screencorner-tests: tests/ScreenCornerTests.m src/ScreenCornerOverlay.m src/LarpNotch.h Makefile | build
	$(CC) $(CI_FLAGS) $(filter %.m,$^) $(LIBS) -o $@
	codesign -f -s - $@

build/ci-nowplaying-tests: tests/NowPlayingHookTests.m src/NowPlayingHooks.m src/LarpNotch.h Makefile | build
	$(CC) $(CI_FLAGS) $(filter %.m,$^) $(LIBS) -o $@
	codesign -f -s - $@

build/ci-windowserver-tests: tests/WindowServerHookTests.m src/WindowServerHooks.m src/Config.m src/LarpNotch.h Makefile | build
	$(CC) $(CI_FLAGS) $(filter %.m,$^) -framework Foundation -framework CoreGraphics -o $@
	codesign -f -s - $@

build/ci-layout-config.o: src/Config.m src/LarpNotch.h Makefile | build
	$(CC) $(CI_FLAGS) -c $< -o $@

build/ci-layout-tests: tests/NowPlayingLayout.swift build/ci-layout-config.o src/LarpNotch.h Makefile | build
	xcrun swiftc -target arm64-apple-macosx14.0 -parse-as-library -import-objc-header src/LarpNotch.h $< build/ci-layout-config.o -o $@
	codesign -f -s - $@

# Hosted macOS images can differ from the target OS. Keep host-specific checks in make test.
test-ci: build/ci-tests build/ci-corner-tests build/ci-spotlight-tests build/ci-screencorner-tests build/ci-nowplaying-tests build/ci-windowserver-tests build/ci-layout-tests
	./build/ci-tests
	./build/ci-tests --force
	./build/ci-corner-tests
	./build/ci-spotlight-tests
	./build/ci-screencorner-tests
	./build/ci-windowserver-tests --portable
	./build/ci-nowplaying-tests --portable
	LARPNOTCH_CONFIG='{}' ./build/ci-layout-tests 366
	LARPNOTCH_CONFIG='{"nowPlayingWidth":386,"expandedWidth":440}' ./build/ci-layout-tests 386

release: all test test-ci
	rm -f $(RELEASE_ZIP)
	ditto -c -k --sequesterRsrc --keepParent $(APP) $(RELEASE_ZIP)
	shasum -a 256 $(RELEASE_ZIP)

clean:
	rm -rf $(DYLIB) $(DAEMON) $(APP) $(RELEASE_ZIP) build/tests build/width-tests build/width-test.dylib build/width-test.json build/layout-config.o build/layout-tests build/nowplaying-tests build/corner-tests build/spotlight-tests build/screencorner-tests build/windowserver-tests build/ci-tests build/ci-corner-tests build/ci-spotlight-tests build/ci-screencorner-tests build/ci-windowserver-tests build/ci-nowplaying-tests build/ci-layout-config.o build/ci-layout-tests build/bubble-render-tests

build/corner-tests: tests/CornerHookTests.m src/CornerHooks.m src/LarpNotch.h Makefile | build
	$(CC) $(FLAGS) $(filter %.m,$^) $(LIBS) -o $@
	codesign -f -s - $@

build/spotlight-tests: tests/SpotlightHookTests.m src/SpotlightHooks.m src/LarpNotch.h Makefile | build
	$(CC) $(FLAGS) $(filter %.m,$^) $(LIBS) -o $@
	codesign -f -s - $@

build/screencorner-tests: tests/ScreenCornerTests.m src/ScreenCornerOverlay.m src/LarpNotch.h Makefile | build
	$(CC) $(FLAGS) $(filter %.m,$^) $(LIBS) -o $@
	codesign -f -s - $@

build/windowserver-tests: tests/WindowServerHookTests.m src/WindowServerHooks.m src/Config.m src/LarpNotch.h Makefile | build
	$(CC) $(FLAGS) $(filter %.m,$^) -framework Foundation -framework CoreGraphics -o $@
	codesign -f -s - $@

build/nowplaying-tests: tests/NowPlayingHookTests.m src/NowPlayingHooks.m src/LarpNotch.h Makefile | build
	$(CC) $(FLAGS) $(filter %.m,$^) $(LIBS) -o $@
	codesign -f -s - $@

build/width-tests: tests/WidthTests.m src/ActivityMetrics.h Makefile | build
	$(CC) $(FLAGS) $< $(LIBS) $(ACTIVITY) -o $@
	codesign -f -s - $@

build/width-test.dylib: tests/WidthEntry.m src/ExpandedWidth.m src/Config.m src/LarpNotch.h src/ActivityMetrics.h Makefile | build
	$(CC) $(FLAGS) -dynamiclib $(filter %.m,$^) $(LIBS) $(ACTIVITY) -o $@
	codesign -f -s - $@

build/layout-config.o: src/Config.m src/LarpNotch.h Makefile | build
	$(CC) $(FLAGS) -c $< -o $@

build/layout-tests: tests/NowPlayingLayout.swift build/layout-config.o src/LarpNotch.h Makefile | build
	xcrun swiftc -target arm64e-apple-macosx$(shell xcrun --sdk macosx --show-sdk-version) -parse-as-library -import-objc-header src/LarpNotch.h $< build/layout-config.o -o $@
	codesign -f -s - $@

.PHONY: test-bubble-render
test-bubble-render: build/bubble-render-tests
	./build/bubble-render-tests

build/bubble-render-tests: tests/FloatingBubbleRenderTests.m src/CornerHooks.m src/LarpNotch.h Makefile | build
	$(CC) $(FLAGS) $(filter %.m,$^) $(LIBS) -framework Metal -o $@
	codesign -f -s - $@
