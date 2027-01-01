TARGET := iphone:clang:16.5:15.0
ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = ChessDaDPrefs

ChessDaDPrefs_FILES = CDRootListController.mm CDTargetPicker.mm CDLogViewController.mm ../src/ios/CDAppDiscovery.mm ../src/ios/CDLogger.mm ../src/ios/CDAppProfile.mm ../src/ios/CDWorkThread.mm
ChessDaDPrefs_FRAMEWORKS = UIKit Foundation CoreFoundation
ChessDaDPrefs_PRIVATE_FRAMEWORKS = Preferences
ChessDaDPrefs_INSTALL_PATH = /Library/PreferenceBundles
ChessDaDPrefs_CFLAGS = -fobjc-arc -Wall -Wno-unused-function -DDISABLE_ROOTLESS_COMPAT_WARNING

ChessDaDPrefs_CCFLAGS = -std=c++17 -Wall -Wno-unused-function

include $(THEOS_MAKE_PATH)/bundle.mk
