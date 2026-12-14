# SPDX-License-Identifier: GPL-2.0-only
#
# Out-of-tree build:
#   make KDIR=<configured kernel tree> ARCH=arm CROSS_COMPILE=arm-linux-gnueabihf-
# Buildroot builds it through the kernel-module infrastructure instead
# (br2-external/package/elp-tmp105-iio).

KDIR ?= /lib/modules/$(shell uname -r)/build

all: modules

modules modules_install clean:
	$(MAKE) -C $(KDIR) M=$(CURDIR) $@

.PHONY: all modules modules_install clean
