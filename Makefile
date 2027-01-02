TARGET := iphone:clang:latest:15.0
ARCHS = arm64e
THEOS_PACKAGE_SCHEME ?= roothide
INSTALL_TARGET_PROCESSES = SpringBoard

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = PandaGoal
PandaGoal_FILES = Tweak.x PGCore.m
PandaGoal_CFLAGS = -fobjc-arc
PandaGoal_FRAMEWORKS = UIKit Vision CoreGraphics AudioToolbox

include $(THEOS_MAKE_PATH)/tweak.mk
