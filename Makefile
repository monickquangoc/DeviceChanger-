export THEOS_PACKAGE_SCHEME = rootless

ARCHS = arm64 arm64e
TARGET = iphone:clang:latest:15.0

include $(THEOS)/makefiles/common.mk

# ---------------------------------------------
#  TWEAK
# ---------------------------------------------
TWEAK_NAME = DCPTweak
DCPTweak_FILES = Tweak.xm
DCPTweak_CFLAGS = -fobjc-arc -Wno-unused-function -Wno-unused-parameter
DCPTweak_FRAMEWORKS = UIKit CoreLocation AdSupport WebKit CoreTelephony SystemConfiguration IOKit Security JavaScriptCore
DCPTweak_LIBRARIES = substrate

include $(THEOS_MAKE_PATH)/tweak.mk

TOOL_NAME = DCPDaemon
DCPDaemon_FILES = DCPDaemon.m
DCPDaemon_CFLAGS = -fobjc-arc
DCPDaemon_FRAMEWORKS = Foundation CoreFoundation
DCPDaemon_INSTALL_PATH = /usr/libexec

include $(THEOS_MAKE_PATH)/tool.mk

# ---------------------------------------------
#  APP
# ---------------------------------------------
APPLICATION_NAME = DCPApp
DCPApp_FILES = main.m AppDelegate.m RootViewController.m
DCPApp_CFLAGS = -fobjc-arc
DCPApp_FRAMEWORKS = UIKit Foundation Security
DCPApp_INSTALL_PATH = /Applications
DCPApp_CODESIGN_FLAGS = -Sentitlements.plist

include $(THEOS_MAKE_PATH)/application.mk
