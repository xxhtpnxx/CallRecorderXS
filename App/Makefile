TARGET := iphone:clang:16.5:15.0
ARCHS = arm64
THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = CallRecorderXS
CallRecorderXS_FILES = main.m CRXSAppDelegate.m CRXSListViewController.m CRXSPlayerViewController.m CRXSSettingsViewController.m CRXSAppPickerViewController.m CRXSCalendarViewController.m ../Tweak/CRXSShared.m
CallRecorderXS_FRAMEWORKS = UIKit AVFoundation LocalAuthentication
CallRecorderXS_CFLAGS = -fobjc-arc -I../Tweak -Wno-deprecated-declarations -Wno-error
CallRecorderXS_CODESIGN_FLAGS = -Sentitlements.plist

include $(THEOS_MAKE_PATH)/application.mk
