THEOS_PACKAGE_SCHEME ?= rootless
TARGET ?= iphone:clang:latest:15.0
ARCHS ?= arm64 arm64e
FINALPACKAGE = 1

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = Grabby

Grabby_FILES = \
	Sources/Tweak.xm \
	Sources/GRRootPath.m \
	Sources/GRMediaItem.m \
	Sources/GRPlaylistParser.m \
	Sources/GRMediaSniffer.m \
	Sources/GRDownloadManager.m \
	Sources/GRFloatingButton.m \
	Sources/GRSheetViewController.m

Grabby_CFLAGS = -fobjc-arc -ISources -Wno-deprecated-declarations -Wno-unused-variable
Grabby_FRAMEWORKS = UIKit Foundation WebKit AVFoundation Photos UserNotifications CoreMedia CoreFoundation CoreGraphics QuartzCore
Grabby_LIBRARIES =

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += GrabbyPrefs
include $(THEOS_MAKE_PATH)/aggregate.mk
