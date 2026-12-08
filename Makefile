TARGET := iphone:clang:latest:15.0
ARCHS = arm64 arm64e
INSTALL_TARGET_PROCESSES = Facebook
# Rootless (Dopamine/palera1n rootless) thì bỏ dấu # ở dòng dưới
# THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk
TWEAK_NAME = FBAutoTick
FBAutoTick_FILES = Tweak.x
FBAutoTick_CFLAGS = -fobjc-arc
include $(THEOS_MAKE_PATH)/tweak.mk
