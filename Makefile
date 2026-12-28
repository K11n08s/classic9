# Builds one package at a time. Pick it with C9_PACKAGE (all, slider,
# notifications, locksound) or use ./build.sh to build every package.
C9_PACKAGE ?= all
export C9_PACKAGE
include Packages/$(C9_PACKAGE)/package.mk

TARGET := iphone:clang:16.5:15.0
ARCHS = arm64 arm64e
THEOS_PACKAGE_SCHEME = rootless
# Theos writes debs to "packages" by default. On macOS (case-insensitive) that is
# the same folder as our "Packages" definitions, so use a distinct name.
THEOS_PACKAGE_DIR_NAME = build-debs
INSTALL_TARGET_PROCESSES = SpringBoard

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = $(C9_TWEAK)
$(TWEAK_NAME)_FILES = Shared/C9Core.m Shared/C9NotificationTracker.xm Shared/C9ClassicIcons.m \
	$(foreach module,$(C9_MODULES),$(wildcard Modules/$(module)/*.m) $(wildcard Modules/$(module)/*.xm))
$(TWEAK_NAME)_CFLAGS = -fobjc-arc -IShared
ifneq ($(filter Call Passcode,$(C9_MODULES)),)
$(TWEAK_NAME)_FILES += Shared/C9RingButton.m
endif
$(TWEAK_NAME)_FRAMEWORKS = UIKit QuartzCore AudioToolbox
ifneq ($(filter Music,$(C9_MODULES)),)
$(TWEAK_NAME)_FRAMEWORKS += MediaPlayer
$(TWEAK_NAME)_PRIVATE_FRAMEWORKS = MediaRemote
endif

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += Prefs
include $(THEOS_MAKE_PATH)/aggregate.mk
