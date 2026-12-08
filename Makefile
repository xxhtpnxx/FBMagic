TARGET := iphone:clang:latest:15.0
ARCHS = arm64 arm64e
INSTALL_TARGET_PROCESSES = Facebook
# Rootless (Dopamine/palera1n rootless) thì bỏ dấu # ở dòng dưới
# THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk
TWEAK_NAME = FBMagic
FBMagic_FILES = Tweak.x
FBMagic_CFLAGS = -fobjc-arc
include $(THEOS_MAKE_PATH)/tweak.mk
