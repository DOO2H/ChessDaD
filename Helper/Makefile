TARGET := iphone:clang:16.5:15.0
ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

TOOL_NAME = chessdad-helper
chessdad-helper_FILES = ../src/helper/main.mm ../src/ios/CDAppDiscovery.mm ../src/ios/CDLogger.mm ../src/ios/CDAppProfile.mm ../src/ios/CDWorkThread.mm
chessdad-helper_FRAMEWORKS = Foundation CoreFoundation
chessdad-helper_INSTALL_PATH = /usr/libexec
chessdad-helper_CCFLAGS = -std=c++17 -O2 -Wall -Wno-unused-function
chessdad-helper_CFLAGS = -fobjc-arc -Wall -Wno-unused-function -DDISABLE_ROOTLESS_COMPAT_WARNING
chessdad-helper_CODESIGN_FLAGS = -Sentitlements.plist
ifeq ($(THEOS_PACKAGE_SCHEME),roothide)
chessdad-helper_LDFLAGS = -lroothide
endif

include $(THEOS_MAKE_PATH)/tool.mk
