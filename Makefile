THEOS_PACKAGE_SCHEME ?= roothide
TARGET := iphone:clang:16.5:15.0
ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = ChessDaD

ChessDaD_FILES = 	src/ios/Tweak.xm 	src/ios/CDPaths.mm src/ios/CDLogger.mm 	src/ios/CDScopeGuard.mm 	src/ios/CDConfig.mm 	src/ios/CDBoardCapture.mm 	src/ios/CDOverlayWindow.mm 	src/ios/CDController.mm src/ios/CDModelReader.mm src/ios/CDAppDiscovery.mm src/ios/CDWebCapture.mm src/ios/CDSafeSend.mm src/ios/CDAppProfile.mm src/ios/CDWorkThread.mm 	src/core/CDChessEngineCore.cpp 	src/core/CDBoardRecognizer.cpp src/core/CDAdaptiveVision.cpp src/core/CDMoveList.cpp src/core/CDPositionTracker.cpp 	src/core/CDOpeningBook.cpp 	src/core/CDExplainer.cpp 	src/core/CDStockfishWrapper.cpp

ChessDaD_CCFLAGS = -std=c++17 -O2 -fno-strict-aliasing -DNDEBUG -DIS_64BIT -DUSE_NEON=8 -DUSE_POPCNT -DNNUE_EMBEDDING_OFF -fvisibility=hidden -fvisibility-inlines-hidden -Wall -Wno-unused-function -Isrc/core -Ithird_party/stockfish/src
ChessDaD_CFLAGS = -fobjc-arc -fvisibility=hidden -Wall -Wno-unused-function -DDISABLE_ROOTLESS_COMPAT_WARNING -Isrc/core -Isrc/ios
ChessDaD_FRAMEWORKS = UIKit Foundation CoreFoundation CoreGraphics QuartzCore Vision
ChessDaD_LDFLAGS = -Lthird_party/stockfish/build-ios -Wl,-hidden-lstockfish -lc++

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += Preferences Helper
include $(THEOS_MAKE_PATH)/aggregate.mk

after-stage::
	chmod 4755 "$(THEOS_STAGING_DIR)/usr/libexec/chessdad-helper"

before-package::
	rm -f "$(THEOS_PACKAGE_DIR)"/*.deb
