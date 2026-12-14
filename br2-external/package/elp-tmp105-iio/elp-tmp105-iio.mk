################################################################################
#
# elp-tmp105-iio
#
################################################################################

ELP_TMP105_IIO_VERSION = 1.0
ELP_TMP105_IIO_SITE = $(BR2_EXTERNAL_ELP_PATH)/../drivers/elp-tmp105
ELP_TMP105_IIO_SITE_METHOD = local
ELP_TMP105_IIO_LICENSE = GPL-2.0-only
ELP_TMP105_IIO_LICENSE_FILES = COPYING

define ELP_TMP105_IIO_LINUX_CONFIG_FIXUPS
	$(call KCONFIG_ENABLE_OPT,CONFIG_I2C)
	$(call KCONFIG_ENABLE_OPT,CONFIG_IIO)
endef

$(eval $(kernel-module))
$(eval $(generic-package))
