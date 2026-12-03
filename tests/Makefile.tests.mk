DEBUG ?=

DRACUT_NMBL_BUILD_DIR ?= $(or $(TMPDIR),/tmp)/nmbl-dracut-nmbl
DRACUT_NMBL_INITRAMFS ?= $(DRACUT_NMBL_BUILD_DIR)/initramfs.img
TARGET_INITRAMFS ?= $(DRACUT_NMBL_BUILD_DIR)/target-initramfs.img

ifeq ($(DEBUG),-v)
	Q :=
else
	Q := @
endif

dracut-nmbl-build:
	$(Q)bash tests/build_dracut_initramfs.sh "$(DRACUT_NMBL_INITRAMFS)"

target-initramfs-build:
	$(Q)bash tests/fixtures/build_target_initramfs.sh "$(TARGET_INITRAMFS)"

check: dracut-nmbl-build target-initramfs-build
	$(Q)bash tests/run_all.sh "$(DRACUT_NMBL_INITRAMFS)" "$(TARGET_INITRAMFS)" $(DEBUG)

test: check

.PHONY: dracut-nmbl-build target-initramfs-build check test
