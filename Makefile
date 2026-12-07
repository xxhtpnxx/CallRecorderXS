TARGET := iphone:clang:16.5:15.0
ARCHS = arm64 arm64e
THEOS_PACKAGE_SCHEME = rootless
INSTALL_TARGET_PROCESSES = SpringBoard mediaserverd audiomxd

include $(THEOS)/makefiles/common.mk

SUBPROJECTS += Tweak App

include $(THEOS_MAKE_PATH)/aggregate.mk
