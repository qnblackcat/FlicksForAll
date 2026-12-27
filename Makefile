TARGET=iphone:clang:16.5:12.0
INSTALL_TARGET_PROCESSES = SpringBoard druid Preferences
ARCHS = arm64 arm64e
FINALPACKAGE = 1

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = flickplus

flickplus_FILES = $(wildcard Source/*.xm) $(wildcard Source/*.m)
flickplus_FRAMEWORKS = UIKit QuartzCore
flickplus_CFLAGS = -fobjc-arc -Wno-c++11-extensions

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += prefs
include $(THEOS_MAKE_PATH)/aggregate.mk
