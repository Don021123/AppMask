export THEOS_PACKAGE_SCHEME = roothide
export ARCHS = arm64 arm64e
export TARGET := iphone:clang:latest:15.0

include $(THEOS)/makefiles/common.mk

SUBPROJECTS += AppMaskTweak AppMaskApp

include $(THEOS_MAKE_PATH)/aggregate.mk
