# arm64e 必須用新版 ABI：只能在 macOS 用 Xcode 的 clang 編（GitHub Actions macos）。
# Linux 舊工具鏈編出的 arm64e 是舊 ABI，A12/A13 + iOS 18 載入會出事，不要在本機編交付。
export THEOS_PACKAGE_SCHEME = roothide
ARCHS = arm64e
TARGET = iphone:clang:latest:15.0

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = UberJudge
UberJudge_FILES = Tweak.x UJParser.c
UberJudge_FRAMEWORKS = UIKit Vision
UberJudge_CFLAGS = -fobjc-arc -Wall

include $(THEOS_MAKE_PATH)/tweak.mk
