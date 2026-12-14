#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Regenerate the U-Boot patch that carries elp-ab.env into board/emulation/qemu-arm/."""
from pathlib import Path

A = Path(__file__).resolve().parents[1] / "br2-external/board/elp/qemu-aarch64"
lines = (A / "elp-ab.env").read_text().rstrip("\n").split("\n")
n = len(lines)
body = "\n".join("+" + l for l in lines)
patch = f"""From: polagoni-m <polagoni-m@users.noreply.github.com>
Subject: [PATCH] qemu-arm: add elp A/B boot environment

Adds board/emulation/qemu-arm/elp-ab.env, selected with
CONFIG_ENV_SOURCE_FILE="elp-ab" (see uboot.fragment). Source of truth is
br2-external/board/elp/qemu-aarch64/elp-ab.env; regenerate this patch with
scripts/gen_uboot_env_patch.py after editing it.

---
 board/emulation/qemu-arm/elp-ab.env | {n} +
 1 file changed, {n} insertions(+)
 create mode 100644 board/emulation/qemu-arm/elp-ab.env

diff --git a/board/emulation/qemu-arm/elp-ab.env b/board/emulation/qemu-arm/elp-ab.env
new file mode 100644
--- /dev/null
+++ b/board/emulation/qemu-arm/elp-ab.env
@@ -0,0 +1,{n} @@
{body}
--
2.43.0
"""
(A / "uboot-patches/0001-qemu-arm-add-elp-A-B-boot-environment.patch").write_text(patch)
print("patch regenerated,", n, "lines")
