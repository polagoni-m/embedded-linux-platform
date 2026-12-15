# U-Boot verified boot (aarch64 virt)

## Chain

```
QEMU -bios u-boot.bin -dtb u-boot-control.dtb
  U-Boot 2026.01 (qemu_arm64 + uboot.fragment)
    control DTB has /signature/key-elp-dev, required = "conf"
  ext4load /boot/fitImage from the selected A/B slot
  bootm 0x48000000
    1. config conf-1: RSA-2048 / SHA-256 signature over the config node and
       the hash nodes of kernel-1 and fdt-1   -> "sha256,rsa2048:elp-dev+ OK"
    2. kernel-1 data SHA-256 against its (signed) hash node
    3. fdt-1 data SHA-256 against its (signed) hash node
  any failure -> bootm returns, the A/B script resets, the slot's attempt is spent
  -> Linux Image + elp-virt.dtb
```

## Where the pieces come from

| Piece | File |
|---|---|
| FIT source | `br2-external/board/elp/qemu-aarch64/fit-image.its`: kernel + DTB, a single configuration signed with `sign-images = "kernel", "fdt"` |
| Signing and key embedding | `br2-external/board/elp/qemu-aarch64/post-build.sh`: `mkimage -f fit-image.its -k keys/dev -K u-boot-control.dtb -r fitImage`. `-K` writes the public key into U-Boot's control DTB and `-r` marks it required. The script then checks `required = "conf"` with `fdtget` and fails the build otherwise |
| Dev key | `keys/dev/elp-dev.key` and `elp-dev.crt` (RSA-2048, generated locally on first build by `scripts/gen_dev_keys.sh`, gitignored; see `keys/dev/README.md`) |
| U-Boot options | `br2-external/board/elp/qemu-aarch64/uboot.fragment`: `FIT_SIGNATURE`, `RSA`, `FIT_VERBOSE`, and legacy (non-FIT) images disabled so an old-style uImage cannot bypass the check |

### Two details specific to QEMU

1. **Control DTB.** `qemu_arm64` U-Boot uses `OF_BOARD`: it takes its device
   tree from the previous boot stage, and the build refuses `OF_SEPARATE`.
   On this machine QEMU is that stage. `-dtb u-boot-control.dtb` puts the
   board DTB, with the public key added, where U-Boot looks for it.
   On hardware the key would be built into U-Boot, or passed by TF-A, and
   the U-Boot binary itself would be authenticated by the boot ROM. Here
   nothing stops someone with access to the QEMU command line from passing
   a different DTB. The chain of trust starts at U-Boot, not at a ROM.
2. **mkimage.** Buildroot 2026.02's `host-uboot-tools` (2025.10) builds
   `mkimage` without `CONFIG_TOOLS_FIT_SIGNATURE`. Its mkimage silently
   writes an unsigned FIT ("Sign value: unavailable"). The post-build script
   therefore uses the `mkimage` built in the U-Boot tree, which has the same
   FIT/RSA configuration as the U-Boot doing the verification. It also
   checks for "Signature written" in mkimage's output.

The machine runs with `acpi=off`. With firmware loaded and ACPI on, QEMU
replaces the PL061 GPIO block with an ACPI GED device. The board DTB still
describes the PL061, so Linux took a synchronous external abort reading its
ID registers. This showed up only on the U-Boot path, because direct
`-kernel` boots do not load firmware.

## Known gaps

The signature check is enforced by `bootm` only. The rest of this U-Boot is
not locked down:

* The full environment, including `bootcmd` and `elp_boot`, is imported
  from `uboot.env` on the FAT partition. Linux can rewrite it with
  `fw_setenv`, and so can anyone with access to the disk image.
* The `qemu_arm64` defaults keep `booti`, `bootz`, `bootefi`, standard boot
  (`bootflow`, extlinux and EFI boot methods) and `go`. A changed `bootcmd`
  can use any of these to start an unsigned kernel.
  `tests/qemu/test_aarch64_env_lockdown.py` shows this: it writes a
  `bootcmd` that `booti`s the raw Image from the FAT partition, and the
  kernel starts with no signature check
  (`results/aarch64/vboot_env_bypass.log`). The test is marked
  `xfail(strict=True)` until the fix below is built.
* Autoboot runs with `BOOTDELAY=0`, which still allows a key press on the
  serial console to stop it.
* The root filesystem is not covered by any signature (no dm-verity).

Fix, which needs a U-Boot rebuild (not done, so the saved images and the
results in `results/` come from the current configuration):

```
CONFIG_ENV_WRITEABLE_LIST=y
CONFIG_ENV_FLAGS_LIST_STATIC="BOOT_ORDER:sw,BOOT_A_LEFT:dw,BOOT_B_LEFT:dw"
# CONFIG_CMD_BOOTI is not set
# CONFIG_CMD_BOOTZ is not set
# CONFIG_CMD_BOOTEFI is not set
# CONFIG_EFI_LOADER is not set
# CONFIG_BOOTSTD is not set
# CONFIG_CMD_GO is not set
CONFIG_BOOTDELAY=-2
```

After that rebuild, remove the `xfail` marker from
`test_aarch64_env_lockdown.py`; the test then requires U-Boot to ignore the
stored `bootcmd` and boot the signed FIT.

## Tests (`tests/qemu/test_aarch64_vboot.py`)

Each test writes a modified FIT into slot A of a fresh disk copy with
`debugfs`; slot B keeps the good image. The test passes only if U-Boot
rejects slot A on every one of its 3 attempts and then boots slot B to a
login prompt.

| Test | Change to slot A | U-Boot output that must appear 3 times |
|---|---|---|
| `test_valid_image_boots` | none | `sha256,rsa2048:elp-dev+ OK`, then a login prompt on slot A |
| `test_tampered_kernel_rejected` | one bit flipped in the middle of the kernel data (offset in `results/aarch64/vboot_tamper_offset.txt`) | `Bad hash value for 'hash-1' hash node in 'kernel-1' image node` / `Bad Data Hash` |
| `test_wrong_key_rejected` | FIT re-signed with a freshly generated key that has the same key-name-hint | `sha256,rsa2048:elp-dev- error!` / `Failed to verify required signature 'key-elp-dev'` |
| `test_unsigned_fit_rejected` | FIT built from the same .its with the signature node removed | `Failed to verify required signature 'key-elp-dev'` |

Logs: `results/aarch64/vboot_*.log`.

In the tamper case the configuration signature still verifies. It covers the
hash nodes, not the image bytes. The flipped bit is caught one step later,
when the kernel data no longer matches its signed hash. That is the expected
FIT behaviour.
