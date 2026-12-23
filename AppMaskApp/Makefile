include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = AppMaskApp

AppMaskApp_FILES = $(wildcard *.m *.mm)
AppMaskApp_FRAMEWORKS = UIKit Foundation CoreGraphics CoreTelephony SystemConfiguration
AppMaskApp_LIBRARIES = roothide
AppMaskApp_CFLAGS = -fobjc-arc -Wall
AppMaskApp_CODESIGN_FLAGS = -Sentitlements.plist
AppMaskApp_INSTALL_PATH = /Applications

include $(THEOS_MAKE_PATH)/application.mk
