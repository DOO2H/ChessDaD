TARGET := iphone:clang:16.5:15.0
ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = ChessDaDPrefs

ChessDaDPrefs_FILES = CDRootListController.m
ChessDaDPrefs_FRAMEWORKS = UIKit Foundation CoreFoundation
ChessDaDPrefs_PRIVATE_FRAMEWORKS = Preferences
ChessDaDPrefs_INSTALL_PATH = /Library/PreferenceBundles
ChessDaDPrefs_CFLAGS = -fobjc-arc -Wall -Wno-unused-function -DDISABLE_ROOTLESS_COMPAT_WARNING

include $(THEOS_MAKE_PATH)/bundle.mk
