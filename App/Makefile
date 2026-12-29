TARGET := iphone:clang:16.5:15.0
ARCHS = arm64
THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = CRXSApp
CRXSApp_FILES = main.m CRXSAppDelegate.m CRXSListViewController.m CRXSPlayerViewController.m CRXSSettingsViewController.m CRXSAppPickerViewController.m CRXSCalendarViewController.m CRXSSharedApp.m CRXSBackupApp.m
CRXSApp_FRAMEWORKS = UIKit AVFoundation LocalAuthentication Contacts ContactsUI UserNotifications LinkPresentation
CRXSApp_LIBRARIES = sqlite3
CRXSApp_CFLAGS = -fobjc-arc -I../Tweak -Wno-deprecated-declarations -Wno-error -Wno-unguarded-availability-new -Wno-undeclared-selector
CRXSApp_CODESIGN_FLAGS = -Sentitlements.plist

include $(THEOS_MAKE_PATH)/application.mk
