TARGET := iphone:clang:latest:15.0
ARCHS = arm64e
THEOS_PACKAGE_SCHEME ?= roothide
INSTALL_TARGET_PROCESSES = SpringBoard

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = UberJudgeTest
UberJudgeTest_FILES = Tweak.x UPParse.m UPCore.m UPRoute.m
UberJudgeTest_CFLAGS = -fobjc-arc
UberJudgeTest_FRAMEWORKS = UIKit Vision CoreGraphics AudioToolbox Photos

include $(THEOS_MAKE_PATH)/tweak.mk

TOOL_NAME = ujreboot
ujreboot_FILES = ujreboot.c
ujreboot_INSTALL_PATH = /usr/libexec
ujreboot_LDFLAGS = -lroothide
include $(THEOS_MAKE_PATH)/tool.mk
