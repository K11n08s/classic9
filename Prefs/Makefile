include ../Packages/$(C9_PACKAGE)/package.mk

TARGET := iphone:clang:16.5:15.0
ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = $(C9_PREFS)

$(BUNDLE_NAME)_FILES = C9PrefsController.m
$(BUNDLE_NAME)_FRAMEWORKS = UIKit PhotosUI
$(BUNDLE_NAME)_PRIVATE_FRAMEWORKS = Preferences
$(BUNDLE_NAME)_INSTALL_PATH = /Library/PreferenceBundles
$(BUNDLE_NAME)_CFLAGS = -fobjc-arc

include $(THEOS_MAKE_PATH)/bundle.mk
