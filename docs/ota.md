# A/B update and rollback

## What is real and what is not

| Piece | Status |
|---|---|
| Two root filesystem slots on one virtio disk (`/dev/vda2` = A, `/dev/vda3` = B) | real; the disk is built by `scripts/mkdisk.sh` |
| U-Boot slot selection with boot counters in a persistent environment | real; U-Boot hush script, environment file `uboot.env` on the FAT partition `/dev/vda1` |
| Linux reads and writes that same environment | real; `fw_printenv` and `fw_setenv` from libubootenv, configured by `/etc/fw_env.config` |
| Signed update bundle, verified on the device before anything is written | real; CMS (PKCS#7) signature over a manifest that holds the payload SHA-256, checked with `openssl cms -verify` against a CA keyring in the rootfs |
| Install into the inactive slot, then switch the boot order | real (`elp-ota install`) |
| Health check that confirms a slot, or reboots so the boot counter runs down | real (`/etc/init.d/S99health`) |
| RAUC | **not used**. See below. |

### Why not RAUC

RAUC was the first plan: `BR2_PACKAGE_RAUC` and `BR2_PACKAGE_HOST_RAUC` are
in Buildroot. The trouble was the dependencies. RAUC needs glib2 on the
target, and host-rauc pulls in host glib2, host Python/meson and their
dependencies.

That build tree did not fit the disk budget of the build machine. So the
updater is a small shell tool,
`elp-ota`. It copies the RAUC conventions where they matter, so moving to
RAUC later is mostly packaging work:

* U-Boot variables `BOOT_ORDER`, `BOOT_A_LEFT`, `BOOT_B_LEFT`. These are the
  names RAUC's U-Boot bootchooser backend uses.
* The kernel argument `rauc.slot=A|B`, which tells userspace which slot is
  running.
* "Mark good" resets the attempt counter of the booted slot. "Mark bad"
  zeroes the counter of the other slot.

What RAUC would add and `elp-ota` does not:

* verity or crypt bundle formats and streaming install over HTTP;
* a D-Bus API;
* slot status files;
* adaptive (delta) updates;
* atomic environment updates through redundant env copies.

## Boot flow

```
power on / reset
  -> U-Boot loads uboot.env from FAT (virtio 0:1)
  -> elp_pick: first slot in BOOT_ORDER whose BOOT_x_LEFT > 0,
     decrement that counter, saveenv
  -> ext4load /boot/fitImage from that slot's partition
  -> bootm: FIT signature check (see verified-boot.md)
       fails -> "elp: slot X did not boot", reset (counter already spent)
  -> kernel root=/dev/vdaN rauc.slot=X
  -> S60telemetryd starts the daemon
  -> S99health: daemon alive, --selftest, 3 UDP packets received
       ok   -> elp-ota mark-good (BOOT_X_LEFT=3)
       fail -> reboot without marking; counter keeps running down
  -> when every counter is 0: elp_noslot resets both counters to 3 and resets
```

The decrement happens before the kernel starts. A slot that hangs, panics,
fails FIT verification or fails its health check therefore uses up one
attempt each time. After three attempts U-Boot moves on to the next slot in
`BOOT_ORDER`.

## Update flow (`elp-ota install URL|FILE`)

1. Fetch the bundle with `wget` or `cp`. The bundle is a tar holding
   `manifest`, `manifest.cms` and `rootfs.ext4.gz`.
2. `openssl cms -verify` the detached signature on `manifest` against
   `/etc/elp-ota/keyring.pem`. Abort if it fails, before anything is written.
3. Check `compatible=elp-qemu-aarch64` and the SHA-256 of `rootfs.ext4.gz`
   against the manifest.
4. Set `BOOT_<inactive>_LEFT=0` so a half-written slot can never be chosen.
   Then `gunzip | dd` into the inactive partition.
5. Set `BOOT_<inactive>_LEFT=3`, then `BOOT_ORDER="<inactive> <active>"`.
   The new slot is tried first after the next reboot.

Bundles are built by `scripts/mkbundle.sh` with the dev signer in
`keys/dev/ota/`. Those keys are generated locally by `scripts/gen_dev_keys.sh`
(gitignored) and are for development only.

## Tests (`tests/qemu/test_aarch64_ota.py`)

Every test boots the full chain: U-Boot, the signed FIT, then the kernel. It
uses a fresh copy of the disk image and serves bundles from a host HTTP
server reached at `10.0.2.2`.

| Test | What it shows |
|---|---|
| `test_good_update_switches_slot` | v1.0 in slot A installs a v2.0 bundle. After the reboot slot B boots, the health check marks it good, and B stays selected across another reboot. |
| `test_bad_update_rolls_back_after_three_attempts` | The bundle is validly signed, but its `telemetryd` exits at once. Slot B boots, fails the health check and reboots, three times. U-Boot then boots slot A (v1.0) again, which marks itself good. |
| `test_tampered_and_foreign_bundles_refused` | A payload changed after signing fails with "payload sha256 mismatch, nothing written". A bundle signed by a certificate outside the keyring fails with "signature verification FAILED". In both cases the inactive slot's first 8 MiB are unchanged (md5 compared) and so is `BOOT_ORDER`. |

The console logs are in `results/aarch64/ota_*.log`, with a summary of the
rollback run in `results/aarch64/ota_rollback_summary.txt`.

## Known limits

* `fw_setenv` writes one environment copy. A power cut during the write
  could corrupt it, and U-Boot would then fall back to the built-in default
  environment, which boots slot A first. A product would use a redundant
  environment (`CONFIG_SYS_REDUNDAND_ENVIRONMENT`), or RAUC.
* After a rollback, `BOOT_ORDER` stays `B A` with `BOOT_B_LEFT=0`. That
  matches RAUC's behaviour; the next install rewrites both.
* The tests run on emulated virtio storage and power cuts are not simulated.
* `elp-ota` installs any bundle with a valid signature, `compatible` field and hash, including one with an
  older version number. A product would add a version or rollback-index check.
