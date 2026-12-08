TARGET := iphone:clang:16.5:15.0
ARCHS = arm64 arm64e
THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = CallRecorderXS
CallRecorderXS_FILES = Tweak.x CRXSCapture.m CRXSController.m CRXSShared.m CRXSBackup.m
CallRecorderXS_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -Wno-arc-performSelector-leaks -Wno-unused-variable -Wno-error -Wno-undeclared-selector
CallRecorderXS_FRAMEWORKS = Foundation UIKit Accelerate AudioToolbox AVFoundation CallKit Contacts
CallRecorderXS_LIBRARIES = sqlite3

include $(THEOS_MAKE_PATH)/tweak.mk
