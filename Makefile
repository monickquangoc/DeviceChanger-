export THEOS_PACKAGE_SCHEME = rootless

ARCHS = arm64 arm64e
TARGET = iphone:clang:latest:15.0

include $(THEOS)/makefiles/common.mk

# ─────────────────────────────────────────────
#  TWEAK: hook toàn hệ thống + anti jailbreak
# ─────────────────────────────────────────────
TWEAK_NAME = DCPTweak
DCPTweak_FILES = Tweak.xm
DCPTweak_CFLAGS = -fobjc-arc -Wno-unused-function -Wno-unused-parameter -Wno-unused-variable
DCPTweak_FRAMEWORKS = Foundation CoreFoundation
DCPTweak_LIBRARIES = substrate

include $(THEOS_MAKE_PATH)/tweak.mk

# ─────────────────────────────────────────────
#  APP: UI + CFPreferences + posix_spawn
# ─────────────────────────────────────────────
APPLICATION_NAME = DCPApp
DCPApp_FILES = main.m AppDelegate.m RootViewController.m
DCPApp_CFLAGS = -fobjc-arc
DCPApp_FRAMEWORKS = UIKit Foundation
DCPApp_INSTALL_PATH = /Applications
DCPApp_CODESIGN_FLAGS = -Sentitlements.plist

include $(THEOS_MAKE_PATH)/application.mk

# ─────────────────────────────────────────────
#  make install (không áp dụng cho deb)
# ─────────────────────────────────────────────
after-install::
	install.exec "uicache -p /var/jb/Applications/DCPApp.app || true"
	install.exec "killall -9 lockdownd || true"
	install.exec "killall -9 SpringBoard || true"
