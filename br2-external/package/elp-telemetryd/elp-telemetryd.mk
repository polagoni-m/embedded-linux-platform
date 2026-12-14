################################################################################
#
# elp-telemetryd
#
################################################################################

ELP_TELEMETRYD_VERSION = 1.0
ELP_TELEMETRYD_SITE = $(BR2_EXTERNAL_ELP_PATH)/../daemon
ELP_TELEMETRYD_SITE_METHOD = local
ELP_TELEMETRYD_LICENSE = MIT
ELP_TELEMETRYD_LICENSE_FILES = LICENSE
ELP_TELEMETRYD_CONF_OPTS = -DELP_BUILD_TESTS=OFF

$(eval $(cmake-package))
