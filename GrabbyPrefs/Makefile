THEOS_PACKAGE_SCHEME ?= rootless
TARGET ?= iphone:clang:latest:15.0
ARCHS ?= arm64 arm64e

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = GrabbyPrefs
GrabbyPrefs_FILES = GRRootListController.m
GrabbyPrefs_FRAMEWORKS = UIKit Foundation
GrabbyPrefs_PRIVATE_FRAMEWORKS = Preferences
GrabbyPrefs_INSTALL_PATH = /Library/PreferenceBundles
GrabbyPrefs_CFLAGS = -fobjc-arc -I../Sources -Wno-deprecated-declarations
GrabbyPrefs_LDFLAGS = -F$(CURDIR)/Stubs

include $(THEOS_MAKE_PATH)/bundle.mk
