include $(sort $(wildcard $(BR2_EXTERNAL_ELP_PATH)/package/*/*.mk))

# Disk budget: on the aarch64 target, do not extract kernel sources that this
# configuration never compiles (other architectures, documentation, the AMD
# GPU register headers, wireless and sound drivers). Kconfig files and
# Makefiles are kept so that every source and obj-y line still resolves.
ifeq ($(BR2_aarch64),y)
ELP_UNUSED_ARCHES = alpha arc csky hexagon loongarch m68k microblaze mips nios2 \
	openrisc parisc powerpc riscv s390 sh sparc um x86 xtensa
LINUX_EXCLUDES += \
	Documentation/*/* \
	$(foreach a,$(ELP_UNUSED_ARCHES),arch/$(a)/*.[chS] arch/$(a)/*.dts*) \
	drivers/gpu/drm/amd/*.[ch] \
	drivers/net/wireless/*.[ch] \
	sound/*.[ch] \
	tools/testing tools/perf
endif
